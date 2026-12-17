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

**Validation-layer facts (probed 2026-12-03 planning #204; 6.4.2 macOS,
stub probe also on 6.2.4 noble; real-module scratch copy on macOS only)**
- **ADR 0026's type name `Validation<M>` clashes with Vapor's public
  `struct Validation`.** In a file importing Vapor beside CumulusData,
  `[Validation<Post>]` fails with `cannot specialize non-generic type
  'Validation'` (Vapor's wins silently, no ambiguity diagnostic); it
  compiles with only CumulusData + Foundation, which is why the ADR's
  probe missed it. `ValidationRule`, `ValidationErrors`,
  `ValidationFailed` are free. #204's plan gates on an extends-record;
  check `docs/adr/` for the chosen name before writing the type anywhere.
  Lesson: probe every ADR-proposed public name with `import Vapor`
  ([[public-type-naming-facts]]) even when the ADR is already accepted.
- `Regex` is not `Sendable` on either toolchain: no `static let` regex, no
  capture in a `@Sendable` closure. A factory parameter `@autoclosure
  @escaping @Sendable () -> Regex<Output>` keeps the call site
  `.format(\.slug, Slug.format)` and works when `Slug.format` is a
  computed static; a local regex variable is refused at the call.
- A generic `KeyPath<M, V> & Sendable where V: Encodable` accepts `V =
  String?`; the nil encodes to `{field: null}`, which matches every
  document lacking the field. Add a `KeyPath<M, V?>` overload whenever nil
  must behave differently (specificity picks it).
- Overload picks verified by running: `String` / `String?` / generic `V?`
  / `[E]` factories resolve as written; `.presence(\.int)` is `no exact
  matches`. Wrong-root wording is identical on both toolchains (`cannot
  convert value of type 'KeyPath<Category, String>' to expected argument
  type 'KeyPath<Post, String>'`).
- Duplicate-key message shape: `[prefix]E11000 duplicate key error
  collection: <db>.<coll> index: <name> dup key: { <field>: <value> }`.
  Embedded: `index: seo.slug_1 dup key: { seo.slug: … }`; `_id`: `index:
  _id_`; missing field on a non-sparse unique index: `dup key: { handle:
  null }`. Two violated indexes report one. The collection name and the
  duplicated value (user input) appear verbatim, so match by anchoring on
  the first `E11000 duplicate key error collection: ` and `hasPrefix`
  with `<db>.<coll> index: <name> dup key: `; never `contains(name)`
  (`slug_1` is a prefix of `slug_1_title_1`). The reply's `keyPattern` is
  not exposed by `MongoWriteError`. `MongoDatabase.name` is public.
- A race between a pre-check and the write needs no test seam: a
  `.custom` rule after `.unique` gets `write.db` and inserts the collider.
- A trailing closure passed to a `withApp`-style helper that contains
  `#expect(try await …)` must spell `{ db async throws in`; otherwise the
  macro expansion reports "errors thrown from here are not handled".
- Rails claims are runnable locally: `~/.local/share/mise/installs/ruby/
  4.0.10/bin/ruby` with `require "active_model"` (8.1.4.1) and
  `active_support/core_ext/string`; put non-ASCII in `\u{…}` escapes.
  Verified: `allow_blank` passes whitespace-only through length min and
  max; Prose's slug `format:` has no `allow_blank`, so a blank slug gives
  two messages in Rails; `"author_id".humanize` is `Author`; `length`
  counts code points.
- No mongod on `localhost:27017` in planner sessions; publish a throwaway
  `mongo:8` on a spare port (`-p 127.0.0.1:27204:27017`) and point
  `CUMULUS_TEST_MONGO_URL` at it. A cold scratch `swift build
  --build-tests` was not timed this run; budget 10 min and background it.

**Multi-document update (#295, 2026-12-09):** `MongoCollection.updateMany(where:
Document, to: Document)` sets `multi: true`; a `to:` of `$` operators is an
update. Same `UpdateReply` (`updatableCount` = `n`), same read-writeErrors-
first rule. MongoKitten ignores task cancellation mid-command, so a loop
that should stop on cancel needs its own `Task.checkCancellation()`.

**`$inc` facts (#392, ADR 0066, probed 2026-12-15 on mongod 7.0.50 via
mongosh; stub-probed swiftc 6.4.2 + 6.2-noble)**
- All `$inc` refusals are `ok: 1` + `writeErrors`, so `updateAll`'s
  existing check maps them to `UpdateAllFailed`: past `Int64.max` = code
  2 (value unchanged), non-numeric stored value = code 14, `$inc` + `$set`
  on one path = code 40. Missing field → int64 `by`; stored int32 + int64
  amount → int64; `by: 0` → `n: 1, nModified: 0`.
- In the BSON package `Int` IS the int64 `Primitive` on 64-bit platforms
  and `Int64` is **not** a `Primitive` (only under a 32-bit flag). An ADR
  or issue that says "`Int64` in the document" means a plain `Int`; pin
  the wire type with a `{$type: "long"}` count, not a Swift cast.
- A single-overload `KeyPath<M, Int>` factory refuses other field types
  with `cannot convert value of type 'KeyPath<Post, String>' to expected
  argument type 'KeyPath<Post, Int>'` (same for `Optional<Int>`, `Int32`,
  `Double`), identical on both toolchains, with `set`/`addToSet` overloads
  present.
- A signature-only diagnostic can be probed on a 30-line stub (same
  overload set) in seconds when the worktree has no `.build`; the real
  module is then covered by the CompileFail harness's positive control.
- `Tests/CumulusDataTests/CompileFail/` is excluded as a directory: a new
  fixture needs no `Package.swift` edit. Status-line pointers ("extended
  by 00NN") on an older ADR are added by the extending PR (0054 did it to
  0046); the body stays untouched.
- A caller-started `mongo:7` may be on `localhost:27017` in pipeline runs
  (it was for #392), unlike earlier planner sessions; check `docker ps`.

**#410 (delete returns Bool, ADR 0067), verified 2026-12-15 on 6.4.2**
- `@discardableResult` does not silence `try? await x.f()`: it fails with
  `result of 'try?' is unused` under warnings-as-errors; `_ = try?` is
  clean. Plain `try await` statements (also in a one-line `for` body) stay
  clean. So giving any `Void` API a discardable result means grepping
  every `try?` call site, in Cumulus and in prose-swift.
- A `Sources/CumulusData` signature change with byte-identical generator
  output does not trigger CLAUDE.md's generator-build rule, but that run
  is the only build of generated apps against the new signature — plan it
  as optional and reported.
