# Issue #187: Chore: qualify the remaining "traps naming the model" doc comments as debug-only (follow-up from #180)

## Understanding

PR #185 (issue #180) reworded the `///` on the path-resolving helper so it
no longer promises a message in every build. Five other doc comments in
`Sources/CumulusData` still describe a programmer-error trap without
saying that the message prints in debug builds only. This issue rewords
those five. It is a documentation change: no behaviour, no test, no ADR
edit.

**The model wording**, verbatim from master
(`Sources/CumulusData/Condition.swift:33-35`, on `Condition.path(_:)`):

```swift
    /// The dotted BSON path of `keyPath`, or a trap. A debug build prints a
    /// message naming the model first; a release build stops without one
    /// (ADR 0021).
```

**What ADR 0021 says**
(`docs/adr/0021-optional-embedded-is-enforced-at-runtime.md`, third
bullet): the unresolvable-KeyPath `preconditionFailure` prints its message
as a `Fatal error:` line in a debug build (`swift build`, `swift test`); a
release build (`swift build -c release`, which the generated app's
Dockerfile uses) stops at the same point without printing it, "so in
production the failure names neither the model nor the path". ADR 0021
describes that one trap. It does not mention `Index`'s declaration traps,
`Query.text` or `req.db`.

**Things the issue body gets wrong or leaves open** (all checked against
master at `729ce1b`):

1. **`Predicate` is now `Condition`.** `Sources/CumulusData/Predicate.swift`
   does not exist; commit `9303dcb` renamed the type and the file (ADR
   0023). The issue's first site is the type-level doc on `Condition`, at
   `Sources/CumulusData/Condition.swift:18-21`, and the model is
   `Condition.path(_:)`. The other four paths and line numbers in the issue
   are still exact (`Index.swift:44`, `Index.swift:91`, `Query.swift:88`,
   `Request+Database.swift:11`).
2. **`Request.db` names no model.** Its trap is
   `preconditionFailure("req.db used before app.cumulus.database.connect() — call it in configure(_:)")`
   (`Request+Database.swift:15-16`), and its doc comment today says only
   "is a programmer error and traps" with no "naming the model" claim. The
   acceptance criterion's "message naming the model" cannot be written
   truthfully there. This plan says "a message naming the missing
   `connect()` call" instead.
3. **`Query.text` uses `precondition(_:_:)`, not `preconditionFailure`**
   (`Query.swift:93`). Probed for this plan with a three-line scratch file
   on Swift 6.4.2 (macOS) and 6.2.4 (`swift:6.2-noble`): a debug build
   prints `Precondition failed: Post declares no text index`; an `-O`
   build prints no message and exits with the same trap on both. So the
   debug-only statement is true for this site as well.
4. **The ADR 0021 citation at the two sites it does not cover.** The
   issue asks every site to cite ADR 0021. For `Condition` and the two
   `Index` comments the bare `(ADR 0021)` is accurate: those comments
   cover the unresolvable-KeyPath trap ADR 0021 describes, and their other
   declaration traps are the same `preconditionFailure` call. For
   `Query.text` and `Request.db` a bare `(ADR 0021)` would tell a reader
   the ADR discusses those traps, which it does not, so this plan writes
   "as ADR 0021 records for the KeyPath trap" there. This is the planner's
   interpretation of "citing ADR 0021"; a reviewer who prefers the bare
   form everywhere can swap it without any other change.
5. **The issue is on the M1 ledger.** `docs/issues/m1/README.md:143`
   carries an unticked `- [ ] #187` box (the GitHub issue itself has no
   milestone set). CLAUDE.md requires ticking it in the PR that completes
   the issue. That is one non-`///` line, which the acceptance criterion
   "the diff touches `///` lines only" read literally forbids. This plan
   reads the criterion as "the Swift diff is `///`-only" and ticks the
   box; the PR body should say so.

**Other sites making the claim.** `grep -rn '///.*trap' Sources/CumulusData`
on master returns eight lines:

| line | verdict |
|---|---|
| `Condition.swift:21` | site 1, unqualified "traps naming the model" |
| `Condition.swift:33` | the model, already qualified |
| `Index.swift:44` | site 2, unqualified |
| `Index.swift:91` | site 3, unqualified |
| `Request+Database.swift:11` | site 5, "traps" with no build qualifier |
| `ValidationErrors.swift:31` | "traps, as in every path-taking API (ADR 0013 §2)": no message claim |
| `ValidationErrors.swift:51` | same sentence, no message claim |
| `ValidationRule.swift:24` | "traps when the rule is built": no message claim |

