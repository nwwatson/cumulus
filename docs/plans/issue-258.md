# Issue #258: Gap: db prepare --force drops before it creates; a refused rebuild leaves the collection with no index

## Understanding

`db prepare --force` resolves a conflict by dropping the live index and then
creating the declared one (`IndexPreparer.prepare`: every `plan.drops` entry,
then every `plan.creates` entry). When the server refuses the create — the
issue's case is `E11000` on a unique index over two documents without the
field — the collection is left with neither index, and the stop line
(`stopped at the error; created before it: nothing`) does not mention the
drop.

The issue asks for three things:

1. A refused rebuild never leaves the collection without the index it had.
2. The stop line names the drops that already happened.
3. The failure mode is documented in `docs/cli/db-prepare-output.md` and in
   `db prepare --help`.

No new flag is needed and none is planned.

**Label note.** The issue is `kind:gap` but names no Prose source file. That
is expected here and not a defect: the gap is in the framework's own index
preparer, found by the #214 deploy probe, and there is no Rails behaviour to
port. The source of truth is scenario S2c in
`docs/demos/m2/index-migrations/README.md` and `transcript.txt`, which was
read for this plan.

### Chosen approach: prove first, restore as the net

The coordinating session asked for "build the declared index under a
temporary name before dropping the old one", with "recreate the dropped
index when the create is refused" as the fallback. Both are planned, each
where the server allows it:

- **Proof index (the primary path)** for every declared index that is
  neither sparse nor text. The declared keys and `unique` flag are built
  first under the name `cumulus_prepare_<declared name>` with
  `partialFilterExpression: { _id: { $exists: true } }`. That filter matches
  every document, so the build accepts or refuses exactly what the declared
  index would. If it is refused, nothing has been dropped and the run stops.
  If it succeeds: drop the old index, create the declared one beside the
  proof, drop the proof.
- **Restore on refusal (the net)** for sparse and text declarations, which
  cannot be proved (reasons below), and for any declared create that is
  refused after its drop. The dropped index is recreated from its raw
  `listIndexes` document.

Why the filter is needed (all probed, see "Server facts"): there is no index
rename; a plain temporary index with the declared options cannot stay while
the declared one is created (identical keys and options under two names is
refused, code 85), and it cannot be built at all when the old index differs
only in an option outside the server's index signature (TTL, `hidden`). A
partial filter is part of the signature, so the proof coexists with both the
old and the declared index. A side effect worth having: for a unique
declaration the proof enforces the declared uniqueness from before the drop
until after the create.

Why sparse and text are not proved:

- **Sparse.** The server refuses `sparse` together with
  `partialFilterExpression` (code 67). An `$exists` filter imitates sparse
  for simple fields but is stricter for a dotted path through an array of
  subdocuments (probed: the sparse unique build passes, the `$exists` one is
  refused). A proof that can refuse a legal rebuild is worse than no proof.
- **Text.** A collection holds one text index; a second is refused whatever
  its name or filter (code 67).

Why not restore alone (the fallback as the only mechanism): it drops before
it knows, so the issue's own scenario would still go through a period with
no index, and the restore can itself be refused if duplicates arrive in that
period. The proof path changes nothing at all when the data refuses.

### Server facts this plan rests on

Probed with `mongosh` against a throwaway `mongo:8` container, server
**8.2.6** — the image the test server, the generated `compose.yaml` and the
CI workflow all use. Not probed on any older server.

| Fact | Result |
| --- | --- |
| Same keys, other name, different `unique`/`sparse` | Allowed; they are part of the index signature. |
| Same keys, other name, same `unique`/`sparse`, no filter | Refused, 85 `IndexOptionsConflict` ("Index already exists with a different name"). |
| Plain same-keys index beside a TTL or `hidden` index of another name | Refused, 85 ("An equivalent index already exists with a different name and options"). |
| Proof (`{ _id: { $exists: true } }` filter) beside: a unique sparse index, a plain index, a TTL index, a partial index with another filter | Allowed in every case. |
| Proof over data the declared unique index would refuse | Refused, 11000; the message names the proof index (`index: cumulus_prepare_handle_1 dup key: { handle: null }`); no index is left behind; the old index is untouched. |
| Old index dropped, proof live: insert a duplicate | Refused, 11000, naming the proof index. |
| Declared index created beside its proof | Allowed. Then `dropIndexes` on the proof succeeds. |
| The same proof created twice | `ok: 1`, note "all indexes already exist". |
| Proof name already used by an index with another spec | Refused, 86 `IndexKeySpecsConflict`. |
| `sparse` with `partialFilterExpression` | Refused, 67. |
| A second text index, with or without a filter | Refused, 67. |
| `createIndexes` sent a raw `listIndexes` document (with `v`; TTL plus `hidden`; partial filter plus expanded collation; text with `weights`, `default_language`, `language_override`, `textIndexVersion`; unique sparse) | Accepted; the relisted documents are identical to the originals. |
| Text build over a document whose `language` field holds an unknown language | Refused, 17262. |
| Compound build over a document with two array keys | Refused, 171 `CannotIndexParallelArrays` (so a non-unique build can be refused too). |
| Index name of 316 characters | Accepted. |
| `dropIndexes` on a missing name | Refused, 27 `IndexNotFound`. |

