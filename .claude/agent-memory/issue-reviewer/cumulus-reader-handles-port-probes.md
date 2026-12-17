---
name: cumulus-reader-handles-port-probes
description: Review notes for #471 (prose-swift PR #65, reader handles, PATCH /handle, handle_availability) — read-only review, what to check when two ports both add rules to one model, and the recurring PR-body gaps
metadata:
  type: project
---

#471 (2026-12-17): no Blocking, two Should fix (both process), five nits.
Read-only, nothing built; about ten tool calls.

**Why:** later M5 ports will again land a second set of rules on a model
another port already validates, and will again answer JSON beside the
resume filters.

**How to apply:**

- **Two ports, one model.** When the second port moves rules into a helper
  (`handleRules`), diff the helper against the inline rules master had:
  same rules, same order (error order is pinned by tests), one
  `beforeValidation`. Then ask what the *first* port's rules now do to the
  second port's action: a whole-document `save` runs every rule, so
  `errors.fullMessages.first` can print another field's error in a
  single-field form. Nit unless an app writer can store the bad value.
- **"Read-only, sets no cookie" beside resume filters:** `Session.resume`
  deletes an expired session and `ResumeSubscriberSession` deletes a stale
  cookie on any GET. Grade as met when the plan and the doc comment say so;
  check both halves have a test (the session half usually does not).
- **PR body gaps that recur:** "Linux: pending" left in the gate section
  (Should fix, CI is off), per-suite test counts that do not match
  `grep -c "@Test"`, and deliberate differences from Prose listed in the PR
  body but not in the port's `README.md`.
- A test helper with an optional argument (`patch(app, nil, …)`) often has
  no caller passing nil: grep the callers before crediting the nil path.

Related: [[cumulus-admin-pages-port-probes]], [[cumulus-auth-port-probes]].
