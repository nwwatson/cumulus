---
title: "ODM: partial updates — `$set` only the changed paths (or the ADR's recorded verdict against it)"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-writes, 05-odm-save-update-delete]
---
## Milestone & why now
M2. PRD §4.1 and epic #19 ask for "dirty-tracked partial updates
(`$set` on changed paths only)". ADR 0013 §11 deliberately emitted no
dirty-tracking storage in M1 and left M2 to choose between "a stored
snapshot and deriving `$set` paths from the `Draft` a form decoded
into".

The pull from Prose is weak. It has one admin editing a post, and M2
has no counters written concurrently. `loves_count` is M4, and M4 will
want `$inc` rather than `$set`.

If ADR 01 decides that a full replace is enough for M2, **close this
issue** with the ADR's reasoning. That is the expected "more magic than
it's worth" exit.

## App-developer API
Unchanged from 05. `save` sends fewer bytes, and an app developer never
sees the difference except through:
```swift
post.changes            // only if ADR 01 exposes it, e.g. for "status changed to published"
```
Prose does read a change: `post/notifiable.rb` asks "status changed to
published", but that is M3. In M2, setting `published_at` on publish
(draft 20) can compare against the loaded value.

## Rails analogue / deliberate divergence
ActiveModel::Dirty (`changed?`, `changes`, partial writes). In Swift
this is a snapshot taken by the macro, or a diff computed when the model
is encoded, not attribute-method interception.

## Acceptance Criteria
- [ ] `save` on a loaded model whose fields did not change sends no
      write, or a write with only `updatedAt`, as the ADR says. Assert
      this by watching the command, not by timing it.
- [ ] Changing one field sends a `$set` naming that path alone, plus
      `updatedAt`. A second field changed concurrently by another
      writer survives. This is the integration test that justifies the
      feature.
- [ ] Embedded-document changes produce dotted paths (ADR 0013 §2's
      KeyPath→BSON mapping).
- [ ] Setting an optional field to nil produces `$unset` (or `$set`
      null, as the ADR decides), and a test pins it.
- [ ] *Or*, instead of all of the above: ADR 01 records the verdict
      against partial updates, and the issue is closed referencing it.

## Tests
Mongo integration with two writers on the same document.

## Out of scope
- `$inc` and other atomic operators (M4 loves).
- Optimistic locking.
- Change history (M4 versioning).