`Query.swift:88` (site 4, "Traps naming the model") is missed by that grep
only because of the capital T. A wider search of all of `Sources/` for
"naming the", "names the model" and "name the model" finds no sixth site.
`Sources/CumulusCore/Routing/RequestLocal.swift:21` says "traps with a
message naming the declaration", which is true in every build because it
uses `fatalError` on purpose (its own comment says so). So the five sites
in the issue are the complete list, and the three `Validation*` lines stay
as they are.

## Milestone

M1 (ODM). The box is at `docs/issues/m1/README.md:143`; the issue is a
follow-up from #180, which followed #134. The Prose need is the one ADR
0021 names: the port ships as a release build from the generated
Dockerfile, where these traps print nothing, so a doc comment promising a
message naming the model misleads whoever reads a production crash.

## ADR Coverage

No new API surface. The wording follows ADR 0021 (accepted), which is
cited and not amended. ADR 0013 §2 and ADR 0016 §3 also say "traps naming
the model"; accepted ADRs are not edited (docs/adr/README.md).

## Files to Touch

- `Sources/CumulusData/Condition.swift` — type-level `///` on `Condition`, lines 20-21: move the message claim into a debug-only sentence.
- `Sources/CumulusData/Index.swift` — `///` on `Index.init` (lines 44-46) and on `Index.text` (lines 89-94): same qualification, paragraph rewrapped.
- `Sources/CumulusData/Query.swift` — `///` on `Query.text(_:)`, lines 88-91: same qualification.
- `Sources/CumulusData/Request+Database.swift` — `///` on `Request.db`, lines 10-12: add the debug-only sentence, naming the `connect()` call and no model.
- `docs/issues/m1/README.md` — tick the `#187` box on line 143 (CLAUDE.md progress-tracking rule).

## Order of Operations

0. Branch from current `master`. Re-run
   `grep -rn '///.*trap' Sources/CumulusData` and
   `grep -n 'Traps naming' Sources/CumulusData/Query.swift` and confirm the
   lines match the table above; if they have drifted, match on the text
   quoted below, not the numbers.

1. `Sources/CumulusData/Condition.swift`, type doc. Replace lines 20-21

   ```swift
   /// path into an array element or through an optional) is a programmer error
   /// and traps naming the model (ADR 0013 §2).
   ```

   with

   ```swift
   /// path into an array element or through an optional) is a programmer error
   /// and traps (ADR 0013 §2). A debug build prints a message naming the model
   /// first; a release build stops without one (ADR 0021).
   ```

   Leave lines 33-35 (the model) untouched.

2. `Sources/CumulusData/Index.swift`, `Index.init`. Replace lines 44-46

   ```swift
       /// like the `\.publishedAt` above, is fine) traps naming the model
       /// (ADR 0013 §2), and so do an empty key list and a field named twice —
       /// all three are programmer errors in a declaration.
   ```

   with

   ```swift
       /// like the `\.publishedAt` above, is fine) traps (ADR 0013 §2), and so
       /// do an empty key list and a field named twice — all three are
       /// programmer errors in a declaration. A debug build prints a message
       /// naming the model first; a release build stops without one (ADR 0021).
   ```

   (All three messages do begin with `\(M.self)`, so "naming the model" is
   true of each in a debug build.)

3. `Sources/CumulusData/Index.swift`, `Index.text`. Replace lines 89-94

   ```swift
       /// Fields resolve as `Index.init`'s keys do (ADR 0013 §2). An empty
       /// field list, a field named twice, a weight on a field not listed, and
       /// a weight below 1 each trap naming the model — programmer errors in a
       /// declaration. Mongo accepts weights below 100,000; a larger one is
       /// refused at create time and reported by `db prepare` as an `error`
       /// line.
   ```

   with

   ```swift
       /// Fields resolve as `Index.init`'s keys do (ADR 0013 §2). An empty
       /// field list, a field named twice, a weight on a field not listed, and
       /// a weight below 1 each trap — programmer errors in a declaration. A
       /// debug build prints a message naming the model first; a release build
       /// stops without one (ADR 0021). Mongo accepts weights below 100,000; a
       /// larger one is refused at create time and reported by `db prepare` as
       /// an `error` line.
   ```

4. `Sources/CumulusData/Query.swift`, `Query.text(_:)`. Replace lines 88-91

   ```swift
       /// Traps naming the model when `M.indexes` declares no text index
       /// (`Index.text`) — a programmer error, caught on the first request
       /// rather than as Mongo's "text index required" (code 27) — even for a
       /// blank search. The check evaluates `M.indexes` on each call.
   ```

   with

   ```swift
       /// Traps when `M.indexes` declares no text index (`Index.text`) — a
       /// programmer error, caught on the first request rather than as Mongo's
       /// "text index required" (code 27) — even for a blank search. A debug
       /// build prints a message naming the model first; a release build stops
       /// without one, as ADR 0021 records for the KeyPath trap. The check
       /// evaluates `M.indexes` on each call.
   ```

