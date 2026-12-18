---
name: cumulus-admin-profile-port-probes
description: Review notes for #449 (prose-swift PR #62 + cumulus #559, admin profile with Markdown bio and avatar variants) — no Blocking; the read-only checklist that covered the security questions, and the two gaps found
metadata:
  type: project
---

#449 (2026-12-17): no Blocking, three Should fix. Read-only (the
orchestrator ran the gate); about 20 tool calls, only `swift format lint`
run.

**Why:** #471 (reader handles) and #465 (passkeys, password change) add
more forms on `Identity`/`User` with the same shape.

**How to apply:**

- **Compare the sanitizer preset with the Rails call it replaces, not
  with "is it safe".** Prose shows the bio through Rails' default
  `sanitize` (keeps `img`, `h4`-`h6`, `hr`); the port reused
  `HTMLSanitizer.comment` (15 elements, no `img`, forced `rel`/`target`).
  Safe, but a deviation the README list missed. Any reuse of `.comment`
  for non-comment text deserves this check.
- **`apply(draft)` with all-optional fields clears what a request omits.**
  Rails `update(permit(...))` leaves unsent attributes alone. Fine while
  the one form sends everything; ask for a doc line or present-keys-only.
- **The unique-index race is answered by reading `Model.save`**:
  `duplicateKeyFailure` turns E11000 on a single-field unique index into
  `ValidationFailed` with the `.unique` rule's message. Ports do not test
  it; that is acceptable when the plan says so.
- **"nil is not stored as null" is proved by a test that saves two
  documents with nil under a sparse unique index** through `save`, not by
  reading the encoder.
- **New validations on an existing model:** grep `.create(on` / `.save(on`
  for that model; `insert` and `firstOrInsert` skip rules and hooks, so
  seeds must derive hook-written fields themselves (here `bioHTML`).
- **`Closes #N` on the cumulus docs PR while the port PR is in another
  repo** recurs ([[cumulus-fresh-db-default-probes]]): ask for merge order.

Related: [[cumulus-newsletter-settings-port-probes]],
[[cumulus-site-settings-port-probes]], [[cumulus-sanitizer-preset-probes]].