Read, not run: MongoKitten 7.16.3's `CreateIndexes.Index` has a public
`partialFilterExpression: Document?`; `MongoConnection.executeEncodable` and
`MongoServerReply.assertOK()` are public, and `assertOK()` throws the
`MongoGenericErrorReply` that `IndexPreparer.refusal` already catches.

## Milestone

M2 (Admin CRUD). PRD §5 lists "index migrations" in M2; epic #19's item
"Index migrations exercised in anger" is the pull. The Prose need: the M2
port changes `identities.handle_1` from unique sparse to unique against the
deployed M1 database, and #214's probe showed the operator's documented way
out (`--force`) can leave `handle` with no uniqueness at all.

## ADR Coverage

No new API surface. `IndexPreparer`, `IndexPlan` and `IndexReport` are
`package` types; app developers see only the `db prepare` output and help
text, which ADR 0013 §8 leaves to `docs/cli/db-prepare-output.md`. No flag
is added. No dependency is added. If the implementer finds a flag is needed
after all, stop and run `/design-api`.

## Files to Touch

- `Sources/CumulusData/IndexPlan.swift` — add the proof-name constants and
  helpers; add `IndexPlan.replacements`; make `diff` ignore proof-named live
  indexes when matching by keys and drop leftover proof indexes under
  `--force`.
- `Sources/CumulusData/IndexPreparer.swift` — the new execution order
  (proof, drop, create, drop proof), the restore from the raw listed
  document, the report fields for a restore or a loss, the new stop line and
  the `restore`/`lost` lines.
- `Sources/CumulusData/DatabaseCommands.swift` — `forceHelp` text, and the
  doc comment on `DatabasePrepareCommand`.
- `Sources/cumulus/Db.swift` — the `--force` help text of `cumulus db
  prepare` (a second copy; the CLI does not link CumulusData).
- `docs/cli/db-prepare-output.md` — `--force` row, a new "How `--force`
  replaces an index" section, the new lines, the changed stop line.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` — new real-Mongo
  cases; one existing stop-line pin changes.
- `Tests/CumulusDataTests/IndexPlanTests.swift` — `diff` cases for proof
  names and `replacements`; report-line cases; one existing stop-line pin
  changes.
- `Tests/CumulusDataTests/IndexTests.swift` — help pin for the App-side
  text.
- `Tests/CumulusCLITests/DbCommandTests.swift` — help pin for the CLI-side
  text.
- `docs/issues/m2/README.md` — tick the #258 line only.

## Order of Operations

0. Rebase on `origin/master`. Confirm a MongoDB answers at
   `CUMULUS_TEST_MONGO_URL` (default `mongodb://localhost:27017/cumulus_test`)
   and that it is server 8.x (`db.version()`); the suites skip when it is
   absent, and a skipped run proves nothing here.

1. **`IndexPlan.swift`: names and the plan.**
   - `IndexPlan.proofPrefix = "cumulus_prepare_"`,
     `proofName(for: IndexSpecification) -> String` (prefix + declared
     name), `isProofName(_:)`.
   - A computed `IndexSpecification.isProvable`: `text == nil && !sparse`.
   - New stored property `replacements: [Conflict]`: under `force`, the
     resolvable conflicts in order (the ones whose live index is not `_id_`).
     `drops` and `creates` keep exactly what they hold today, so `--check`
     output, pending counts and `isEmpty` do not change.
   - In `diff`, the `else if` that matches a live index by keys (or
     text-and-text) skips a live index whose name is a proof name. A proof
     index is never the live side of a conflict.
   - In `diff`, under `force`, undeclared indexes with a proof name move
     from `undeclared` to `drops`, as `prune` moves all of them. With
     neither flag they stay `undeclared` and print the usual
     `(kept; --prune drops it)` line.
   - Verify: `swift test --filter IndexPlanTests`.

2. **`IndexPreparer.swift`: read the raw documents.** Add a function that
   returns each live index with its raw listed `Document`, and keep
   `liveIndexes(of:on:)` as a wrapper over it (two test files call it). The
   raw documents stay out of `LiveIndex`, so its equality and every
   `IndexPlanTests` fixture are unchanged.

