// Records a demo's browser part here and its terminal part on the server, then
// cuts them into one silent 1080p MP4. See docs/browser-demos.md in
// dev-environment.
import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { chromium } from 'playwright-core';

const SERVER = process.env.DEMO_SERVER || 'claude-server';
const PORT = Number(process.env.DEMO_CHROME_PORT || 9333);
const STATE = path.join(os.homedir(), '.local/state/demo-take');
const PROFILE = process.env.DEMO_CHROME_PROFILE || path.join(STATE, 'chrome');
const DEMOS = process.env.DEMO_DIR || path.join(os.homedir(), 'workspace/browser-demos');
const EXAMPLE = path.join(path.dirname(new URL(import.meta.url).pathname), 'example');
const CHROME = process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
  : 'google-chrome';
const SIZE = { width: 1920, height: 1080 };
// Chrome's own page zoom, 125%, makes text big enough to read in a video.
// Device scale emulation does not: Chrome then records at 1536x864. Chrome
// stores zoom as a power of 1.2.
const PREFERENCES = { partition: { default_zoom_level: { x: Math.log(1.25) / Math.log(1.2) } } };

const sleep = ms => new Promise(r => setTimeout(r, ms));
const say = msg => console.log(`==> ${msg}`);
class Stop extends Error {}

function run(cmd, args, opts = {}) {
  const r = spawnSync(cmd, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], ...opts });
  if (r.error) throw new Stop(`${cmd}: ${r.error.message}`);
  if (r.status !== 0 && !opts.mayFail) {
    throw new Stop(`${cmd} failed (${r.status}):\n${(r.stderr || r.stdout || '').trim()}`);
  }
  return r;
}

// ssh joins its arguments into one string for the remote shell, so quote them.
const quote = s => `'${String(s).replaceAll("'", `'\\''`)}'`;
// No agent forwarding: a take needs none, and while it is on, anything running
// as you on the server can use this Mac's ssh keys.
const SSH = ['ssh', '-o', 'ConnectTimeout=10', '-o', 'ForwardAgent=no'];
const remote = (args, opts) =>
  run(SSH[0], [...SSH.slice(1), SERVER, args.map(quote).join(' ')], opts);
const RSYNC = ['-e', SSH.join(' ')];

// --- Chrome -----------------------------------------------------------------
// An ordinary Chrome with its own profile, which you log in to by hand. It
// stays open between login and recording, because closing it drops logins that
// are kept in session cookies.

const attach = () => chromium.connectOverCDP(`http://127.0.0.1:${PORT}`, { timeout: 5000 });

async function connect() {
  try {
    return await attach();
  } catch {
    // On macOS Chrome keeps running when its last window is closed, and
    // Playwright cannot attach to it then ("Browser context management is not
    // supported"). If the port answers, open a window and try again.
    try {
      const r = await fetch(`http://127.0.0.1:${PORT}/json/new?about:blank`, { method: 'PUT' });
      if (!r.ok) return null;
      return await attach();
    } catch {
      return null;
    }
  }
}

async function login(urls) {
  let browser = await connect();
  if (!browser) {
    if (!fs.existsSync(PROFILE)) {
      fs.mkdirSync(PROFILE, { recursive: true, mode: 0o700 });
      fs.mkdirSync(path.join(PROFILE, 'Default'));
      fs.writeFileSync(path.join(PROFILE, 'Default/Preferences'), JSON.stringify(PREFERENCES));
    }
    spawn(CHROME, [
      `--user-data-dir=${PROFILE}`,
      `--remote-debugging-port=${PORT}`,
      '--no-first-run', '--no-default-browser-check',
      // Keep drawing when another window covers this one.
      '--disable-backgrounding-occluded-windows', '--disable-renderer-backgrounding',
      '--disable-features=CalculateNativeWinOcclusion',
      ...(process.env.DEMO_CHROME_ARGS || '').split(' ').filter(Boolean),
    ], { detached: true, stdio: 'ignore' }).unref();
    for (let i = 0; i < 20 && !browser; i++) { await sleep(500); browser = await connect(); }
    if (!browser) throw new Stop('the demo Chrome did not start');
  }
  const context = browser.contexts()[0];
  for (const url of urls) await openForLogin(context, url);
  say('The demo Chrome is open. Log in there, then leave it open.');
  say('Quit it when you are done recording: while it runs, programs on this Mac can control it.');
}

