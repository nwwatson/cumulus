---
name: cumulus-odm-write-facts
description: Verified facts for planning any ODM write work (update, replace, delete, 11000 mapping, timestamps) — MongoKitten 7.16.3 has no replaceOne, UpdateReply/DeleteReply field meanings, mongod 8 reply shapes for duplicate/missing/identical replaces, the prefixed E11000 message on updates, the throwaway-container mongosh probe recipe, and the ADR 0026 issue split
metadata:
  type: project
---

Verified 2026-12-01 (MongoKitten 7.16.3 checkout, `mongo:8` = 8.2.6) while
planning #203. Re-check on a driver or server bump.

**Driver**
- MongoKitten has **no `replaceOne`**. `MongoCollection.updateEncoded(where:to:)`
  sends `{ q, u: <encoded model> }` with `multi`/`upsert` unset; a `u`
  without `$` operators is a replacement. `upsertEncoded` sets `upsert: true`.
- `UpdateReply.updatableCount` = server `n` (matched); `updatedCount` =
  `nModified`; `writeErrors: [MongoWriteError]?` (`index`, `code`,
  `message`). `DeleteReply.deletes` = `n`. The update/delete helpers return
  the reply unchecked (only `insertMany` looks at `ok`). A command-level
  failure (`ok` not 1) fails to decode as the reply and `executeCodable`
  throws `MongoGenericErrorReply`.

**Server replies (all `ok: 1`)**
- Replace hits a unique index: `n: 0`, `writeErrors[0].code == 11000`.
  So a write path must read `writeErrors` **before** the matched count, or
  a duplicate is reported as "not found".
- Missing `_id`: `n: 0`, no `writeErrors`.
- Replacement identical to the stored document: `n: 1`, `nModified: 0`.
  "Not found" is `n == 0`, never `nModified == 0`.
- A replacement removes every key it does not carry (a `nil` optional
  encoded with `encodeIfPresent`, or a field the struct does not declare).
- The update path's duplicate message is prefixed: `Plan executor error
  during update :: caused by :: E11000 duplicate key error collection:
  db.coll index: slug_1 dup key: { slug: "a" }`. Insert's starts with
  `E11000`. Assert/parse with a search, never a prefix or anchor.
- Other update write errors exist: 121 (collection validator), 66 (`_id`
  altered).
- No delete refusal could be provoked: capped and validated collections
  both delete normally on 8.2.6.

**Probe recipe (no local mongod needed):** `docker run -d --rm --name
<unique> mongo:8`, poll `docker exec <name> mongosh --quiet --eval
'db.runCommand({ping:1}).ok'`, then `docker exec <name> mongosh --quiet
<db> --eval '…db.runCommand({update: …})…'` printing
`JSON.stringify(reply)`, then `docker rm -f`. About 10 s. The `mongo:8`
image is pulled locally. Use `perl -e 'select(undef,undef,undef,1)'` for a
wait (foreground `sleep` is blocked for the planner).

**Design state (ADR 0026, accepted 2026-12-01)**
- `create`/`save`/`delete` + `WriteContext` + `stampTimestamps` = #203;
  rules, `ValidationErrors`, `ValidationFailed`, 11000 → field error =
  #204; hooks = #205; #206 closed (full replace). #203's plan adds no hook
  or validation requirement and names the update-side error
  `UpdateFailed<M>` (ADR 0026 §6 says only "the update equivalent") —
  check `Sources/CumulusData` for what actually merged before relying on it.
- The clock seam was planned as `package` on `Database` (`clock`,
  `withClock`); there is no app-facing clock API. A later issue whose app
  tests need pinned time must raise it.
- `stampTimestamps` must be a protocol **requirement**: generic `extension
  Model` code only reaches a macro-emitted method through a witness
  (`collection` is the existing requirement + default + macro precedent).
- Macro facts relevant here: `StoredProperty` does not record `let`/`var`
  (a `let` without a default is a legal stored property); no macro
  expansion pin declares `createdAt`/`updatedAt`; prose-swift models all
  declare both as `var … : Date` and import Foundation.
- `IndexPreparer.prepare(models:on:options:)` is `package` and is how a
  test creates a declared unique index.

**Why:** the check-order and `n` vs `nModified` facts are where a plausible
write implementation is silently wrong; they cost a container probe to
establish.

**How to apply:** cite for #204 (11000 mapping), #205, any M4 counter
(`$inc`) design, and any plan touching `Model+Write.swift`. Related:
[[cumulus-macro-and-bson-facts]], [[cumulus-fixture-and-test-facts]],
[[public-type-naming-facts]], [[cumulus-issue-overlap]].
