# Explainer components

Everything here is styled and driven by the kit in `assets/page.html`. All of
it is readable without JavaScript.

## Flow player

A diagram and a list of steps. Choosing a step lights up its parts of the
diagram and sends a dot along its arrow. Buttons, arrow keys and clicking a
step all work.

```html
<figure class="flow">
  <div class="canvas"><svg viewBox="0 0 900 300" role="img" aria-label="What the picture shows">
    <g data-id="agent" class="node"><rect x="20" y="110" width="150" height="70" rx="6"/>
      <text x="95" y="141">Agent</text><text x="95" y="160" class="sub">orders-agent</text></g>
    <g data-id="gw" class="node"><rect x="375" y="110" width="150" height="70" rx="6"/>
      <text x="450" y="150">Gateway</text></g>
    <g data-id="call" class="edge"><path d="M170 145H367"/><text x="270" y="133">Token A</text></g>
  </svg></div>
  <div class="scenarios">
    <ol class="steps" data-scenario="Normal call">
      <li data-on="agent call gw" data-move="call"><b>The agent calls the gateway.</b> It sends Token A.
        <pre>aud: gateway route</pre></li>
    </ol>
    <ol class="steps" data-scenario="Bypass attempt" data-tone="bad">
      <li data-on="agent direct mcp" data-move="direct"><b>The agent skips the gateway.</b> ...</li>
    </ol>
  </div>
  <figcaption>One sentence: the claim the picture makes.</figcaption>
</figure>
```

- `data-on`: ids to light up for this step. `data-move`: the edge the dot
  travels, in the direction its path is drawn. Draw a return as its own path.
- An `edge` holds exactly one `<path>`; the kit adds the arrowhead. End the
  path 8 units short of the box.
- `data-only="Bypass attempt"` on a node or edge shows it in that scenario
  only.
- `data-tone="bad"` or `"good"` on a scenario, or on one `<li>`, colors what
  is lit. The step text must say it too: color is not enough.
- With one scenario, leave `data-scenario` out and no tabs appear.
- Ids are local to the figure. Use 3 to 7 nodes and 3 to 8 steps; split a
  longer story into two flows.
- Text in the SVG is 14 units, `.sub` is 12. Around 900 wide is right; on a
  phone the canvas scrolls sideways inside the figure.

## Static diagram

The same SVG in `<figure class="diagram"><div class="canvas">...</div>
<figcaption>...</figcaption></figure>`. Add `class="node hot"` to the one part
that matters.

## Compare

```html
<div class="compare">
  <section class="bad"><h3>Passthrough</h3><p>...</p></section>
  <section class="good"><h3>Credential</h3><p>...</p></section>
</div>
```

Leave the tone class out when neither side is the answer. Parallel sentences
in both, so the difference is what stands out.

## Where it stands

```html
<ul class="board">
  <li class="done"><b>k8s</b> Runs in Credential mode.</li>
  <li class="now"><b>Bypass</b> Choosing the fix.</li>
  <li class="next"><b>avi, vcf</b> Same change, not started.</li>
  <li class="blocked"><b>...</b> Waiting on ...</li>
</ul>
```

## Facts table

```html
<div class="wide"><table class="facts"><thead><tr><th>What we know</th><th>Status</th><th>How we know</th></tr></thead><tbody>
  <tr data-rev="2"><td>...</td><td><span class="st tested">Tested</span></td><td>Command or source, and date</td></tr>
</tbody></table></div>
```

`st` takes `tested`, `told`, `inferred` or `open`.

## Callout, detail, terms

```html
<aside class="note">...</aside>          <!-- or class="note bad" for a risk -->
<details><summary>The exact request</summary><pre>...</pre></details>
<dl class="terms"><div><dt>Audience (<code>aud</code>)</dt><dd>...</dd></div></dl>
```

Put nothing in `<details>` that the reader needs to follow the page.

## What changed

Newest first. `data-rev` matches the revision that made the change.

```html
<ol class="log"><li data-rev="2"><time datetime="2026-12-22">22 Dec 2026</time>
  We thought X. It is Y: the test showed Z.</li></ol>
```