3. **`IndexPreparer.swift`: the execution order**, per collection, when not
   checking:
   1. Drop every `plan.drops` entry that is not the live side of a
      replacement (pruned indexes and leftover proof indexes). Record in
      `dropped`.
   2. Create every `plan.creates` entry that is not the declared side of a
      replacement. Record in `created`. A refusal here stops the run before
      any conflicting index is touched.
   3. For every replacement whose declared index `isProvable`, create its
      proof: the declared keys, `unique` when declared, the proof name,
      `partialFilterExpression: ["_id": ["$exists": true]]`. A refusal
      stops the run; the error carries the **declared** index name (the
      server's message names the proof index). All proofs are built before
      any drop, so a later proof's refusal cannot follow an earlier
      replacement's drop.
   4. For every replacement in order: drop its live index unless this run
      already dropped it (two declarations can share one live index), record
      it in `dropped`; create the declared index, record it in `created`;
      drop the proof if one was built. Proof creates and drops are not
      recorded in `created`/`dropped`.
   5. If the declared create in step 4 is refused and the replacement's live
      index was dropped in this run: send `createIndexes` with the raw
      listed document (minus an `ns` key if present) through
      `executeEncodable` + `assertOK()`. Record the outcome on the report:
      restored, or refused with the server's error.
   6. On any stop after a proof was built, drop every proof still live. A
      server refusal of that cleanup drop is not reported: the first error
      stays the reported one, and a proof left behind is reported by the
      next run as `undeclared`. Say so in a comment. Errors that are not
      server refusals keep propagating as they do today.
   - Update the doc comment on `prepare` to describe this order.

4. **`IndexPreparer.swift`: the report.**
   - `IndexReport` gains the restore outcome (one per run at most, since a
     refusal stops the run): the restored `LiveIndex`, or the `LiveIndex`
     plus the refusal.
   - Lines, after the `error` line and before the stop line:
     - `restore    <collection>.<index>  <live definition>` when restored.
     - `lost       <collection>.<index>  <live definition>; dropped, and the
       server refused to put it back: <message> (<codeName>, code <n>)` when
       the restore was refused.
   - The stop line becomes
     `stopped at the error; dropped before it: <names or nothing>; created
     before it: <names or nothing>`. Names are `<collection>.<index>` across
     every collection in the report, in order. A restored index is followed
     by ` (restored)`.
   - Summary: `restored 1 index` after `dropped N index(es)` when a restore
     succeeded.
   - Exit status logic is unchanged (`error != nil` is already 1).
   - Truth check for the wording: every recorded drop and create precedes
     the error, because an error stops the run; the restore happens after
     it, which is why it is a suffix and not a removal from the list.

5. **Help text**, the same sentence in `DatabasePrepareCommand.forceHelp`
   and in `Db.Prepare`'s `--force` help. It must keep the words
   "Data-affecting" (pinned) and say: the declared index is built first
   under a temporary name `cumulus_prepare_<name>`, so a rebuild the data
   refuses stops before anything is dropped; a sparse or text index cannot
   be checked that way, is dropped first, and is put back if the rebuild is
   refused; `--check` cannot foresee a refusal.

6. **`docs/cli/db-prepare-output.md`.**
   - `--force` row: replace "queries lose the index while it rebuilds, and a
     unique index stops enforcing uniqueness until it is rebuilt" with the
     accurate split — queries can lose the index during the swap; a proved
     unique index is enforced throughout by the proof; a sparse or text
     index is not enforced between its drop and its create.
   - New section "How `--force` replaces an index": the four steps, the
     proof name, which declarations are proved and why the other two are
     not, the restore, that a rebuild takes two index builds and one extra
     index slot per conflict while it runs (a collection holds 64), that
     `--check --force` prints `would drop`/`would create` and cannot foresee
     a refusal, that proof builds print no line of their own, and what a run
     killed midway leaves: a `cumulus_prepare_…` index, reported as
     `undeclared`, never treated as a conflict, dropped by `--force` or
     `--prune`; a plain `db prepare` still creates the declared index
     beside it.
   - Per-index table: add `restore` and `lost`; extend the `error` row to
     say the message can name `cumulus_prepare_<name>` and that this means
     nothing was dropped.
   - Summary table: the new stop line and `restored 1 index`.
   - State the server version the coexistence rules were probed on (8.2.6).

7. **Tests** (see Test Strategy). Change the two existing stop-line pins in
   the same commit as step 4.

8. Tick `#258` in `docs/issues/m2/README.md`. Run `swift format`, then
   `bin/check`; state the result in the PR body, and state that the Mongo
   suites ran (not skipped) with the server version.

## Test Strategy

All Swift Testing. Real MongoDB for preparer behaviour; no driver mocks.

**`IndexIntegrationTests`** (suite "Index integration"). Each new case
declares its own `@Model("index_…")` and collection, is its only writer, and
asserts through `listIndexes`, as the file's header requires. Cases that
compare option values read the raw listed documents (the file's `Listed`
helper drops them; `TextSearchIntegrationTests.rawIndexes` shows the shape).

1. *"a refused --force rebuild drops nothing"* — the acceptance case and the
   issue's scenario. Live `handle_1 { handle: 1 } unique sparse`, one
   document with a handle and two without; the model declares
   `Index(\.handle, unique: true)`. `--force`: exit 1; raw listing equals
   the listing before; the `error` line contains the collection-qualified
   declared name, `E11000` and `cumulus_prepare_handle_1`; the lines contain
   exactly `stopped at the error; dropped before it: nothing; created before
   it: nothing`; no line starts with `drop ` or `dropped `. Then delete one
   of the two documents and run `--force` again: exit 0, the `drop` and
   `create` lines, the listing is `_id_` and a non-sparse unique `handle_1`,
   and no index name starts with `cumulus_prepare_`. This case fails on
   master at the listing assertion; confirm that before the fix.
2. *"a sparse rebuild the server refuses is put back"*. Live `slug_1
   { slug: 1 }` made by hand with `expireAfterSeconds: 3600`; two documents
   with the same slug; the model declares `Index(\.slug, unique: true,
   sparse: true)`. `--force`: exit 1; lines hold the `drop` line, the
   `error` line, `restore    … { slug: 1 } with expireAfterSeconds`, the
   stop line `dropped before it: <c>.slug_1 (restored); created before it:
   nothing`, and `restored 1 index`; the raw listing equals the one before,
   which pins that the option's value came back.
3. *"a text rebuild the server refuses is put back"*. Live `body_text` made
   by hand with `languageOverride = "lang"`; one document `{ body: "x",
   language: "klingon" }` (legal under that index); the model declares
   `.text(\.body)`. `--force`: exit 1; the error line holds `17262` or
   "language override unsupported"; raw listing equals the one before.
4. *"a dropped index the server will not take back is reported as lost"*.
   Live `b_1` with keys `{ a: 1 }`; two documents with the same `b`; the
   model declares `Index(\.a)` and `Index(\.b, unique: true, sparse: true)`.
   Both declarations conflict with the one live index. `--force`: the proof
   for `a_1` builds, `b_1` is dropped, `a_1` is created, the `b_1` create is
   refused, and the restore of the old `b_1` is refused with 85 because
   `a_1` now holds its keys. Assert the `lost` line, the stop line naming
   the drop and the create, exit 1, and the final listing (`_id_`, `a_1`).
   This is the only deterministic refusal of a restore found; it is what
   pins that branch against a real server.
5. *"the stop line names a drop made before the error"*. An undeclared
   `legacy_1`, two documents with the same slug, the model declares
   `Index(\.slug, unique: true)`; run with `prune: true`. Assert `dropped
   before it: <c>.legacy_1; created before it: nothing`.
6. *"a leftover proof index does not block a plain prepare"*. Create
   `cumulus_prepare_slug_1 { slug: 1 } unique` with the proof filter by
   hand and nothing else; plain prepare: exit 0, `create` line for `slug_1`,
   an `undeclared` line for the proof, no `conflict` line. Then
   `force: true`: a `drop` line for the proof, and the listing is `_id_`,
   `slug_1`.

Not pinned, and said so in the doc as probed only: that the proof enforces
uniqueness between the drop and the create. A test cannot insert between
two steps of one `prepare` call.

**Existing integration cases** keep passing unchanged in meaning: "a flipped
unique … --force rebuilds it" and "an option the declaration cannot express
…" now go through a proof (the second builds a proof beside a partial index
with another filter — probed); the two `TextSearchIntegrationTests` force
cases take the unproved path. After each forced run in those cases, add an
assertion that no `cumulus_prepare_` index remains.