5. `Sources/CumulusData/Request+Database.swift`, `Request.db`. Replace
   lines 10-12

   ```swift
       /// Using `req.db` before `app.cumulus.database.connect()` has run is a
       /// programmer error and traps: a correctly written `configure(_:)`
       /// connects before registering routes.
   ```

   with

   ```swift
       /// Using `req.db` before `app.cumulus.database.connect()` has run is a
       /// programmer error and traps: a correctly written `configure(_:)`
       /// connects before registering routes. A debug build prints a message
       /// naming the missing `connect()` call first; a release build stops
       /// without one, as ADR 0021 records for the KeyPath trap.
   ```

6. `docs/issues/m1/README.md` line 143: `- [ ] #187` becomes `- [x] #187`.

7. Verify (see Test Strategy), then run `bin/check` and state its result
   in the PR body. The PR body also notes: the `Predicate` to `Condition`
   path correction, that `Request.db` names the `connect()` call and not a
   model, the "as ADR 0021 records for the KeyPath trap" form at the two
   sites the ADR does not cover, and the ledger tick as the one non-`///`
   line.

Every replacement line above is at most 79 columns including indentation,
well inside `.swift-format`'s `lineLength: 110`. Do not run
`swift format --in-place` to rewrap; it does not reflow comments.

## Test Strategy

No test is added or changed; the issue rules them out and nothing
executable changes. The proof is three checks plus the gate:

- **Grep criterion.** `grep -rn '///.*trap' Sources/CumulusData` must show
  the same eight files and declarations as the table in Understanding,
  with `Query.swift` now also appearing (its sentence starts "Traps when"),
  and no line pairing "trap" with an unqualified "naming the model". Also
  run `grep -rn 'naming the model' Sources/CumulusData`: every hit except
  `Query+Terminals.swift:22` (`ModelNotFound`, a thrown error, unrelated)
  must sit in a sentence that begins "A debug build prints" or its wrapped
  continuation.
- **Swift diff is `///`-only.**
  `git diff master -- Sources Tests Plugins | grep '^[+-]' | grep -v '^[+-][+-]' | grep -v '^[+-] *///'`
  prints nothing, and `git diff --stat master` lists exactly the five
  files in Files to Touch.
- **Line length.** `swift format lint --strict --recursive Sources` is
  clean (also the first step of `bin/check`).
- **`bin/check`** passes. The existing exit tests are unaffected:
  `ConditionTrapTests` (`Tests/CumulusDataTests/ConditionTrapTests.swift`)
  already pins the path trap with a `#if DEBUG` gate on the stderr
  assertion, which is the behaviour these comments now describe.

No golden changes. No Mongo dependence.

## Non-Goals

- **No change to any trap, message or call.** Do not switch
  `preconditionFailure`/`precondition` to `fatalError` so the message
  prints in release builds. That is a behaviour change and a design
  question (`RequestLocal` chose `fatalError` deliberately; the ODM did
  not); file an issue if it seems worth raising.
- **No new exit tests** for the `Index` declaration traps, `Query.text`
  or `req.db`. The `//` comments at `Tests/CumulusDataTests/QueryTests.swift:33-34`
  and `IndexTests.swift:171-176` note those are unpinned; that stays so.
- **Do not reword those two test comments**, though both say "naming the
  model" unqualified. The issue forbids test changes. If it bothers a
  reviewer, it is a separate two-line follow-up.
- **Do not edit ADR 0013 §2 (line 204), ADR 0016 (lines 61, 122) or ADR
  0021.** Accepted ADRs are not edited for wording; ADR 0021 already
  records the truth.
- **Do not touch `ValidationErrors.swift:31,51` or `ValidationRule.swift:24`.**
  They say "traps" and make no claim about a message, so they are not
  among the unqualified claims, and the issue lists five sites.
- **Do not touch `Condition.path(_:)`'s comment** (the model) or
  `Condition.bson`'s.
- **Do not edit old plans** under `docs/plans/` that mention
  `Predicate.swift` or the old wording.

## Risks

- **Reviewer reads criterion 1 literally** and wants "naming the model" on
  `Request.db` or a bare `(ADR 0021)` at all five sites. The first would
  be false (the message names no model); the second is a one-token swap.
  Both are explained in Understanding points 2 and 4 so the PR body can
  carry the reasoning.
- **Criterion 3 versus the ledger tick.** One markdown line is not a
  `///` line. CLAUDE.md's rule is explicit, so the tick stays; say so in
  the PR body.
- **A concurrent PR touching the same comments.** `docs/plans/issue-139.md`
  and `issue-204.md` both told their implementers to leave this wording
  for #187, so no conflict is expected, but step 0's re-grep catches one.

## Complexity Assessment

low — five comment paragraphs and one checkbox, with the exact replacement
text given and no executable change.
