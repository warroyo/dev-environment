# Record a browser demo

How to record a demo that has a browser in it, as a silent 1080p video, from
scripts you can run again. It runs on the personal Mac, because the browser has
to be one you can log in to. Terminal parts still run on the server.

`demo-take` on the Mac runs the whole take:

1. Checks the browser logins, and that the server is ready.
2. Starts the terminal part on the server over ssh, recorded with asciinema
   ([`cli-demos.md`](cli-demos.md)).
3. Drives Chrome with Playwright and records the page.
4. Copies the terminal clip over and cuts the two into one MP4.

## Install

On the Mac, `./provision/client-personal-bootstrap.sh`. On the server,
`./provision/demo-tools-setup.sh` and `chezmoi apply`.

## 1. Log in

```sh
demo-take login https://github.com https://argocd.example
```

This opens a separate Chrome, with its own profile. Log in there by hand and
leave it open: closing it can drop a login. While it is open, any program on the
Mac can control it, so quit it when you are done recording.

## 2. Write the demo

A demo is a folder. Start one from the example:

```sh
demo-take new my-demo        # makes ~/workspace/browser-demos/my-demo
```

It is a git repo with `takes/` ignored. A name with a `/` in it is used as a
path instead, and `DEMO_DIR` changes the default folder. The example itself is
in `~/.local/share/demo-take/example`: chezmoi owns it, so do not edit it there.

| File | What it is |
|---|---|
| `take.json` | The login checks and the cut list |
| `browser.mjs` | The browser part |
| `demo.sh` | The terminal part, if there is one: see [`cli-demos.md`](cli-demos.md) |
| `check.sh` | Optional. Runs on the server before a take, and fails if the demo is not ready |

### `take.json`

```json
{
  "checks": [{ "url": "https://github.com", "expect": "meta[name=user-login]:not([content=''])" }],
  "args": ["my-context"],
  "cut": [
    { "clip": "terminal", "scene": "start" },
    { "clip": "browser", "scene": "pull-request", "max": 8 },
    { "clip": "terminal", "scene": "rollout", "speed": 4 }
  ]
}
```

- `checks`: each `url` must contain the element `expect`, a
  [Playwright selector](https://playwright.dev/docs/other-locators). Pick one
  that is only there when you are logged in.
- `args`: passed to `demo.sh` and `check.sh`.
- `cut`: the finished video, scene by scene. `max` keeps only the last seconds
  of a scene, for a wait. `speed` plays it faster. With only one clip, leave
  `cut` out to keep all of it.

### `browser.mjs`

```js
export default async ({ page, scene, hold, terminalScene }) => {
  await page.goto('https://github.com/me/repo/pulls');
  scene('pull-request');
  await page.getByRole('link', { name: 'Update runtime' }).click();
  await hold(4);
  await terminalScene('rollout');
};
```

- `page` is a [Playwright page](https://playwright.dev/docs/api/class-page).
  Clicks show a pointer and a highlight.
- `scene(name)` starts a scene. Load the page first, so the scene does not open
  on a blank one.
- `terminalScene(name)` waits until the terminal part gets to that scene. To
  wait for anything else, wait for it to appear on the page.

## 3. Record it

```sh
demo-take check my-demo      # logins and server only
demo-take record my-demo     # writes my-demo/takes/<time>/my-demo.mp4
demo-take cut my-demo        # after editing "cut": no new recording
```

If the browser part fails, the terminal part is left running, because stopping
it halfway could leave the demo's systems half changed. `demo-take` prints how
to look at it and stop it.

## Logging in to a cluster from the server

`demo.sh` runs on the server, which has no browser. For a kubeconfig that logs
in through one, run a command over ssh with a terminal, open the link it prints
in a browser on the Mac, and paste the code back:

```sh
ssh -t claude-server kubectl --context <context> get namespaces
```

The login is then cached for the take.

## Before you share it

Look for names, hostnames and account details in the video. `takes/` holds the
raw clips too, so keep it out of git.
