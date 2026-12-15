---
name: cumulus-autosave-json-outcome-probes
description: Review notes for #403 (FormOutcome json: twin, ADR 0063 decision 6, plus the prose-swift autosave port) — what to check when a Prose Stimulus controller is ported onto a page that kept its M2 HTML form
metadata:
  type: project
---

#403 (2026-12-15) spans two repos: cumulus adds `json:` on
`FormOutcome.redirect`/`.invalid`; prose-swift (worktree
`../prose-swift-403`) ports `autosave_controller.js`. Read-only review, no
builds (prose-swift's `Package.swift` points at `../cumulus`, which lacks the
change until it merges). Framework half clean; one finding raised as
Blocking-for-owner-decision in the port.

**Why:** the port's server tests all pass while the browser behaviour the
acceptance criterion names is changed by a `data-action` no Swift test runs.

**How to apply:**

- **A ported Stimulus controller inherits Prose's page assumptions.** Prose's
  editor has no submit button ("never submits a form", M2 draft 20
  decision 1), so `submit->autosave#preventSubmit` is harmless there. The port
  kept the M2 Save button and copied the action, so with JavaScript on the
  button no longer submits and the 422 error list is unreachable. For any
  `/port` of JS, diff the Rails view's `data-action` against what the ported
  page still contains (buttons, sibling forms) rather than only diffing the
  `.js` file.
- **`history.replaceState` to a new slug leaves server-rendered siblings
  stale.** `edit.html` renders the delete form and the lazy versions
  `turbo-frame` with `savedSlug`; after an autosave rename both point at a
  slug that 404s. Grep the page for every other use of the value the script
  rewrites.
- **Request tests that "send what the script sends" should be checked field
  by field.** The autosave tests pin `slug` on every PATCH; the real new page
  sends it blank, so the slug-regenerates-from-title path (inherited from
  Prose's `Sluggable`) is unpinned.
- Facts verified here, reusable: the admin layout has `context.csrfMetaTags`
  (so `X-CSRF-Token` is real, and the body field carries it too);
  `FormToken.isValid` passes on either carrier; a token failure is a fixed
  HTML 422 even for a JSON request (ADR 0039 decision 6), which
  `response.json()` turns into "Save failed" plus a 5 s retry;
  `ErrorPagesMiddleware.prefersHTML` is the shared Accept rule; Tailwind
  output is not committed (`app/assets/builds` is ignored), so new utility
  classes cannot be checked statically.
- The M4 ledger tick for a two-repo issue lands in the cumulus PR; check the
  prose-swift PR exists and carries the manual browser record before
  accepting the tick. Neither PR existed at review time.

Related: [[cumulus-form-token-probes]], [[cumulus-post-versions-port-probes]],
[[cumulus-admin-posts-port-probes]].
