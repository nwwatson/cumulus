# Issue #269: Gap: db prepare --force cannot resolve two live indexes whose names are swapped

## Understanding

`db prepare --force` replaces each conflicting live index one at a time
(#258, PR #265): prove the declared index, drop the live one, create the
declared one, drop the proof. When two live indexes are each named after the
other's key — live `a_1 { b: 1 }` and `b_1 { a: 1 }`, declared `Index(\.a)`
and `Index(\.b)` — the first create (`a_1 { a: 1 }`) is refused with code 85
by the *other* live index, `b_1 { a: 1 }`, which still holds the declared
keys. The dropped index is put back, the run exits 1, and every rerun does
the same. The conflict summary tells the operator to rerun with `--force`,
which cannot help.

The issue names no Prose file. It is a `kind:gap` found by a server probe
while amending the #258 plan, not by the port, so there is no Rails
behaviour to plan against; the probe below is the source of truth. That is
flagged here and the plan proceeds, as #258's did.

### Why it fails, in the code

`IndexPlan.diff` records one live index per conflicting declaration: the
live index of the declared **name** if there is one, otherwise the first
live index holding the declared **keys**. In the swapped case both
declarations conflict by name, so `b_1 { a: 1 }` is never recorded as
standing in the way of `a_1 { a: 1 }`. `IndexPreparer.Execution.run` drops
only `replacement.live` before each create.

The same blind spot has two more shapes, both probed, both failing on
`master` today:

- **A cycle of three** (or more): live `a_1 { b: 1 }`, `b_1 { c: 1 }`,
  `c_1 { a: 1 }`; declared `a_1`, `b_1`, `c_1`. The first create is refused
  85 by `c_1`.
- **An open chain declared blocked-first**: live `a_1 { b: 1 }`,
  `b_1 { c: 1 }`; declared `Index(\.b)`, then `Index(\.a)`. `b_1 { b: 1 }`
  is refused 85 by live `a_1 { b: 1 }`. (Declared in the other order it
  resolves today, by luck of declaration order.)

### Direction chosen: resolve it, by dropping the blockers of each create

The issue offers two directions: resolve (order by dependency, break the
cycle) or document the manual drop. This plan resolves, with a rule smaller
than the one the issue sketches:

> Before creating a replacement's declared index, drop its own live index
> **and every other replacement's live index that holds the declared keys**
> (a *blocker*). If anything in the replacement loop is then refused, put
> back **every** dropped index whose replacement is not finished.

No dependency ordering and no cycle detection: the rule is local to one
replacement, and a swap, a three-cycle, any longer cycle and any chain in
any declaration order all fall out of it (walked below). Every blocker is an
index this same `--force` run was going to drop anyway; it is dropped a few
commands earlier.

Why not the alternatives:

- **Document only.** Does not meet the first criterion as written: it asks
  for "a line telling the operator what to drop by hand", and printing that
  line needs the same detection (which replacement is blocked by which other
  live index) that the fix needs. Once the blocker is known, dropping it is
  three lines; reporting it instead needs a new line kind, a new summary
  (today's "rerun with --force" would be false), a `--check --force`
  rendering and an exit-status rule. Reporting is more code and leaves the
  operator with manual work.
- **Dependency ordering plus cycle breaking** (the issue's first sketch). A
  topological sort handles chains but not cycles; cycles still need "drop
  one side first", which is the blocker rule. So ordering is extra code on
  top of the rule, for a slightly shorter unindexed window in a case that
  needs hand-named indexes. More magic than it's worth; in Non-Goals.

What the chosen rule costs: `IndexReport` carries one restore today ("at
most one per run"); with blockers, two or more indexes can be down when a
create is refused, so it becomes a list. That is the bulk of the diff. The
estimate is about 15 lines in `IndexPlan`, about 30 changed in
`IndexPreparer`, plus tests and docs.

### What "never loses an index" means here

A dropped live index is **settled** when every replacement that names it as
its `live` has had its declared index created. The rule guarantees: after a
refusal, every dropped index that is not settled is put back or, if the
server refuses the put-back, named on a `lost` line. A settled index is not
put back — it was replaced, which is what `--force` is for (today's single
by-name replacement of `a_1 { b: 1 }` by `a_1 { a: 1 }` ends `{ b: 1 }`
coverage in the same way).

A `lost` line stays reachable in one shape, the one #258 already documents
as case (a): an earlier create in the run now holds the dropped index's
keys. In the swap that needs the second declared index to be refused after
the first was created, which a proved declaration cannot be by the data
(both proofs pass before any drop); it needs a sparse or text second
declaration refused by the data, or a kept undeclared index holding its
keys. The lost index's keys are then covered by the declared index just
created. Probed (P4 below).

### Server facts this plan rests on

Probed 2026-12-08 with `mongosh` in a throwaway `mongo:8` container, which
reported **8.3.17** (the local `cumulus-test-mongo` container reports 8.3.17
too; #258's probes were recorded as 8.2.6). Collections held one or two
documents.

| # | Sequence | Result |
| --- | --- | --- |
| P2 | swap; both proofs built; drop `a_1`; create `a_1 { a: 1 }` | refused 85 `IndexOptionsConflict`, "Index already exists with a different name: b_1"; put-back of `a_1 { b: 1 }` accepted |
| P1 | swap; proofs; drop `a_1`; drop `b_1`; create `a_1 { a: 1 }`; drop its proof; create `b_1 { b: 1 }`; drop its proof | all accepted; listing `_id_`, `a_1 {a}`, `b_1 {b}` |
| P3 | swap; duplicate `a` values; drop both; create `a_1 { a: 1 } unique sparse` | refused 11000; put-back of `a_1 { b: 1 }` and of `b_1 { a: 1 }` both accepted, with the proof of `b_1` still standing; listing equals the one before |
| P4 | swap; duplicate `b` values; drop both; create `a_1 { a: 1 }` (accepted); create `b_1 { b: 1 } unique sparse` | refused 11000; put-back of `b_1 { a: 1 }` refused 85 ("different name: a_1"); a put-back of `a_1 { b: 1 }` would be refused 86 (name taken) — the plan never attempts it |
| P4b | as P4, live `b_1 { a: 1 }` unique | put-back of `b_1 { a: 1 } unique` accepted beside `a_1 { a: 1 }` |
| P5 | three-cycle; proofs; drop `a_1`; create `a_1 { a: 1 }` | refused 85 ("different name: c_1"); after also dropping `c_1` accepted; then drop `b_1`, create `b_1 { b: 1 }`, create `c_1 { c: 1 }` accepted |
| P6 | chain; drop `b_1 { c: 1 }`; create `b_1 { b: 1 }` | refused 85 ("different name: a_1"); after dropping `a_1 { b: 1 }` accepted; create `a_1 { a: 1 }` accepted |
| P7 | live `b_1 { a: 1 } unique`; create `a_1 { a: 1 }` | accepted (different signature) |
| P8 | live `b_1 { a: 1 }` with `expireAfterSeconds`; create `a_1 { a: 1 }` | refused 85 ("An equivalent index already exists with a different name and options") |

P7 and P8 decide the blocker predicate. The server refuses a create beside
a same-keys index when the signature is identical or differs only in a
non-signature option, and accepts it otherwise. The planner knows option
*names*, not values, so it cannot tell these apart in general. The rule
therefore treats every other replacement's live index with the declared
keys as a blocker, whether or not the server would have refused. Dropping a
P7-shaped index early is harmless: this run drops it regardless.

The preparer-level outcomes below are **read from the code, not run**; the
integration tests in Test Strategy are what runs them.

### The new order, walked at every refusal point

Swap: R1 = (declared `a_1 {a}`, live L1 = `a_1 {b}`), R2 = (declared
`b_1 {b}`, live L2 = `b_1 {a}`). L2 is R1's blocker, L1 is R2's.

| Refusal at | Dropped so far | Created so far | Unsettled, put back | Outcome |
| --- | --- | --- | --- | --- |
| a proof | nothing | nothing | none | unchanged from #258 |
| R1 drop of L1 | nothing | nothing | none | error, nothing changed |
| R1 drop of L2 (blocker) | L1 | nothing | L1 | L1 restored (name and keys free) |
| R1 create | L1, L2 | nothing | L1, L2 | both restored (P3) |
| R1 proof drop | L1, L2 | `a_1` | L2 | restored if its signature differs from `a_1`'s (P4b), else `lost` 85 with the keys covered by `a_1` (P4) |
| R2 create | L1, L2 | `a_1` | L2 | as the row above |
| none | L1, L2 | `a_1`, `b_1` | — | exit 0 (P1) |

Three-cycle: R1 = (`a_1 {a}`, L1 `a_1 {b}`), R2 = (`b_1 {b}`, L2
`b_1 {c}`), R3 = (`c_1 {c}`, L3 `c_1 {a}`). Blockers: R1 ← L3, R2 ← L1,
R3 ← L2.

| Refusal at | Dropped | Created | Unsettled, put back | Outcome |
| --- | --- | --- | --- | --- |
| R1 create | L1, L3 | nothing | L1, L3 | both restored |
| R2 create | L1, L3, L2 | `a_1` | L2, L3 | L2 restored; L3 restored or `lost` 85 (keys covered by `a_1`) |
| R3 create | L1, L3, L2 | `a_1`, `b_1` | L3 | restored or `lost` 85 (keys covered by `a_1`) |
| none | all three | all three | — | exit 0 (P5) |

Why a put-back's name is always free: an unsettled blocker Lj is the
by-name live index of a replacement Rj that has not been created (were Rj
created, Lj would be settled). Why its keys are free unless covered: Lj's
keys are the refused or pending declaration's keys, and names derive from
keys, so the only declared index that can hold them is that one.

The existing shapes are unchanged. With one live index shared by two
declarations (#258 review, S1) there is no blocker — the shared index is
each replacement's own `live` — and "unsettled" selects exactly the index
today's code puts back: after the by-keys sibling is refused, the shared
index (restored); after the by-name one is refused, the shared index again
(`lost` 85, case (a)). `IndexPlan.replacementOrder` stays as it is.

## Milestone

M2 (Admin CRUD). PRD §5 lists "index migrations" in M2; epic #19's item
"Index migrations exercised in anger" is the pull, through #214 (the risk
probe) and #258 (the proved swap), whose review found this. The Prose need
is #258's: the M2 port changes `identities.handle_1` against the deployed M1
database and the operator's documented way out is `--force`. This issue
keeps that flag's summary line ("rerun with --force") true for a shape
#265's run order stopped resolving. It is listed under #214 in
`docs/issues/m2/README.md`.

## ADR Coverage

No new API surface. `IndexPlan`, `IndexPreparer` and `IndexReport` are
`package` types; app developers see only `db prepare`'s output, which ADR
0013 §8 leaves to `docs/cli/db-prepare-output.md`. No flag, no dependency,
no new line kind. If the implementer finds a flag or a new public type is
needed after all, stop and run `/design-api`.

## Files to Touch

- `Sources/CumulusData/IndexPlan.swift` — extract the "holds the declared
  keys" predicate `diff` already uses (same keys, or both text; never a
  proof-named index) into one private helper, and add a pure
  `blockers(of:)` on `IndexPlan` that returns the other replacements' live
  indexes holding a replacement's declared keys. Update the `replacements`
  doc comment.
- `Sources/CumulusData/IndexPreparer.swift` — `Execution.run` drops the
  blockers before each create and, on any refusal inside the replacement
  loop, puts back every unsettled dropped index; `Execution.restore` and
  `IndexReport.restore` become lists (`restores`); `IndexReport.lines`
  prints one `restore`/`lost` line per entry, marks each restored drop in
  the stop line, and counts `restored N index(es)`. Update the `prepare`
  doc comment (steps 3 and 4) and the "at most one per run" comment.
- `Tests/CumulusDataTests/IndexPlanTests.swift` — a `blockers(of:)` test;
  the two report cases that pass `restore:` move to `restores:`; one new
  report case with two restores.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` — five new models
  and cases (swap resolved, three-cycle resolved, chain resolved, swap with
  a refused first create restoring both, swap with a refused second create).
- `docs/cli/db-prepare-output.md` — steps 3 and 4 of "How `--force`
  replaces an index", a short "Indexes named after each other's keys"
  paragraph, the `restore` and `lost` rows, the `restored N index(es)`
  summary row, the stop-line row, and the server-version sentence.
- `docs/issues/m2/README.md` — tick `#269` (line 137, under #214).
- `.claude/agent-memory/issue-planner/project_index_deploy_facts.md` —
  already updated by the planner with this issue's probe facts; the
  implementer stages it with the PR (agent memory is versioned on purpose).

Not touched: `Sources/CumulusData/DatabaseCommands.swift` (the `--force`
help stays true: "put back if the rebuild is refused"), `Sources/cumulus`
(the CLI forwards flags), the generated-app templates and README.

## Order of Operations

0. Branch from an up-to-date `origin/master` (`git fetch`, then
   `git switch -c issue-269-force-swapped-names origin/master`). Confirm
   Mongo is reachable at `CUMULUS_TEST_MONGO_URL`; without it the
   integration suite skips and proves nothing.

1. **Pins first (unit).** In `IndexPlanTests`, add the `blockers(of:)` test
   and the two-restore report case from Test Strategy, and change the two
   existing `restore:` arguments to `restores: [...]`. They do not compile
   yet; that is the expected failing state.

2. **`IndexPlan.swift`.**
   - Add `private static func holdsKeys(_ live: LiveIndex, of index:
     IndexSpecification) -> Bool`: not `isProofName(live.name)`, and
     `live.keys == index.keys` or both sides have `text`. Make `diff`'s
     second branch call it. This is a pure extraction; every existing
     `IndexPlanTests` case must pass unchanged.
   - Add `package func blockers(of replacement: Conflict) -> [LiveIndex]`:
     the distinct `live` indexes of `replacements`, in `replacements`
     order, whose name is not `replacement.live.name` and which
     `holdsKeys(of: replacement.declared)`. Document it with the swap as
     the example and P7/P8 as the reason it does not look at `unique`,
     `sparse` or options.
   - Do not change `replacementOrder`, `drops`, `creates` or `Conflict`.
   Verify: `swift test --filter "Index plan"` — everything but the report
   cases compiles and passes once step 3 lands; run it after step 3.

3. **`IndexPreparer.swift`, the report.**
   - `IndexReport.restore: Restore?` becomes `restores: [Restore]`
     (initialiser parameter `restores: [Restore] = []`). Rewrite its
     comment: one entry per dropped index a put-back was attempted for,
     in drop order.
   - `lines(check:)`: loop over `restores`, printing each entry's
     `restore` or `lost` line with today's wording, in order, after the
     `error` line. The stop line appends ` (restored)` to every dropped
     index that has a `.restored` entry. The summary prints
     `restored \(count)` through the existing `count(_:_:plural:)` helper
     when at least one entry is `.restored` — `restored 1 index` keeps its
     exact spelling; two give `restored 2 indexes`.
   Verify: `swift test --filter "Index plan"` passes, including the new
   report case.

4. **`IndexPreparer.swift`, the execution.**
   - `Execution.restore` becomes `restores: [IndexReport.Restore]`;
     `prepare` copies it into the report.
   - In the replacement loop of `run`, for each replacement: drop
     `replacement.live` and then each of `plan.blockers(of: replacement)`,
     skipping any already in `entry.dropped`; create the declared index;
     drop its proof. Wrap that whole loop body in one `do`/`catch let
     error as IndexPrepareError`: the catch puts back every unsettled
     index and rethrows `error`.
   - Unsettled: the entries of `entry.dropped`, in order, that are some
     replacement's `live` (by name) and for which at least one replacement
     with that `live` has a `declared` whose name is not in
     `entry.created`. Each is put back with the existing `putBack(_:from:)`
     from its `listed` document; a refused put-back is recorded as `.lost`
     and the loop continues with the next index.
   - Step-1 drops (`--prune`'s, leftover proofs) are never some
     replacement's `live`, so they are never put back — as today.
   - Update the `prepare` doc comment: step 3 gains the blockers, step 4
     says "every dropped index whose replacement is unfinished".
   The catch now also covers a refused drop and a refused proof drop,
   which today rethrow without a put-back. With no blockers nothing is
   unsettled at those points except a shared live index after its first
   sibling's create; that index is now put back when the sibling's proof
   drop is refused. This is a deliberate, safer change in a path no test
   reaches (the server does not refuse to drop an index it lists).

5. **Integration cases.** Add the five models and cases from Test
   Strategy. Run `swift test --filter "Index integration"` and then the
   suite ten times in a loop (the cases own their collections; the loop
   guards against cross-case leakage). Then run the mutant list in Test
   Strategy by hand and confirm each named case goes red; restore the code.

6. **`docs/cli/db-prepare-output.md`.**
   - Step 3: after "drops the live index (once, when two declarations
     share it)", add that it also drops any other conflicting live index
     that holds the declared keys under another name, before the create.
   - Step 4: "the dropped index is recreated" becomes every dropped index
     whose replacement is not finished, one `restore` or `lost` line each.
     Keep cases (a) and (b); add to (a) that after a swap the covering
     index is the declared one just created.
   - New paragraph after the numbered list, "Indexes named after each
     other's keys": the swap example, the three-index cycle, one sentence
     that the blockers are dropped together before the first create so
     more than one index can be down at a refusal, and that a `--force`
     run before this change stopped with code 85 and a `restore` line.
   - Per-index table: the `restore` and `lost` rows say "each" where they
     say "the dropped index". Summary table: `restored 1 index` becomes
     `restored N index(es)`; the stop-line row shows two `(restored)`
     entries as a possibility.
   - Version sentence: append that the sequences for indexes named after
     each other's keys were probed against MongoDB 8.3.17, which is what
     `mongo:8` resolved to locally on 2026-12-08. Do not rewrite the 8.2.6
     sentence.
   - Grep the document for "the dropped index" and "at most one" and make
     each remaining use true for the plural case.

7. **Ledger.** Tick `#269` in `docs/issues/m2/README.md`.

8. **Gate.** `bin/check` with Mongo up; state the result in the PR body.
   The CLI generator is not changed, so the generator build is not needed.
   No Linux-only fault is plausible here (no paths, no Glibc, no file
   modes), so no container run is required; say so in the PR body.

9. **Commit** with an imperative subject and a body naming M2, staging
   explicit paths including the agent-memory file.

## Test Strategy

Swift Testing throughout; the integration cases run against the real
MongoDB at `CUMULUS_TEST_MONGO_URL` inside the existing suite, which skips
cleanly when Mongo is unreachable. No mocked driver. No golden files are
involved (no template-compiler behaviour) and no generator changes.

### `IndexPlanTests` (suite "Index plan")

- New `@Test("a replacement's blockers are the other replaced indexes
  holding its keys")`:
  - swap (`declared [a_1 {a}, b_1 {b}]`, live `a_1 {b}`, `b_1 {a}`,
    `force: true`): `replacements` is the two by-name conflicts in
    declaration order; the blockers of each are `[the other's live]`;
    `drops` and `creates` are unchanged from today (`--check` output does
    not move).
  - three-cycle: each replacement has exactly one blocker (R1 ← `c_1 {a}`,
    R2 ← `a_1 {b}`, R3 ← `b_1 {c}`).
  - shared live index (`b_1 {a}`, declared `a_1`, `b_1`): no blockers for
    either replacement.
  - a kept undeclared index holding the keys (`other {a}`, the
    `ForceBlocked` shape): not a blocker — it is not being replaced.
  - a blocker with another signature (`b_1 {a} unique`) is still a
    blocker.
  - text: declared text index whose name is taken by a live non-text
    index, with the live text index under a declared ascending index's
    name: the text index is the blocker. Unit level only; this shape gets
    no integration case.
- Report cases (`reportCases`): the existing "the dropped index restored"
  and "the dropped index lost" cases pass `restores: [...]` and keep every
  expected line, including `restored 1 index`. This is a call-site change
  for a renamed property, not a behaviour change. One new case, "server
  error, two dropped indexes restored": two `restore` lines in drop order,
  `dropped before it: posts.a_1 (restored), posts.b_1 (restored)`,
  `dropped 2 indexes`, `restored 2 indexes`, exit 1. One more with a
  `.restored` and a `.lost` entry: one of each line, only the restored one
  marked, `restored 1 index`.

### `IndexIntegrationTests` (suite "Index integration")

Each case owns a new `@Model` and collection (`index_force_swap*`), uses
`withCollection`, hand-creates the live indexes with
`createIndex(named:keys:)`, inserts at least one document, and asserts
through `listed`/`rawIndexes`, as the existing `--force` cases do.

1. `@Test("--force resolves two live indexes named after each other's
   keys")` — model `[Index(\.a), Index(\.b)]`; live `a_1 {b}`, `b_1 {a}`.
   Plain prepare: exit 1, two `conflict` lines, the 2-conflict summary,
   raw listing unchanged. `--force`: exit 0; `drop` lines for both live
   indexes and `create` lines for both declared; no `error`, `restore` or
   `lost` line; listing is `_id_`, `a_1` over `[a]`, `b_1` over `[b]`; no
   proof index. A following plain prepare prints `nothing to do`. This is
   the acceptance criterion's pin.
2. `@Test("--force resolves three live indexes named in a cycle")` — model
   `[Index(\.a), Index(\.b), Index(\.c)]`; live `a_1 {b}`, `b_1 {c}`,
   `c_1 {a}`. `--force`: exit 0, listing is the three declared indexes, no
   proof index.
3. `@Test("--force resolves a chain whose blocked index is declared
   first")` — model `[Index(\.b), Index(\.a)]` with a `c` property; live
   `a_1 {b}`, `b_1 {c}`. `--force`: exit 0, listing `a_1` over `[a]`,
   `b_1` over `[b]`.
4. `@Test("a refused create puts back every index dropped for it")` —
   model `[Index(\.a, unique: true, sparse: true), Index(\.b)]`; live
   `a_1 {b}`, `b_1 {a}`; two documents with the same `a`. `--force`: exit
   1; the `error` line names `<collection>.a_1` and contains `E11000`;
   `restore` lines for `a_1  { b: 1 }` and `b_1  { a: 1 }`; no `lost` or
   `create` line; stop line `dropped before it: <c>.a_1 (restored),
   <c>.b_1 (restored); created before it: nothing`; `restored 2 indexes`;
   `rawIndexes` equals the listing taken before the run (which also proves
   the proof of `b_1` was dropped).
5. `@Test("a replaced index is not put back when a later create is
   refused")` — model `[Index(\.a), Index(\.b, unique: true, sparse:
   true)]`; live `a_1 {b}`, `b_1 {a}`; two documents with the same `b`.
   `--force`: exit 1; `create` line for `a_1  { a: 1 }`; `error` names
   `b_1` with `E11000`; exactly one `lost` line, for `b_1  { a: 1 }`, with
   `code 85`; no `restore` line and no line mentioning `code 86`; stop
   line `dropped before it: <c>.a_1, <c>.b_1; created before it: <c>.a_1`;
   listing names are `["_id_", "a_1"]` with `a_1` over `[a]`.

Pin codes (`code 85`, `E11000`), never the rest of the server's message.

### Mutants to run by hand (step 5), one at a time

| Mutant | Must turn red |
| --- | --- |
| `blockers(of:)` returns `[]` | cases 1, 2, 3 (error 85, exit 1), 4 (one restore, not two) and the unit blockers test |
| blockers dropped but only `replacement.live` put back (today's catch) | case 4 (`b_1` missing from the listing, one `restore` line) |
| every dropped index put back, settled or not | case 5 (a second `lost` line with `code 86`) |
| `blockers(of:)` includes kept undeclared indexes | the unit blockers test; and `aProofStillStandingWhenTheRunStopsIsDropped` (existing) must stay green without the mutant — it pins that `other` is kept |
| summary still prints the literal `restored 1 index` | case 4 and the two-restore report case |
| stop line marks only the first restored index | case 4 and the two-restore report case |

### Existing tests

Every existing case in both suites must pass with no expectation changed,
apart from the two `restore:` → `restores:` call sites. In particular the
#258 cases `aDroppedIndexTheServerWillNotTakeBackIsLost`,
`aRefusedRebuildPutsBackALiveIndexAnotherDeclarationIsNamedAfter`,
`aRefusedProofStopsBeforeAnyOfTheCollectionsSwaps` and
`aProofStillStandingWhenTheRunStopsIsDropped` pin that the shared-index
order, the proof-first stop and the kept-undeclared-index behaviour do not
move. If one of them needs a changed expectation, the implementation has
drifted from this plan: stop and re-read "The new order, walked".

## Non-Goals

- **No dependency ordering of replacements and no cycle detection.** The
  blocker rule resolves chains and cycles without them. `replacementOrder`
  is not touched.
- **No new line kind, summary wording, flag or exit status.** Only the
  count in `restored N index(es)` and the number of `restore`/`lost` lines
  can differ from today.
- **No fix for a kept undeclared index that holds the declared keys**
  (live `a_1 { x: 1 }` and `other { a: 1 }`, declared `Index(\.a)`):
  `--force` alone stops with code 85 on every run and `--force --prune`
  resolves it. `aProofStillStandingWhenTheRunStopsIsDropped` pins today's
  behaviour and relies on it. `--force` must not start dropping indexes no
  declaration conflicts with. If the coordinator wants the conflict line
  to say `--prune` is needed, that is a separate gap issue; do not file or
  fix it in this PR without being asked.
- **No skipping of a put-back whose keys are already covered**, and no
  rewording of the `lost` line for that case (#258's amendment declined
  the same).
- **No reordering to create unproved (sparse, text) declarations first**
  so their refusals come before any proved create.
- **No signature modelling** (comparing `unique`/`sparse`/option values to
  predict whether the server would refuse). P7/P8 show why the planner
  cannot decide it from option names.
- **No proof for sparse or text declarations, no locking, no retry.**
- **No change to `--check --force` output**, to `DatabaseCommands.swift`,
  to the CLI, or to generated-app files.
- **No edit to ADR 0013** or any accepted ADR, and no rewrite of the
  `docs/plans/issue-258.md` text that describes this case as unplanned.

## Risks

- **Two or more indexes are down at once** between the blocker drops and
  the first create, where #265's order had one. For proved declarations
  the proofs enforce declared uniqueness throughout; the old indexes'
  own constraints (a unique live index being replaced by a non-unique
  declaration) lapse a few commands earlier than they would have. They
  lapse in this run regardless.
- **A killed run** between the blocker drops and the creates leaves both
  old indexes gone and neither declared one built (proofs still stand).
  The next plain `db prepare` creates the declared indexes — the same
  recovery the doc already describes for a killed sparse or text
  replacement. The doc paragraph in step 6 must say more than one index
  can be down.
- **`restore` → `restores` touches a `package` type** read by
  `IndexPlanTests`; `grep` showed no other reader (`DatabaseCommands`
  only calls `lines` and `exitStatus`). Re-grep before renaming.
- **Server version drift.** #258's facts were recorded on 8.2.6; this
  plan's on 8.3.17, the version the local test server runs. The swap
  depends on code 85 for an identical index under another name, which
  both versions gave. Tests pin the code, not the wording (P8's wording
  already differs from P2's).
- **Preparer-level outcomes are read, not run.** The walk tables are
  derived from the code and the server probes. The five integration cases
  are the first real run; if case 4 or 5 disagrees with its table row,
  trust the run, find the wrong row, and say so in the PR body.
- **Parallel cases.** The new cases must each use a collection name no
  other case uses; a shared name would make the "listing equals before"
  assertions flaky.

## Complexity Assessment

medium — one small pure function and a local change to the replacement
loop, but the single restore becomes a list across the executor, the
report lines and the doc, and five real-Mongo cases plus a hand-run mutant
table are needed to show the put-back set is exactly the unsettled
indexes.