**`IndexPlanTests`.**
- `diff`: `replacements` holds the resolvable conflicts under `force` and is
  empty otherwise; a conflict against `_id_` is not a replacement; a live
  proof-named index with the declared keys is not a conflict (the declared
  index is a plain create); a proof-named undeclared index is kept with no
  flag, dropped under `prune`, dropped under `force`.
- "report lines and exit status": stop line with nothing/nothing, with drops
  only, with a restored index, with a lost one; the `restore` and `lost`
  lines; `restored 1 index`.

**Pins that change, and why it is not a regression.**
`IndexIntegrationTests` ("a unique index over duplicates surfaces the
server's error") and `IndexPlanTests` ("server error") pin `stopped at the
error; created before it: …`. Both move to the new wording; acceptance
criterion 2 asks for exactly that change.

**Help.** `IndexTests` "--prune's help names the drain rule": also expect
`forceHelp` to contain `cumulus_prepare_` and `--check cannot`.
`DbCommandTests` "--help names the drain rule": the same two expectations on
`Db.Prepare.helpMessage(columns: 1000)`.

**Gate.** `bin/check`. `Db.swift` changes help text only, not a generator,
so `CUMULUS_GENERATOR_BUILD=1` is not required. Nothing here is
platform-specific; no container run is planned.

## Non-Goals

- No new flag, and no change to what `--check`, `--prune` or a plain
  `db prepare` do to healthy databases.
- Do not touch `Sources/cumulus/AppTemplate/compose.yaml`, `.env.example`,
  or the generated README. The README section "When db prepare fails at
  start" is #257, a later PR.
- Do not reword the `N conflict(s); rerun with --force to drop and recreate
  (data-affecting)` line. It is pinned in five places and in the #214
  transcript, and with this fix following it is safe.
- Do not rewrite `docs/demos/m2/index-migrations/` — it is the record of a
  run against the old behaviour.
- Do not imitate sparse with an `$exists` or `$or` filter to prove sparse
  declarations; it can refuse a legal rebuild (probed).
- Do not pre-check data with queries or aggregations instead of an index
  build; only the server's own build decides.
- Do not add lines for proof builds, a TTL or partial-filter option on
  `Index`, a `collMod`-based in-place conversion, or retry logic.
- Do not put the raw listed document into `LiveIndex`.
- Tick only the #258 line in `docs/issues/m2/README.md`.

## Risks

- **Server version.** The design relies on `unique`, `sparse` and the
  partial filter being part of the index signature, probed on 8.2.6 only.
  On a server where a proof is refused for a non-data reason the run stops
  with an `error` line and nothing dropped — safe, but `--force` would then
  never succeed. The doc states the probed version.
- **Two builds per proved conflict.** On a large collection `--force` takes
  about twice as long, and needs one free index slot per conflict. At the
  64-index limit the proof is refused and nothing is dropped.
- **The proof constrains writers while it lives.** For a unique declaration
  an old app version still running may get `E11000` naming
  `cumulus_prepare_…` during the swap. That is the declared constraint
  arriving a moment early; `--force` is already documented as a by-hand run.
- **A killed run can leave a proof index**, which keeps enforcing the
  declared constraint. Step 1's `diff` changes make the next run report and
  remove it; case 6 pins that.
- **The restore is best effort.** It can be refused (case 4) or the process
  can die between the drop and the restore. The proof path exists so that
  the common unique case never depends on it.
- **Raw command path.** Sending a `Document` array through
  `executeEncodable` was read, not run. Cases 2 and 3 are its proof; if the
  encoding is wrong they fail first. The command struct's first stored
  property must be `createIndexes` (the `ListIndexes` struct in the same
  file is the precedent).
- **Hidden coupling.** `IndexReport.lines` is the output contract; any
  wording drift breaks `IndexPlanTests`, both integration suites and the
  doc. Change pins and doc in the same commit as the code.

## Complexity Assessment

high — the preparer's execution order changes from two flat loops to a
proved swap with a restore path and crash-leftover handling, the planner and
the output contract change with it, and six new real-MongoDB cases are
needed to pin behaviour that depends on server index-signature rules.

## Amendment (review of #265)

Everything above is implemented and committed (5721a86). The review of
PR #265 found no blocker and three things to fix, plus nits. This section is
the whole of the remaining work; it changes nothing above except where it
says so. No new flag. Do not touch `Sources/cumulus/AppTemplate/compose.yaml`,
`.env.example` or the AppTemplate README.

### What the review found

- **S1. A shared live index can still be lost.** Two declarations can
  conflict with one live index: one by name, one by keys. Replacements run
  in declaration order. When the by-name declaration comes first and
  succeeds, it takes the live index's name; when the other create is then
  refused, the put-back is refused on the name (code 86) and nothing covers
  the old keys. Repro (reviewer, 8.2.6): the model declares
  `[Index(\.b), Index(\.a, unique: true, sparse: true)]`, the live index is
  `b_1 { a: 1 }`, two documents share a value of `a`. The collection ends
  with `_id_` and `b_1 { b: 1 }` only.
- **S2. Two properties have no test.** `Execution.dropProofs()` never runs
  with a proof outstanding, and no test has two provable replacements on
  one collection, so "all proofs before any drop" is not told apart from
  "each proof just before its own drop".
- **S3. The doc says "nothing on that collection has been dropped"**, which
  is false under `--prune` or with a leftover proof: step 1 drops those
  before any proof is built.
- **Nits.** The 8.2.6 claim names servers that pin a floating tag; the
  sparse/text window and a killed run between drop and create are not
  described.

### The S1 fix, and why it closes the hole

**Rule.** In `IndexPlan.replacements`, a replacement whose declared name
equals its live index's name (a *by-name* replacement) is placed directly
after the last other replacement that shares that live index. Every other
replacement keeps its place. `drops` and `creates` keep declaration order,
so `--check` output does not change.

**Group size.** A live index `L` (name `N`, keys `K`) can be shared by at
most two replacements: one by-name (`M`, declared name `N`) and one by-keys
or text-to-text (`Q`). Declared names derive from keys, so two declarations
with keys `K` are one declaration; a collection has one text declaration.
When both exist, `M`'s keys differ from `K` (else `M` and `Q` would be the
same declaration). The rule is written for any group size anyway.

**Walk of the new order (`Q`, then `M`).** Proofs are built first, as now.

| Step that is refused | State at the refusal | Put-back of `L` |
| --- | --- | --- |
| A proof | Nothing conflicting dropped | Not needed. |
| `Q`'s create | `L` dropped; name `N` free (`M` not created); keys `K` free of any index with `L`'s signature (`Q` was refused; `Q`'s proof carries the partial filter; `M`'s proof has other keys) | Accepted. Probed with the repro: the listing after the put-back and the proof drop is identical to the one before. |
| `M`'s create (`Q` already created) | `L` dropped; name `N` free; keys `K` held by `Q` | Accepted beside `Q` when their `unique`/`sparse` differ (probed: `b_1 { a: 1 }` put back beside `a_1 { a: 1 } unique sparse`). Refused with 85 when they match, and then `Q` — the declared index over `K` that `--force` was asked to install — covers the keys. That is the existing `lost` case 4, which already has this order. |

So after the change, a `lost` line means one of two things, and the doc must
say so: the declared index over the same keys is already in place (the keys
are still covered), or a write between a sparse/text drop and its refused
create made the put-back fail too.

**What the rule does not fix** (unchanged, not in scope): a put-back refused
because a duplicate was written between the drop and the create of an
unprovable (sparse or text) replacement of a unique index. No ordering can
close that; the doc states it (nit 2).

**The reviewer's fourth nit needs no work.** With the new order the S1 shape
prints `dropped before it: <c>.b_1 (restored); created before it: nothing`.
The `dropped … b_1; created … b_1` reading can no longer come with a `lost`
line.

### Server facts for this amendment

Probed with `mongosh` in a throwaway `mongo:8` container, server 8.2.6, on
2026-12-08:

| Sequence | Result |
| --- | --- |
| S1 repro in the new order: proof `cumulus_prepare_b_1 { b: 1 }`, drop `b_1 { a: 1 }`, create `a_1 { a: 1 } unique sparse` over duplicate `a` | Create refused, 11000. Put-back of the raw `b_1` document beside the proof: accepted. After the proof drop, `getIndexes()` equals the listing before. |
| `a_1 { a: 1 } unique sparse` created, then raw `b_1 { a: 1 }` put back beside it | Accepted; both listed. |
| Live `a_1` unique sparse and `b_1` plain, documents with distinct `a` and one shared `b`: unique proof for `a_1`, then unique proof for `b_1` | First accepted, second refused 11000. After dropping the first proof the listing equals the one before. |
| Live `a_1 { x: 1 }` and `other { a: 1 }`: proof for `a_1 { a: 1 }`, drop `a_1`, create `a_1 { a: 1 }` | Proof accepted; create refused, 85 ("Index already exists with a different name: other"). Put-back accepted. The listing differs from the one before until the proof is dropped, then equals it. |

### Files to Touch (amendment)

- `Sources/CumulusData/IndexPlan.swift` — order `replacements` by the rule
  above in `diff`; extend the doc comment on `replacements` to state the
  order and the reason (#258 review, S1).
- `Sources/CumulusData/IndexPreparer.swift` — doc comments only: step 3 of
  the list on `prepare` says "in `IndexPlan.replacements` order (a
  declaration that takes the live index's name goes last, so a refused
  sibling can be put back under it)". `Execution.run` needs no code change:
  it already iterates `plan.replacements`.
- `Sources/CumulusData/DatabaseCommands.swift` — `forceHelp`: "stops before
  anything is dropped" becomes "stops before any conflicting index is
  dropped".
- `Sources/cumulus/Db.swift` — the same wording change in the second copy
  of the `--force` help.
- `docs/cli/db-prepare-output.md` — S3 wording, the order in step 3, the
  `lost` row, the version sentence, the window and killed-run sentences
  (details in step 4 below).
- `Tests/CumulusDataTests/IndexPlanTests.swift` — order cases for
  `replacements`.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` — three new
  real-Mongo cases and their three `@Model` fixtures.
- `docs/plans/issue-258.md` — this section (already written).

Not touched: `IndexReport.lines`, the stop line, `Execution.run`'s body,
`docs/issues/m2/README.md` (the #258 line is already ticked).

### Order of Operations (amendment)

1. **Confirm the S1 failure first.** Add integration case A (below) and run
   it against the current code: it must fail at the raw-listing comparison
   and show a `lost` line. A case that passes before the fix pins nothing.

2. **`IndexPlan.diff`: order `replacements`.** After `resolvable` is
   computed, build `replacements` from it: walk `resolvable` in order; hold
   back each replacement with `declared.name == live.name` and emit it
   directly after the last replacement with the same `live.name` (at its
   own place when no other shares that live index). Leave
   `plan.drops` and `plan.creates` as they are built today. Verify with
   `swift test --filter IndexPlanTests`, then case A passes.

3. **Help text.** Change the one phrase in both copies. Keep "Data-affecting",
   `cumulus_prepare_` and "--check cannot" (all pinned).

4. **`docs/cli/db-prepare-output.md`.**
   - Flags table, `--force` row: "stops before anything is dropped" →
     "stops before any conflicting index is dropped".
   - Step 2 of "How `--force` replaces an index": "nothing on that
     collection has been dropped" → "no conflicting index has been dropped
     (step 1's drops — `--prune`'s and leftover proofs — have already
     happened and are listed in the stop line)".
   - Step 3: replace "For each conflict in order" with the order: in
     declaration order, except that when two declarations share one live
     index, the one that takes the live index's name is created last, so
     that if the other is refused the dropped index can go back under its
     own name.
   - Step 4 and the `lost` row: say when `lost` can happen — (a) another
     declared index over the same keys was created earlier in the run, in
     which case the keys are still covered by it (the row's example,
     code 85); (b) a write between the drop and the refused create of a
     sparse or text index made the put-back fail as well, in which case
     nothing covers the keys. Keep "Recreate it by hand, or fix the data
     and rerun `--force`".
   - Sparse/text paragraph: add that a duplicate written between the drop
     and the create of a sparse or text replacement of a unique index makes
     both the create and the put-back fail, and that this is the realistic
     way to a `lost` line; run `--force` on such an index with writers
     stopped.
   - "A run killed midway" paragraph: add that a run killed, or a
     connection lost, between the drop and the create of a sparse or text
     replacement leaves neither index; the next plain `db prepare` creates
     the declared one if the data allows, and the old one must be recreated
     by hand otherwise. (A proved replacement killed at the same point
     still has its proof, which enforces a unique declaration.)
   - "at the limit the proof is refused and nothing is dropped" and the
     last paragraph's "nothing dropped": the same "no conflicting index"
     wording.
   - `error` row: "nothing on that collection had been dropped" → "no
     conflicting index had been dropped".
   - Version sentence: replace "the server the tests, the generated
     `compose.yaml` and CI use" with what is known — probed on 8.2.6, which
     is what the `mongo:8` image was on 2026-12-08; the generated
     `compose.yaml` and the CI workflows pin that floating tag, and the
     repo's own `docker-compose.yml` runs `mongodb-atlas-local:8.0`, which
     was not probed. Keep "and on no older server".

5. **Tests** B and C and the `IndexPlanTests` cases (below).

6. **Mutant check**, each run with
   `swift test --filter IndexIntegrationTests` against a live server, then
   reverted. State the three results in the PR body.
   - Empty the body of `dropProofs()`: cases A, B and C must fail.
   - Move each proof build into the replacement loop (just before that
     replacement's drop): case B must fail.
   - Remove the ordering from `diff`: case A and the new `IndexPlanTests`
     case must fail.

7. `swift format`, then `bin/check`. State the result, the server version
   and that the Mongo suites ran (not skipped) in the PR body. `Db.swift`
   changes help text only; `CUMULUS_GENERATOR_BUILD=1` is not required.

### Test Strategy (amendment)

Swift Testing, real MongoDB, no mocks. Each integration case has its own
`@Model` and collection, is its only writer, uses `withCollection`, and
compares `rawIndexes(of:on:)` before and after (the helpers are already in
the file).

**`IndexIntegrationTests`**

- **A. "a refused rebuild puts back a live index another declaration is
  named after"** (S1). `@Model("index_force_named_first")`, fields `a`,
  `b`, `indexes: [Index(\.b), Index(\.a, unique: true, sparse: true)]`.
  By hand: `b_1` with keys `{ a: 1 }`; two documents with the same `a`.
  `--force`:
  - exit 1;
  - `drop       index_force_named_first.b_1  { a: 1 }` is present;
  - the `error` line names `index_force_named_first.a_1` and holds `E11000`;
  - `restore    index_force_named_first.b_1  { a: 1 }` is present;
  - no line starts with `lost ` or `create `;
  - the stop line is exactly `stopped at the error; dropped before it:
    index_force_named_first.b_1 (restored); created before it: nothing`;
  - `restored 1 index` is present;
  - the raw listing equals the listing before (this also proves the proof
    for `b_1` was dropped).
- **B. "a refused proof stops before any of the collection's swaps"** (S2).
  `@Model("index_force_two")`, `indexes: [Index(\.a, unique: true),
  Index(\.b, unique: true)]`. By hand: `a_1 { a: 1 }` unique sparse and
  `b_1 { b: 1 }` plain; two documents with distinct `a` and the same `b`.
  `--force`: exit 1; the `error` line names `index_force_two.b_1` and holds
  `E11000` and `cumulus_prepare_b_1`; the stop line is `dropped before it:
  nothing; created before it: nothing`; no line starts with `drop ` or
  `create `; the raw listing equals the one before. A preparer that proved
  and swapped `a_1` before proving `b_1` fails the listing and the stop
  line; a no-op `dropProofs` leaves `cumulus_prepare_a_1` and fails the
  listing.
- **C. "a proof still standing when the run stops is dropped"** (S2).
  `@Model("index_force_blocked")`, fields `a`, `x`, `indexes:
  [Index(\.a)]`. By hand: `a_1` with keys `{ x: 1 }` and `other` with keys
  `{ a: 1 }`; one document. `--force`: exit 1; the `error` line names
  `index_force_blocked.a_1` and holds `code 85`; a `restore` line for
  `a_1  { x: 1 }`; an `undeclared` line for `other`; the stop line is
  `dropped before it: index_force_blocked.a_1 (restored); created before
  it: nothing`; the raw listing equals the one before. Here the proof
  passes and the create is refused, so the proof is live when the run
  stops.

**`IndexPlanTests`**, in "--force lists each resolvable conflict as a
replacement" or a new case beside it:

- Declared `[b (name b_1, keys b), a (name a_1, keys a)]` over live
  `b_1 { a: 1 }`: `replacements` is `[a, b]` against the shared live index
  (the by-name one last); `creates` is `[b, a]` and `drops` is `[shared]`.
- The same with an unrelated same-name conflict declared between them
  (`c_1` unique over live `c_1` plain): `replacements` is `[c, a, b]` — the
  by-name replacement moves to directly after its sibling and nothing else
  moves.
- The existing `[a, b]` pin stays as it is: that order already has the
  by-name replacement last.

**Existing tests.** None changes. Integration case 4 ("… reported as lost")
declares the by-keys index first, so its order and output are the same
before and after; it stays the pin for the `lost` branch. Help pins match on
substrings the wording change keeps.

**Not pinned, said in the doc as understood:** the sparse/text window and a
kill between drop and create. A test cannot write, or kill the process,
between two steps of one `prepare` call.

### Non-Goals (amendment)

- No change to `IndexReport.lines`, the stop line or the `lost`/`restore`
  wording.
- No change to `Execution.run`'s control flow, and no attempt to skip the
  put-back when the keys are already covered.
- No proof for sparse or text declarations, and no locking or retry to
  close the drop-to-create window.
- No rewording of the plan sections above; the claim in "Server facts this
  plan rests on" that 8.2.6 is "the image the test server, the generated
  `compose.yaml` and the CI workflow all use" is corrected by step 4's
  version sentence and stands corrected here: those pin the floating
  `mongo:8` tag.
- No fix for the swapped-names case below.

### Found while planning, outside the review

Two live indexes that hold each other's names — live `a_1 { b: 1 }` and
`b_1 { a: 1 }`, declared `Index(\.a)` and `Index(\.b)` — were resolved by
`--force` before this PR (all drops, then all creates). With the proved
swap, the first create meets the other live index, which still holds its
keys. Server level, probed on 8.2.6: both proofs are accepted, the create of
`a_1 { a: 1 }` is refused with 85 ("Index already exists with a different
name: b_1"), and the put-back of `a_1 { b: 1 }` is accepted. Preparer level,
read and not run: the run stops with an `error` and a `restore` line and
nothing is lost, on every rerun. It is safe, it needs two hand-named
indexes, and fixing it means ordering replacements by dependency and
breaking a cycle. It is not planned here. The coordinator should decide
whether to file it as a follow-up gap against M2; if it is filed, add its
box to `docs/issues/m2/README.md` in this PR.

### Risks (amendment)

- **Line order.** A real run prints `create` lines in execution order and
  `--check` prints `would create` lines in declaration order. In the
  two-declarations-one-live-index shape they can now differ. Nothing pins
  the two against each other; case 4 and the `IndexPlanTests` `--check`
  cases are unaffected.
- **Case C depends on code 85 for an identical index under another name**,
  probed on 8.2.6 only. If another server version words it differently the
  code still holds; pin the code, not the message.

### Complexity (amendment)

low — one ordering rule in a pure function, wording changes, and three
integration cases whose server behaviour is already probed.
