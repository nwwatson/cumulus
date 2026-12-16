---
name: cumulus-encrypted-field-probes
description: How PR #495 (issue #442, ADR 0073 EncryptedString / configureEncryption) was reviewed — no Blocking; base64 malleability of the stored string, the gate-queue trap for scratch probes, and what #469/#473 will meet
metadata:
  type: project
---

PR #495 (#442, 2026-12-16) had no Blocking; three Should Fix.

**Why:** #469 (webhook signing secret) and #473 (ActivityPub private key)
consume `EncryptedString`, and #480 also edits `Condition.path(_:)`.

- **Foundation base64 is lenient in two ways** (standalone `swiftc` probe,
  macOS 6.4): an extra trailing `=` and non-canonical trailing bits in the
  last character before padding both decode to the same bytes. Whitespace,
  missing padding and non-alphabet characters are refused. So any
  "v1: + base64" stored form decrypts from more than one string unless the
  code re-encodes and compares. No forgery; raised as Should Fix against
  "changing any byte gives a typed error". Linux not probed. Check whether
  the canonical check was taken. Same family as the base64url note in
  [[cumulus-signed-cookie-flash-probes]].
- `unique` and `.in` on an encrypted field trap by reading only (all go
  through `Condition.path`); no exit-test row. `readonlyFields` uses
  `fieldPath` directly and is allowed on purpose.
- The ADR 0073 decision 3 deviation (a number in the field loads as text
  through the driver's adaptive decoder, then `.malformed`) was recorded
  only in the PR body. Recurring: see [[cumulus-update-all-batches-probes]].
- `DecryptionFailed` keeps `AbortError`'s default `reason`, so a request
  log shows only "Internal Server Error". Owner-approved; grade as a note.

**How to apply:**

- With many M5 sessions running, `run-gated.sh` has two slots and
  `bin/check` runs hold them for many minutes. A ZZScratchProbe queued
  behind five runs never started in ten minutes. Do standalone `swiftc`
  probes in the scratchpad first; only queue a scratch test when the finding
  depends on it, and if you cancel, kill your own wrapper pid (it holds no
  slot while waiting) and `rm` the scratch file.
- Binding tests are sound when each varies exactly one associated-data
  component (same id and collection for field; same field for document;
  same id and BSON name for collection). Check that shape before asking for
  mutants.

Related: [[cumulus-signed-message-probes]], [[cumulus-exit-test-probes]],
[[cumulus-review-workflow]].
