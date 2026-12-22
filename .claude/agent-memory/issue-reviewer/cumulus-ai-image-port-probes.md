---
name: cumulus-ai-image-port-probes
description: Review notes for #467 (prose-swift PR #87, AI featured images) — two Blocking in the untested Stimulus script; the target-connected + Turbo.visit reload loop, the error page injected by requestTurboStream, and the stub-server headless Chrome recipe that proved both
metadata:
  type: project
---

#467 (2026-12-21), prose-swift PR #87: server side clean, two Blocking in
`ai_image_modal_controller.js`. No Swift test run; two headless Chrome
probes, about 10 minutes together.

**Fault 1: a `<name>TargetConnected()` callback that calls
`Turbo.visit(location.href)`.** Turbo caches the page being left, target
included. An `advance` visit to the same URL renders that cached page as a
preview (Turbo 8.0.23 `loadCachedSnapshot` skips it only for `action:
"replace"`), the target connects again, and the visit loop never ends: 364
edit-page GETs in 6 s on the second Save. Prose used a click handler, so
the port introduced it. Fix: `{ action: "replace" }` and remove the target
before visiting.

**Fault 2: `requestTurboStream` renders any body.**
`Turbo.renderStreamMessage` appends the whole fragment to `<html>`. A bare
`Abort(.unprocessableEntity)` is answered by `ErrorPagesMiddleware` with
`public/422.html` when `Accept` names only turbo-stream (HTML wins the
tie with JSON at q=0), so the error page's `<style>` restyles the editor.
Prose answers `head 422` (empty body). Same for 404, 500 and followed
redirects.

**Why:** every later port that drives routes from Stimulus through
`lib/request` has both shapes, and prose-swift has no JS harness, so only a
reviewer's probe finds them.

**How to apply:**

- For each script: grep `TargetConnected` and `Turbo.visit`; list every
  non-stream answer its routes can give (`Abort`, filter redirects) and
  ask what `renderStreamMessage` does with that body.
- **Probe recipe.** Scratchpad `site/` with copies of
  `vendor/javascript/turbo.min.js`, `stimulus.min.js`, the controller and
  `lib/request.js`; a `python3 -I` `ThreadingHTTPServer` script in a
  separate directory serving the page (importmap inline), POST answers and
  `/log?m=`; a module driver that acts on `turbo:load` with a counter
  (module state survives Turbo visits). Chrome: `--headless=new
  --remote-debugging-port=0 --user-data-dir=<scratch> URL &`, sleep, kill.
  Give the page route a 150 ms delay so previews beat the response.
- Inherited from Prose, report as Should fix at most: the settings tab's
  `input->autosave#scheduleAutosave` catches inputs inside the drawer (a
  modal textarea autosaves the post); the drawer panel's `translate-x-0`
  is the containing block of any `fixed` child, so a modal in the drawer
  fills the drawer, not the viewport.
- Lifecycle questions that found Should-fix items: a job ending after
  Cancel (broadcast into a reused target id), and the parent document
  deleted while a long job runs (orphan record and file with no sweep).

Related: [[cumulus-api-token-port-probes]], [[cumulus-sse-broadcast-probes]],
[[cumulus-autosave-json-outcome-probes]].
