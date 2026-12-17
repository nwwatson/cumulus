---
name: cumulus-site-settings-port-probes
description: Review notes for #447 (prose-swift PR #56, site settings admin with an upload) — one process Blocking (manual Stimulus check unrecorded), the label double-toggle defect inherited from Prose, and the duplicated "is Stripe configured" flag
metadata:
  type: project
---

#447 (2026-12-16): one Blocking (process), four Should Fix. Read-only: the
orchestrator ran the gate. About 20 tool calls.

**Why:** #448-#450 port more upload forms with the same components
(`AdminToggle`, `AdminCustomSelect`), and #458-#466 add more
environment-key consumers.

**How to apply:**

- **"Manual check, recorded in the PR" is an AC; read the PR body for
  it.** Here the body said "still to do", so the criterion was unmet
  whatever the code looked like. Same shape as the hand reconnect check in
  [[cumulus-sse-broadcast-probes]].
- **A label with both `for=` and a Stimulus click action double-toggles.**
  Prose's `shared/_toggle` does this (Rails `form.label` adds `for`), and a
  byte-for-byte port inherits it: the switch shows on, the checkbox stays
  off, the save stores the old value. Provable without the app: a scratch
  HTML file with the same markup and the controller's two functions,
  `Google Chrome --headless=new --dump-dom file://…`, `label.click()`.
  Check every ported component whose label carries a `data-action`.
- **Byte-for-byte JS is one `cmp` loop** against
  `prose-rails/app/javascript/controllers/`; do it before reading any JS.
- **A presence-only flag struct beside a value-holding settings struct.**
  `IntegrationKeys` and `StripeSettings` both read the Stripe variables.
  Not a bug while both use `setting(_:in:)`, but the "no key value in the
  HTML" test fed its marker only to the presence-only one, so the object
  holding the real secret never saw it. When a test claims "the value
  never reaches the page", check the marker is inside whatever object
  could print it.
- **A late "adopt the sibling PR's position" commit leaves stale text.**
  c539cdb moved storage after `FileMiddleware`; a doc comment
  (`DevUploads.swift`) and three PR-body lines still said the opposite.
  After any reversal commit, grep the diff for the old claim's words.
- **Merging master mid-PR stales "nothing uses X yet" sentences** (README
  and doc comments) when the merged PR is the first user.
- Fine and not worth repeating: cumulus `attach` turns a refused file into
  `ValidationFailed<M>`, removes the new file and restores the field when
  `save` throws; the admin group filter covers PATCH and PUT alike.

Related: [[cumulus-admin-pages-port-probes]],
[[cumulus-api-token-port-probes]], [[cumulus-multipart-upload-probes]].
