---
name: cumulus-admin-pages-port-probes
description: Review notes for #445 (prose-swift PR #39, pages admin, a twin of the posts admin) — read-only review with no build, what a "second admin resource" port needs checked, and the two process gaps that recurred
metadata:
  type: project
---

#445 (2026-12-16): no Blocking, four Non-blocking. Read-only: the orchestrator
ran the gate, so nothing was built and mutants were reasoned from the test
source. About 15 tool calls.

**Why:** M5 track B ports several more admin resources as twins of
`Admin.PostsController`; they will share this shape and these gaps.

**How to apply:**

- **Twin checklist that found nothing wrong here, in the order worth
  reading:** `diff` the port's `autosave_controller.js` against master (it
  must be unchanged); read `concerns/sluggable.rb` for the validator order
  (presence, uniqueness, format, then the model's own rules); confirm the
  reserved list is written out twice (model and test) and compared by set
  and count; check every single-segment public literal in `routes.swift`
  is reserved; check the slug-`new` test exists (ADR 0037 fixed the hole
  recorded in [[cumulus-admin-posts-port-probes]]); check the
  without-token test sends fields that would otherwise save.
- **`ProseImporter` uses `Model.insert`, which skips `beforeSave`.** A
  "fix Prose's defect on save" change (publish date, sanitizing) does not
  reach imported rows until someone saves them in the new admin. Parity
  with Prose, never Blocking, but ask for a README line.
- **Recurring gaps, both Non-blocking:** the autosave criterion was again
  proven by a wiring test with no browser record (same as #403, see
  [[cumulus-autosave-json-outcome-probes]]); and a `TODO(cumulus#N)` left
  in a template for a sibling issue had no comment on that issue (`gh
  issue view N --comments`).
- Copied template comments carry stale milestone words ("the full-screen
  layout itself is M5" inside an M5 issue). Grep the new templates for
  `M[0-9]` and check each against the issue's out-of-scope section.
- The owner pre-approves deviations in the review request (publish date,
  selector fix, 18 reserved slugs, omitted link, unchanged seeds, writer
  access). Grade those as met and do not re-raise them.

Related: [[cumulus-admin-posts-port-probes]],
[[cumulus-autosave-json-outcome-probes]], [[cumulus-port-page-probes]].