// A Chrome that has just started, on a new profile, can drop the first load
// (net::ERR_ABORTED, frame detached) and leave the tab blank. Try again.
async function openForLogin(context, url) {
  for (let attempt = 1; ; attempt++) {
    const page = await context.newPage();
    try {
      await page.goto(url);
      return;
    } catch (e) {
      if (attempt === 3) { console.error(`${url}: ${e.message.split('\n')[0]}`); return; }
      await page.close().catch(() => {});
      await sleep(1000);
    }
  }
}

async function openPage() {
  const browser = await connect();
  if (!browser) throw new Stop('the demo Chrome is not running. Start it: demo-take login');
  const page = await browser.contexts()[0].newPage();
  await page.setViewportSize(SIZE);
  return page;
}

// --- a demo folder ----------------------------------------------------------

function load(dir) {
  const root = path.resolve(dir);
  const file = path.join(root, 'take.json');
  if (!fs.existsSync(file)) throw new Stop(`${file} not found`);
  let take;
  try { take = JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { throw new Stop(`${file}: ${e.message}`); }
  const has = f => fs.existsSync(path.join(root, f));
  const demo = { root, name: path.basename(root), take, browser: has('browser.mjs'), terminal: has('demo.sh') };
  if (!demo.browser && !demo.terminal) throw new Stop(`${root} has neither browser.mjs nor demo.sh`);
  if (demo.browser && demo.terminal && !take.cut?.length) throw new Stop('take.json needs "cut" when there are two clips');
  return demo;
}

async function check(demo, remoteDir) {
  let ok = true;
  const report = (good, what) => { ok &&= good; console.log(`  ${good ? 'ok  ' : 'FAIL'}  ${what}`); };
  if (demo.browser) {
    const page = await openPage();
    try {
      for (const { url, expect } of demo.take.checks || []) {
        try {
          await page.goto(url);
          await page.locator(expect).first().waitFor({ state: 'attached', timeout: 20000 });
          report(true, url);
        } catch { report(false, `${url}: did not find ${expect}. Logged out? Now at ${page.url().split('?')[0]}`); }
      }
    } finally { await page.close(); }
  }
  if (demo.terminal) {
    const r = remote(['demo-terminal', 'check', remoteDir, ...(demo.take.args || [])], { mayFail: true });
    report(r.status === 0, `${SERVER}: ${r.status === 0 ? 'ready' : (r.stderr || r.stdout).trim() || 'check.sh failed'}`);
  }
  return ok;
}

function upload(demo, stamp) {
  const dir = `.cache/demo-takes/${demo.name}/${stamp}`;
  remote(['mkdir', '-p', dir]);
  run('rsync', [...RSYNC, '-a', '--exclude', 'takes', '--exclude', '.git', `${demo.root}/`, `${SERVER}:${dir}/`]);
  return dir;
}

// --- recording --------------------------------------------------------------

async function startBrowserClip(page, dir) {
  const frames = path.join(dir, 'frames');
  fs.mkdirSync(frames, { recursive: true });
  const times = [];
  await page.screencast.start({
    size: SIZE, quality: 95,
    onFrame: ({ data, timestamp }) => {
      fs.writeFileSync(path.join(frames, `${times.length}.jpg`), data);
      times.push(timestamp);
    },
  });
  await page.screencast.showActions({
    duration: 700,
    style: { highlight: 'outline: 3px solid #ff8a00; border-radius: 4px', title: 'display: none' },
  });
  return async scenes => {
    const end = Date.now();
    await page.screencast.stop();
    if (!times.length) throw new Stop('the browser recording has no frames');
    // Chrome sends a frame only when the page changes, so each one is held
    // until the next.
    const list = times.map((t, i) =>
      `file 'frames/${i}.jpg'\nduration ${Math.max(0.001, ((times[i + 1] ?? end) - t) / 1000)}`);
    list.push(`file 'frames/${times.length - 1}.jpg'`);
    fs.writeFileSync(path.join(dir, 'frames.txt'), list.join('\n') + '\n');
    run('ffmpeg', ['-v', 'error', '-y', '-f', 'concat', '-i', 'frames.txt',
      '-vf', 'fps=30,scale=1920:1080:flags=lanczos,format=yuv420p',
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '16', '-an', 'browser.mp4'], { cwd: dir });
    fs.rmSync(frames, { recursive: true });
    fs.rmSync(path.join(dir, 'frames.txt'));
    const lines = [`${times[0] / 1000} start`, ...scenes.map(s => `${s.time / 1000} ${s.name}`)];
    fs.writeFileSync(path.join(dir, 'browser.scenes'), lines.join('\n') + '\n');
  };
}

function terminalStatus(dir) {
  const [state, ...scenes] = remote(['demo-terminal', 'status', dir]).stdout.trim().split('\n');
  return { state, scenes };
}

async function record(demo) {
  const stamp = new Date().toISOString().slice(0, 19).replace(/[-:]/g, '').replace('T', '-');
  const dir = path.join(demo.root, 'takes', stamp);
  const remoteDir = demo.terminal && upload(demo, stamp);
  say('Checking');
  if (!await check(demo, remoteDir)) throw new Stop('not ready: nothing was recorded or run');
  fs.mkdirSync(dir, { recursive: true });
  if (process.platform === 'darwin') spawn('caffeinate', ['-dims', '-w', String(process.pid)], { stdio: 'ignore' }).unref();

  let page, finish, started = false;
  const scenes = [];
  let status = { state: 'running', scenes: [] };
  try {
    if (demo.browser) {
      page = await openPage();
      finish = await startBrowserClip(page, dir);
    }
    if (demo.terminal) {
      say(`Starting the terminal part on ${SERVER}`);
      remote(['demo-terminal', 'start', remoteDir, ...(demo.take.args || [])]);
      started = true;
    }
    if (demo.browser) {
      say('Running the browser part');
      const { default: play } = await import(pathToFileURL(path.join(demo.root, 'browser.mjs')));
      let done = false;
      const failed = (async () => {
        while (started && !done && status.state === 'running') {
          await sleep(2000);
          // A dropped connection is not a failed demo: ask again.
          try { status = terminalStatus(remoteDir); } catch { continue; }
          if (status.state.startsWith('failed')) throw new Stop(`the terminal part ${status.state}`);
        }
        await new Promise(() => {});
      })();
      const played = play({
        page, context: page.context(),
        scene: name => { say(`  scene ${name}`); scenes.push({ name, time: Date.now() }); },
        hold: seconds => sleep(seconds * 1000),
        terminalScene: async (name, seconds = 600) => {
          for (const end = Date.now() + seconds * 1000; Date.now() < end; await sleep(300)) {
            if (status.scenes.includes(name)) return;
          }
          throw new Stop(`the terminal did not reach scene ${name} in ${seconds}s`);
        },
      });
      try { await Promise.race([played, failed]); } finally { done = true; }
      await finish(scenes);
    }
    if (demo.terminal) {
      say('Waiting for the terminal part to end');
      for (let misses = 0; status.state === 'running'; await sleep(2000)) {
        try { status = terminalStatus(remoteDir); misses = 0; } catch (e) { if (++misses > 30) throw e; }
      }
      if (status.state !== 'done') throw new Stop(`the terminal part ${status.state}`);
      say('Rendering the terminal clip');
      remote(['demo-terminal', 'render', remoteDir]);
      run('rsync', [...RSYNC, '-a', `${SERVER}:${remoteDir}/out/`, `${dir}/`]);
    }
  } catch (e) {
    if (started && status.state === 'running') {
      console.error(`The terminal part may still be running on ${SERVER}, and was left alone.`);
      console.error(`  look: ssh ${SERVER} demo-terminal status ${remoteDir}`);
      console.error(`  stop: ssh ${SERVER} demo-terminal stop ${remoteDir}`);
    }
    throw e;
  } finally { await page?.close().catch(() => {}); }
  cut(demo, dir);
}

// --- cutting ----------------------------------------------------------------

function clip(dir, name) {
  const file = path.join(dir, `${name}.mp4`);
  const lines = fs.readFileSync(path.join(dir, `${name}.scenes`), 'utf8').trim().split('\n')
    .map(l => [Number(l.slice(0, l.indexOf(' '))), l.slice(l.indexOf(' ') + 1)]);
  const length = Number(run('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file]).stdout);
  // Times are measured from the clip's own start, on the machine that recorded
  // it, so the two clocks never have to agree.
  const zero = lines[0][0];
  const scenes = new Map(lines.map(([t, scene], i) =>
    [scene, { from: t - zero, to: i + 1 < lines.length ? lines[i + 1][0] - zero : length }]));
  scenes.set('all', { from: 0, to: length });
  return { file, scenes };
}

function cut(demo, dir) {
  const only = demo.terminal ? 'terminal' : 'browser';
  const parts = demo.take.cut?.length ? demo.take.cut : [{ clip: only, scene: 'all' }];
  const clips = {};
  const args = [], filters = [];
  parts.forEach((p, i) => {
    if (!['browser', 'terminal'].includes(p.clip)) throw new Stop(`cut ${i + 1}: clip must be browser or terminal`);
    const c = clips[p.clip] ??= clip(dir, p.clip);
    const s = c.scenes.get(p.scene);
    if (!s) throw new Stop(`cut ${i + 1}: ${p.clip} has no scene "${p.scene}". It has: ${[...c.scenes.keys()].join(', ')}`);
    const speed = p.speed || 1;
    // max keeps the end of the scene, where a wait has just finished.
    let { from, to } = s;
    if (p.max && (to - from) / speed > p.max) from = to - p.max * speed;
    args.push('-ss', from.toFixed(3), '-t', (to - from).toFixed(3), '-i', c.file);
    filters.push(`[${i}:v]setpts=(PTS-STARTPTS)/${speed},fps=30,settb=1/30,setsar=1[v${i}]`);
  });
  const out = path.join(dir, `${demo.name}.mp4`);
  run('ffmpeg', ['-v', 'error', '-y', ...args, '-filter_complex',
    `${filters.join(';')};${parts.map((_, i) => `[v${i}]`).join('')}concat=n=${parts.length}:v=1[v]`,
    '-map', '[v]', '-c:v', 'libx264', '-crf', '18', '-pix_fmt', 'yuv420p', '-an', '-movflags', '+faststart', out]);
  say(`Done: ${out}`);
}

// --- a new demo ------------------------------------------------------------
// A copy of the example, as a git repo that keeps takes/ out: they hold the
// raw clips.

function create(name) {
  const dir = name.includes('/') ? path.resolve(name) : path.join(DEMOS, name);
  if (!/^[A-Za-z0-9][\w.-]*$/.test(path.basename(dir))) {
    throw new Stop(`${path.basename(dir)}: use letters, digits, '.', '_' and '-'`);
  }
  if (fs.existsSync(dir)) throw new Stop(`${dir} already exists`);
  fs.mkdirSync(path.dirname(dir), { recursive: true });
  fs.cpSync(EXAMPLE, dir, { recursive: true });
  fs.writeFileSync(path.join(dir, '.gitignore'), 'takes/\n');
  run('git', ['init', '-q', dir]);
  say(`Made ${dir} from the example.`);
  say('Edit take.json, browser.mjs and demo.sh, or delete demo.sh and check.sh for a browser-only demo.');
  say(`Then: demo-take check ${dir}`);
}

// --- command line -----------------------------------------------------------

const USAGE = `usage: demo-take new <name>           start a demo in ${DEMOS.replace(os.homedir(), '~')}/<name>, from the example
       demo-take login [url...]        open the demo Chrome to log in
       demo-take check <folder>       check the logins and the server
       demo-take record <folder>      check, record both parts, cut the video
       demo-take cut <folder> [take]  cut a take again, by default the newest`;

const [cmd, arg, extra] = process.argv.slice(2);
try {
  if (cmd === 'new' && arg) create(arg);
  else if (cmd === 'login') await login(process.argv.slice(3));
  else if (cmd === 'check' && arg) {
    const demo = load(arg);
    if (!await check(demo, demo.terminal && upload(demo, 'check'))) throw new Stop('not ready');
  } else if (cmd === 'record' && arg) await record(load(arg));
  else if (cmd === 'cut' && arg) {
    const demo = load(arg);
    const takes = path.join(demo.root, 'takes');
    const name = extra || (fs.existsSync(takes) ? fs.readdirSync(takes).sort().at(-1) : undefined);
    if (!name) throw new Stop('there is no take yet: demo-take record');
    cut(demo, path.join(takes, name));
  } else { console.error(USAGE); process.exit(2); }
  // Drops the connection. The demo Chrome keeps running.
  process.exit(0);
} catch (e) {
  console.error(`demo-take: ${e instanceof Stop ? e.message : e.stack}`);
  process.exit(1);
}
