---
name: cumulus-api-token-port-probes
description: Review notes for #462 (prose-swift PR #38, API tokens, ADR 0070 decision 11 show-once stream) — the data-turbo-temporary-on-the-target fault, the static Turbo + headless Chrome probe recipe, and what the leak test does and does not pin
metadata:
  type: project
---

#462 (2026-12-16), prose-swift PR #38: two Blocking, both about the browser.
About 20 minutes; the 22 targeted tests ran in 2 s on a warm build.

**The fault: `data-turbo-temporary` on the element a stream `replace`
targets.** Turbo removes every `[data-turbo-temporary]` element before it
caches a page, and a Back navigation shows the cached page without a
request. So after one reveal plus Back, the target id is gone, the next
stream's `replace` does nothing, and the secret is created but never shown.
The ADR 0070 sample says "`TokenRevealed`'s root element carries
`data-turbo-temporary`", and the code followed it. The fix keeps the id on
a plain wrapper and puts the attribute on the box inside.

**Why:** #469 (webhook signing secret) reuses decision 11 and will copy the
same sample. Any later "show once" or flash-like stream target has the same
shape.

**How to apply:**

- For every stream target, ask whether the element with the id can be
  removed by Turbo's cache (`data-turbo-temporary`) or by an earlier
  `replace` whose content lacks the id.
- **Browser probe without the app or a build.** Headless Chrome is at
  `/Applications/Google Chrome.app`; `node` exists, playwright does not.
  Copy `vendor/javascript/turbo.min.js` (an ES module that sets
  `window.Turbo`) into a scratchpad directory with two static pages and a
  module driver that steps on `turbo:load` using `sessionStorage`, serve
  with `python3 -I -m http.server`, and report each step with
  `fetch("/log?…")` so the server log is the transcript. Run Chrome as a
  live process (`--headless=new --remote-debugging-port=0 URL &`, sleep 8,
  kill). `--dump-dom` exits at load, and `--virtual-time-budget` cuts the
  run off at random steps. `Turbo.renderStreamMessage` did not render
  before the dump either; applying the replace by hand
  (`target.replaceWith(template.content)`) is the same operation.
- "Manual check in the PR" criteria: the plan lets the PR say "no browser
  available, not done". Grade the criterion partly met and Blocking; the
  plan is not the contract.
- `FormOutcome.streamResponse` builds its context with the request's form
  token, so forms inside a stream carry `authenticity_token`. The leak test
  did not pin that.
- TurboStream had only `append` and `replace` then (`remove` arrived with #568; still no
  `update`), so "keep the wrapper" fixes must be done in the component's markup.
- Prose has its own `clipboard_controller.js` (label target, "Copied!");
  the port wrote a different one under the same name. Diff ported Stimulus
  controllers against `prose-rails/app/javascript/controllers/` by name.
- The `no-store` criterion was waived by the owner to cumulus#487; the
  workaround check is a grep for `no-store` / `cacheControl` in `app/`.

Related: [[cumulus-autosave-json-outcome-probes]],
[[cumulus-admin-posts-port-probes]], [[cumulus-design-adr-review]].
