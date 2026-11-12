# Issue #134: Optional @Embedded property: no compile-time diagnostic is possible without a marker

## Understanding

ADR 0013 §1 lists three compile-time diagnostics for `@Model`; the third,
"an optional `@Embedded` property" (`docs/adr/0013-odm-surface.md:157`),
cannot be produced, and §6 says the parent's property "must be
non-optional" (`:269-272`) as though something enforced it. #102 found that
nothing can: a macro sees only the syntax it is attached to, so the parent
sees `var t: Typography?` and cannot learn that `Typography` is
`@Embedded`; the three type-level workarounds in the issue body do not
error on Swift 6.4 or 6.2.4 (Swift never selects an unavailable overload
while an available one exists).

The issue asks for a **decision**, not a feature: either (1) accept
runtime-only enforcement and correct ADR 0013's diagnostic list, or (2) add
a property-level marker, which §6 explicitly rejected and which therefore
needs a new ADR before any code.

**This plan recommends option 1 and is planned against it.** It is a
docs-only change: one new `extends` ADR, the M1 ledger, and one follow-up
issue. If the owner picks option 2 instead, this plan is void: the issue
gets the `needs-adr` label and `/design-api` runs before any code
(CLAUDE.md prime directive 1) — do not implement a marker from this file.

### Why option 1

1. **A marker would not deliver the diagnostic either.** The macro still
   cannot tell which unmarked properties hold an `@Embedded` type, so it
   could only diagnose `@Marker var t: T?` — the case where the developer
   already remembered the rule. The forgetful case (`var t: Typography?`,
   no marker) stays undiagnosable. The only way round that is to make the
   marker mandatory for composition (an unmarked `var typography:
   Typography` would no longer resolve `\.typography.headingFont`), which
   moves the runtime failure to a different mistake instead of removing it,
   and taxes every embedded property in every app to do so.
2. **§6 already rejected the marker**, for a reason that still holds ("the
   embedded type still needs its own table, so the marker would be on the
   wrong side"). Nothing learned since changes that.
3. **No Prose pull.** The port holds every embedded value non-optionally
   with defaults (`prose-swift/app/models/SiteSetting.swift:18-19`,
   `var typography: Typography = Typography()`, `var colors: Colors =
   Colors()`) or in an array (`Post.swift:26`, `[TOCEntry]`). A marker API
   would be a "someone might want" feature (prime directive 2).
4. **The runtime enforcement has landed and is specific.** Verified in
   this checkout: `Predicate<M>.path(_:)`
   (`Sources/CumulusData/Predicate.swift:32-39`) ends in a
   `preconditionFailure` whose message is

   ```
   "\(M.self) has no stored field for \(keyPath); paths into array elements and through optionals are not queryable (ADR 0013 §2)"
   ```

   Every path-taking API funnels through it: the comparison operators and
   factories (`Predicate.swift:124,131,150`), `Query.sorted`
   (`Query.swift:129`), `count(groupedBy:)` (`Query+Terminals.swift:90`),
   and `Index.init` / `Index.text` (`Index.swift:51,101,109`). So the
   mistake traps where the predicate, sort or index is *built* — on the
   first request or test that touches the scope, or at `cumulus db
   prepare` for an index — never as a silently wrong query. The message
   is printed in debug builds only; a release build traps without it (see
   the next section and the Amendment). The trap itself fires in both.
5. **The rule is really a use-site rule.** An optional embedded value is
   stored, decoded, and itself resolves to a path
   (`(\Kitchen.optionalTypography, "optionalTypography")` in
   `fieldPathTable`); only a path *through* it (`\.t?.x`) has no BSON path.
   "This KeyPath is not queryable" is a property of the query, and the
   place it is written is where the trap fires.

### What the trap actually prints (probed, this planner, 2026-11-10)

The issue says the precondition "names the model and the path". Probed
with a scratch `swiftc` program on Swift 6.4.2 (macOS, debug and `-O`) and
in `swift:6.2-noble` (6.2.4, debug and `-O`): for `struct K { var t: T? }`,
`"\(K.self) has no stored field for \(\K.t?.x as PartialKeyPath<K>)"`
renders as

```
K has no stored field for \K.t?.x?
```

identically in all four runs. **That was a probe of the string
interpolation (a `print`), not of the trap.** It says how the KeyPath is
spelled when the message is printed; it does not say the message is
printed. The trap itself was probed in the review of #181 and re-run by
this planner (same function shape as `Predicate.swift:32-39`: generic `M`,
`PartialKeyPath<M>`, the exact message literal, `preconditionFailure`):

| Toolchain | Build | stderr |
|---|---|---|
| 6.4.2 macOS | debug (`swiftc`) | `Fatal error: K has no stored field for \K.t?.x?; paths into array elements and through optionals are not queryable (ADR 0013 §2)` |
| 6.4.2 macOS | `-O` | nothing at all (0 bytes; exit 133) |
| 6.2.4 `swift:6.2-noble` | debug | the same `Fatal error:` line (exit 133) |
| 6.2.4 `swift:6.2-noble` | `-O` | only the `*** Signal 5: Backtracing …` / `Program crashed: System trap` banner; no message |

So the issue's premise — "the precondition names the model and the path"
— holds for `swift build` / `swift test` and not for `swift build -c
release`, which is what the generated app's deploy image runs
(`Sources/cumulus/AppTemplate/Dockerfile:35`). In a release build the
process still stops at the same place; it just does not say why.

Note the trailing `?` — Swift's KeyPath
description renders the optional-chain result that way; it is the
stdlib's spelling, not ours. (For contrast, a *computed* component such as
`\K.tags.count` prints `\K.tags.count` on macOS but
`\K.tags.<computed 0x… (Int)>` on Linux; that is outside this issue and
is only mentioned so the ADR does not over-claim "always prints the
source spelling".)

**No test pins the trap or its wording.** `ModelMacroRuntimeTests
.fieldPathTable` (`Tests/CumulusDataTests/ModelMacroTests.swift:72-90`)
pins that `fieldPath` returns `nil` for
`\Kitchen.optionalTypography?.headingFont`; nothing pins that `nil`
becomes a `preconditionFailure` with this message. The comments at
`Tests/CumulusDataTests/IndexTests.swift:168-173` and
`DatabaseTests.swift:227-229` ("Swift Testing has no death tests") are
stale — `Tests/CumulusCoreTests/RequestLocalTests.swift:105-111` uses
`#expect(processExitsWith: .failure, observing: [\.standardErrorContent])`
and passes on both toolchains. The new ADR therefore states the trap in
"probe only, not yet pinned by a test; #N asks for the pin" form, and a
follow-up issue is filed for the pin (step 2). The pin is **not** added in
this PR.

### Flag: the issue names no Prose source file

This is a `kind:gap` issue and names no file in `prose-rails`. That is
normally a stop condition. It is not treated as one here because no Prose
*behaviour* is being planned against — the deliverable is a record of a
Swift-compiler limitation and a correction to an accepted ADR, and the
only Prose fact relied on (the port holds no optional embedded value) was
read from `prose-swift/app/models/` directly, cited above. If a reviewer
disagrees, the fix is a one-line edit to the issue body, not to this plan.

### Erratum or new ADR

`docs/adr/README.md`: records are "never edited after acceptance —
superseding decisions get new records". `git log -- docs/adr/0013-odm-surface.md`
shows one commit; no accepted ADR in this repo has ever been edited in
place. The repo's form for "an accepted record said something that turned
out wrong" is a short `extends` record: ADR 0014 corrects 0009's emitted
expression, ADR 0017 extends 0013 §1, ADR 0020 extends 0007. So the
"erratum" the acceptance criterion allows is spelled as **ADR 0021,
`extends 0013 §1 and §6 (does not supersede it)`**. ADR 0013 itself is not
touched.

## Milestone

M1 (PRD §5) — follow-up from #102, listed under "Follow-ups filed during
M1" in `docs/issues/m1/README.md:126`. The Prose need is the embedded
`SiteSetting.typography` / `SiteSetting.colors` sub-documents (#121,
Rails `site_settings` columns in `db/structure.sql`): their fields are
read through `@Embedded`, and ADR 0013 is the contract the port and the
conventions skill cite for how to hold them. The need pulls an *accurate*
contract; it does not pull a new API.

## ADR Coverage

No new app-developer-facing API surface. The issue's deliverable is itself
an ADR: new record `docs/adr/0021-…` extending ADR 0013 §1/§6 (0021 is the
next free number — `ls docs/adr/` ends at 0020; re-check before writing).
It records a decision *not* to add API, so `/design-api` is not needed.

The amendment rewords one bullet of ADR 0021 before merge (the record is
not yet on `master`, so `docs/adr/README.md`'s never-edited rule does not
yet bind it). It adds no API and changes no decision.

Option 2 (not recommended) would be new API surface and would need
`needs-adr` + `/design-api` before any code.

## Files to Touch

- `docs/adr/0021-optional-embedded-is-enforced-at-runtime.md` — **new** (written at 64d8b04). The `extends 0013 §1 and §6` record: withdraws the "optional `@Embedded` property" compile-time diagnostic, restates what is true, records why the marker stays rejected. Required content is listed under Order of Operations step 3. **Rebuild edit:** the third "What is true instead" bullet (line 13) is replaced with the debug/release-qualified wording in the Amendment; nothing else in the file changes.
- `docs/issues/m1/README.md` — tick `#134` at line 126 and append `→ ADR 0021` (the form line 131 uses for #149); add an unticked box for the follow-up pin issue filed in step 2.
- `.claude/agent-memory/issue-planner/` — the planner's notes from this session, already written; stage and commit them (they are versioned on purpose). **Rebuild:** `project_macro_and_bson_facts.md` and `MEMORY.md` were corrected by the planner during the amendment (the trap prints its message in debug only); stage them as they are, do not rewrite them.
- `docs/plans/issue-134.md` — this file, committed with the PR (now including the Amendment).
- GitHub issue #180 — not a file: one `gh issue comment 180` (Amendment step A3).

Not touched, deliberately:

- `docs/adr/0013-odm-surface.md` — accepted; never edited.
- `Sources/CumulusData/Embedded.swift`, `Macros.swift`, `Predicate.swift`, `Index.swift` — the `Embedded` doc comment (`Embedded.swift:4-12`) already says "The macro cannot diagnose that"; the trap message already names model, path and reason.
- `.claude/skills/cumulus-conventions/SKILL.md:298-301` — says "hold it non-optionally", which is still the guidance and makes no diagnostic claim.
- `Sources/cumulus/AppTemplate/app/models/Note.swift:38-39` — same; no diagnostic claim.
- Anything under `Tests/`.

## Order of Operations

**Rebuild note:** steps 0-6 were carried out at 64d8b04. The rebuild after
the review of #181 runs only steps A1-A5 in **Amendment (review of #181)**
at the end of this file, in that order (A1 ADR bullet, A2 stage planner
memory, A3 comment on #180, A4 commit, A5 gate and PR body). Steps 0-6
stay here as the record of what was built, with step 3 corrected.

0. `git fetch origin && git rebase origin/master`. Confirm `ls docs/adr/`
   still ends at `0020-…`; if another record took 0021, use the next free
   number and substitute it everywhere below.

1. **Verify every citation before writing.** Run and paste the output in
   the PR body:

   ```sh
   grep -n 'optional `@Embedded` property' docs/adr/0013-odm-surface.md          # 1 hit, §1
   grep -n 'non-optional (optional chaining' docs/adr/0013-odm-surface.md        # 1 hit, §6
   grep -n 'has no stored field for' Sources/CumulusData/Predicate.swift         # 1 hit
   grep -n 'Predicate<M>.path' Sources/CumulusData/*.swift                       # 8 call sites
   grep -n 'optionalTypography?.headingFont, nil' Tests/CumulusDataTests/ModelMacroTests.swift   # 1 hit
   grep -n 'func fieldPathTable' Tests/CumulusDataTests/ModelMacroTests.swift    # 1 hit
   grep -n 'The macro cannot diagnose' Sources/CumulusData/Embedded.swift        # 1 hit
   ```

   If any count differs, stop and reconcile the ADR text with what is
   actually there — do not cite from this plan's memory of the code.

2. **File the follow-up issue** (`gh issue create`, labels `area:odm`,
   `kind:chore`, `complexity:low`, milestone M1 as the other follow-ups
   are filed): "Pin the unresolvable-KeyPath trap with an exit test". Body:
   `Predicate<M>.path(_:)`'s `preconditionFailure` is unpinned; add
   `#expect(processExitsWith: .failure, observing:
   [\.standardErrorContent])` cases in `Tests/CumulusDataTests/` (the shape
   `RequestLocalTests.readingOutsideAScopeTraps` uses) for a path through
   an optional embedded value, asserting stderr contains the model name
   and `has no stored field for`; and correct the stale "Swift Testing has
   no death tests" comments at `IndexTests.swift:168-173` and
   `DatabaseTests.swift:227-229`. Scope note for that issue: assert on the
   stable prefix, not on the stdlib's KeyPath rendering (`\K.t?.x?`, and
   computed components print an address on Linux). Record the new issue
   number as `#N` for steps 3 and 4. (Filed as **#180**; `#N` below means
   #180.)

3. **Write `docs/adr/0021-optional-embedded-is-enforced-at-runtime.md`.**
   Header in the house form:

   ```
   # 0021 — An optional `@Embedded` property is not a compile-time error; paths through it trap at runtime

   **Status:** accepted · <date> · extends 0013 §1 and §6 (does not supersede it)
   ```

   Short, in the register of ADR 0014 (a few paragraphs, no API sketch).
   It must state, and only state, the following:

   - **What is withdrawn.** ADR 0013 §1's diagnostic list has two
     producible entries (no `id: ObjectID`; a stored property that isn't
     `Codable`), not three. §6's "must be non-optional" is guidance, not
     an enforced rule.
   - **Why it cannot be produced.** A macro sees only the attached
     declaration's syntax. The three workarounds from the issue body,
     named as probed in #102 on Swift 6.4 and 6.2.4 (unavailable
     constrained overload; the same with `@_disfavoredOverload` on the
     fallback; unavailable conditional `extension Optional: Embedded`),
     and the one-line reason (Swift's overload ranking never chooses an
     unavailable candidate while an available one exists; and a failing
     type check would land in the expansion buffer, not at the property).
     Attribute these to #102's probes — do not re-word them as new claims
     and do not write "Swift rejects/accepts X" beyond what the issue
     states.
   - **What is true instead**, each with its evidence:
     - an optional embedded value encodes and decodes as any optional
       `Codable` value, and the property itself resolves to its path —
       pinned by `ModelMacroRuntimeTests.fieldPathTable`
       (`(\Kitchen.optionalTypography, "optionalTypography")`) and the
       round-trip cases beside it (cite only the test functions step 1's
       greps and a read of the file confirm);
     - a path through it (`\.t?.x`) resolves to `nil` — pinned by the
       same table's `(\Kitchen.optionalTypography?.headingFont, nil)`;
     - that `nil` is ADR 0013 §2's unresolvable KeyPath:
       `Predicate<M>.path(_:)` ends in a `preconditionFailure` carrying
       the message quoted in Understanding, at predicate/sort/group/index
       construction. The message is printed in debug builds only; the
       exact wording this bullet must take is in **Amendment (review of
       #181)** below, which replaces the earlier "traps with …" form.
   - **The decision.** Runtime-only enforcement is accepted. Guidance is
     unchanged: hold embedded values non-optionally and give their fields
     defaults.
   - **Rejected: a property-level marker.** §6's rejection stands, plus
     the new reason from Understanding point 1 (the macro could diagnose
     only a *marked* optional property; the unmarked case stays
     invisible, unless the marker becomes mandatory for every embedded
     property). And no Prose pull (the port holds none optionally).
     Revisit only if a port need for querying inside an optional
     sub-document appears.
   - **Nothing else in 0013 changes.**

   Do not add: a Swift API sketch, a claim that `\.t == nil` or
   `.exists(\.t)` works (no test in this checkout pins a predicate on an
   optional embedded property — say only that the property resolves to its
   path), or any promise about a future marker.

4. **Update `docs/issues/m1/README.md`:** line 126 becomes
   `- [x] #134 — Gap: optional `@Embedded` diagnostic (follow-up from #102) → ADR 0021`;
   add `- [ ] #N — Chore: pin the unresolvable-KeyPath trap with an exit test (follow-up from #134)`
   at the end of the "Follow-ups filed during M1" list.

5. **Commit** with explicit paths (`git add docs/adr/0021-*.md
   docs/issues/m1/README.md docs/plans/issue-134.md
   .claude/agent-memory/issue-planner`). Imperative subject; body says it
   serves M1.

6. **Gate:** run `bin/check` and state the result in the PR body. PR body
   also carries: the step 1 grep output, the decision (option 1) and its
   reasons in two or three lines, the probe transcript from Understanding,
   "ADR 0013 not edited, per docs/adr/README.md", and `Closes #134`.

## Test Strategy

No test is added, changed or removed, and no golden changes; this is a
docs-only PR and `bin/check` passing unchanged is the gate.

The ADR's factual claims rest on tests that already exist and must be
cited by name after step 1 confirms them:

- `@Suite("@Model at runtime") ModelMacroRuntimeTests.fieldPathTable`
  (`Tests/CumulusDataTests/ModelMacroTests.swift`) — the property
  resolves; the path through it is `nil`.
- The same suite's round-trip tests — an optional embedded value survives
  BSON (the `Kitchen` fixture carries `optionalTypography`, and the decode
  test at `:123` expects `nil` when the key is absent).

The one claim with no test — that the `nil` becomes a trap, and that a
debug build prints the quoted message while a release build does not — is
stated in the ADR as probe-only and handed to follow-up #180 (step 2),
which will pin the debug half with an exit test. That exit test asserts
on stderr, so it passes under the debug `swift test` that `bin/check`
runs and would fail under `swift test -c release`; Amendment step A3
records that on #180 so its implementer gates or documents it. That split
is deliberate: accepted ADRs are never edited, so the rule goes in now in
its honest form, and the closing PR for `#N` names the pinning test in
its body rather than amending 0021.

No real-MongoDB test is involved (path resolution and the trap happen
before any driver call).

## Non-Goals

- **No property-level marker**, no `@EmbedsOne`/`@Embedded var`, no macro
  change of any kind. That is option 2 and needs `/design-api` first.
- **No edit to `docs/adr/0013-odm-surface.md`** — not the diagnostic
  list, not §6's "must". Say so in the PR body.
- **No exit test in this PR**, and no edit to the stale "no death tests"
  comments — both belong to follow-up `#N`.
- **No change to the trap message.** It already names the model, the
  KeyPath and "through optionals". Do not try to "fix" the trailing `?`
  in `\K.t?.x?`; it is the stdlib's KeyPath description.
- **Do not make optional-chained paths resolve** (teaching
  `_cumulusEmbeddedFieldPath` to compose through `Optional`). It has no
  Prose pull and is a design change to ADR 0013 §2/§6.
- **Do not convert the trap into a thrown error** — ADR 0013 §2 chose
  `preconditionFailure`.
- **Do not change `Sources/CumulusData/Predicate.swift` at all in this
  PR** — in particular do not switch `preconditionFailure` to
  `fatalError` (which would print the message under `-O`) and do not
  touch the doc comment at `:31` ("or a trap naming the model"), even
  though it carries the same debug-only caveat. This PR records what the
  code does; it does not change it. Whether release builds should name
  the model and path is a real question, but it is a behaviour change
  across every path-taking ODM API and touches ADR 0013 §2's choice of
  `preconditionFailure`; if the owner wants it, it is a separate issue
  (possible title: "Unresolvable-KeyPath trap prints nothing in release
  builds"), not a rider here. Do not file that issue unprompted; the #180
  comment in step A3 mentions the doc comment so it is not lost.
- **Do not rewrite the rest of ADR 0021.** Only the line-13 bullet
  changes. The title, the decision paragraph and the rejected-marker
  paragraph stay byte-identical.
- **Do not edit #180's body** — add a comment; the body is what the
  ledger line and ADR 0021 point at.
- **No `cumulus db prepare`-time or boot-time scan** for optional
  embedded properties; Swift cannot enumerate them without the macro's
  help, and that is the marker again.
- **No doc-comment churn** in `Embedded.swift`, `Macros.swift`, the
  conventions skill or the app template; they already say the right
  thing. #136 (macro diagnostics from the #102 review) is a separate
  issue — do not fold it in.

## Risks

- **ADR number collision.** Another in-flight PR may take 0021; step 0
  re-checks.
- **Over-claiming in the record.** The tempting sentences — "`\.t == nil`
  still works", "the message prints the source spelling of the path" —
  are not pinned (the second is false for computed components on Linux).
  Step 3 lists exactly what may be stated.
- **Line numbers drift.** Every `file:line` in this plan was read at
  82aadf0; step 1's greps, not these numbers, are the source of truth.
- **Over-claiming in the other direction.** The amended ADR sentence
  must not say the mistake "will" be caught before production. The trap
  is independent of the data but not of code coverage: it fires only when
  the code that builds the offending predicate, sort, group or index
  actually runs. Say "is expected to surface in development and tests";
  do not say "cannot reach production".
- **Editing a record marked accepted.** ADR 0021 says "accepted" but
  exists only on this unmerged branch; `docs/adr/README.md`'s
  never-edited rule starts at merge, which is exactly why the review made
  this blocking now. Editing it in this PR is correct; say so in the
  commit body so the history does not read as a precedent for editing
  merged records.
- **Owner picks option 2.** Then none of this applies; see Understanding.
- **Toolchain note.** The local macOS toolchain is now 6.4.2 (the #102
  probes were on 6.4.0); the workaround probes were not re-run here, only
  the message-rendering probe was. The ADR attributes the workaround
  probes to #102 and its toolchains rather than restating them as
  current.

## Complexity Assessment

low — `complexity:low` is right for option 1: one new short ADR, one
ledger edit and one follow-up issue, with no source, test or golden
change. The amendment keeps it low: one bullet of the ADR reworded, one
issue comment, one commit. (Option 2 would be medium at least: a `/design-api` session, a new
macro, expansion pins and compile-fail fixtures, and it would relitigate
an explicit §6 rejection.)

## Amendment (review of #181)

Appended 2026-11-10 after the review of PR #181 at 64d8b04. Steps 0-6
above are done (ADR 0021 written, #134 ticked, #180 filed and boxed in
the ledger). The decision — option 1, runtime-only enforcement — is
unchanged and is not up for re-litigation in the rebuild. The rebuild is
steps A1-A5 below and nothing else.

### The finding (blocking)

ADR 0021 line 13 says `Predicate<M>.path(_:)` "traps with" the message
naming the model and the path. `Sources/CumulusData/Predicate.swift:34` is
a `preconditionFailure`. In an `-O` build the standard library stops the
process without printing a `preconditionFailure` message. The four-way
table under "What the trap actually prints" is the evidence (reviewer's
probe, re-run by this planner with the same result on both toolchains).
The generated app's deploy image builds with `swift build -c release`
(`Sources/cumulus/AppTemplate/Dockerfile:35`), so in production the
mistake is a bare trap that names nothing.

This plan was the source of the error: its "identically in all four runs,
debug and `-O`" sentence described a `print` of the interpolated string,
not a run of the trap, and step 3 then told the implementer to write
"traps with the message". Both are corrected in place above. The
implementer followed the plan correctly.

It blocks because an ADR cannot be corrected after merge
(`docs/adr/README.md`), and because the issue offers option 1 on the
premise that the trap "names the model and the path" — the record of the
accepted trade-off has to say when that is true.

Why the decision still stands: the trap does not depend on the data. It
fires whenever the code that builds the offending predicate, sort, group
or index runs, so it is hit in development and under `swift test`, both
debug builds, where the message prints. A release build still stops at
the same point rather than sending a wrong query.

### A1. Replace ADR 0021's line-13 bullet

In `docs/adr/0021-optional-embedded-is-enforced-at-runtime.md`, replace
the whole third bullet under "What is true instead:" (the one beginning
"That `nil` is §2's unresolvable KeyPath") with this text. Keep it one
bullet; the file does not hard-wrap, so keep it on one line:

```
- That `nil` is §2's unresolvable KeyPath: `Predicate<M>.path(_:)` ends in a `preconditionFailure` with the message `"\(M.self) has no stored field for \(keyPath); paths into array elements and through optionals are not queryable (ADR 0013 §2)"`, reached where the predicate, sort, group or index is built. A debug build (`swift build`, `swift test`) prints that message as a `Fatal error:` line before it stops. A release build (`swift build -c release`, which the generated app's Dockerfile uses) stops at the same point without printing the message, so in production the failure names neither the model nor the path. The trap does not depend on the data: it fires whenever the code that builds the predicate, sort, group or index runs, so the mistake is expected to surface in development and in tests, where the message prints. Probe only (#134 plan and the review of #181, Swift 6.4.2 on macOS and 6.2.4 in `swift:6.2-noble`: a debug build prints `Fatal error: K has no stored field for \K.t?.x?; …`, an `-O` build prints no message), not yet pinned by a test; #180 asks for the pin.
```

Wording rules, if the text has to be adjusted for any reason:

- Never "traps with <message>" unqualified. The message is always
  attached to "a debug build prints".
- Say what release does in plain terms: it stops, it prints no message.
  Do not describe the Linux backtrace banner; it is the runtime's, varies
  by platform, and is not ours to promise.
- "is expected to surface in development and in tests" — not "will", not
  "cannot reach production". Coverage is the developer's.
- Keep "Probe only … not yet pinned by a test; #180 asks for the pin."
  That clause is the house form for an enforced-but-unpinned rule and the
  review confirmed it is accurate.
- Do not mention `fatalError`, `-Ounchecked`, or any plan to change the
  trap. The record states what is, not what might be done.

Nothing else in the ADR changes. The title ("paths through it trap at
runtime") is true in both configurations. The decision paragraph
("Runtime-only enforcement is accepted") is true in both. Leave them.

Verify after the edit:

```sh
grep -c 'traps with' docs/adr/0021-optional-embedded-is-enforced-at-runtime.md      # 0
grep -c 'A debug build' docs/adr/0021-optional-embedded-is-enforced-at-runtime.md   # 1
grep -c 'swift build -c release' docs/adr/0021-optional-embedded-is-enforced-at-runtime.md   # 1
grep -n 'swift build -c release' Sources/cumulus/AppTemplate/Dockerfile             # 1 hit (line 35 at 64d8b04)
grep -n 'preconditionFailure' Sources/CumulusData/Predicate.swift                   # includes the path(_:) site
git diff --stat master -- docs/adr/0013-odm-surface.md Sources Tests                # empty
```

If the Dockerfile grep finds nothing, stop: the ADR's "which the generated
app's Dockerfile uses" clause would be false, and the sentence needs to
drop it rather than cite it.

### A2. Planner memory (already done — stage only)

The planner corrected
`.claude/agent-memory/issue-planner/project_macro_and_bson_facts.md` (the
"Unresolvable-KeyPath trap and KeyPath rendering" bullets) and the
matching line in `.claude/agent-memory/issue-planner/MEMORY.md` during
this amendment. Stage both as found. Do not stage
`.claude/agent-memory/issue-reviewer/` on the planner's behalf; those
files are the reviewer's and are committed by whoever runs that stage
(they show as modified in this worktree — leave that to the
orchestrator).

### A3. Comment on #180

#180's exit test asserts that stderr contains the model name and `has no
stored field for`. That is true only of a debug build. Add a comment (do
not edit the body):

```sh
gh issue comment 180 --body-file - <<'EOF'
Note from the review of #181 (ADR 0021):

`Predicate<M>.path(_:)` uses `preconditionFailure`, and an `-O` build stops without printing a `preconditionFailure` message. Probed on Swift 6.4.2 (macOS) and 6.2.4 (`swift:6.2-noble`): a debug build prints `Fatal error: <Model> has no stored field for …`; an `-O` build prints no message (nothing on macOS, only the runtime's backtrace banner on Linux).

For this issue that means:

- The stderr assertion passes under the debug `swift test` that `bin/check` runs and would fail under `swift test -c release`. Either gate the stderr half on `#if DEBUG` (keeping the `processExitsWith: .failure` half unconditional, since the trap fires in both), or say in the test's comment that it is a debug-configuration pin.
- The doc comment on `Predicate.path(_:)` ("or a trap naming the model", `Sources/CumulusData/Predicate.swift`) has the same debug-only caveat. It was left alone in #181 (docs-only PR); this issue is a natural place to qualify it.

ADR 0021 states the debug/release split; nothing here changes its decision.
EOF
```

Confirm with `gh issue view 180 --json comments --jq '.comments | length'`
(expect 1 at the time of writing; 0 before).

### A4. Commit

A new commit on the PR branch, not an amend of 64d8b04 (the review cites
that SHA). Explicit paths only:

```sh
git add docs/adr/0021-optional-embedded-is-enforced-at-runtime.md \
        docs/plans/issue-134.md \
        .claude/agent-memory/issue-planner/project_macro_and_bson_facts.md \
        .claude/agent-memory/issue-planner/MEMORY.md
```

Imperative subject (for example "Qualify ADR 0021: the trap message
prints in debug builds only"). Body: serves M1; addresses the blocking
finding in the review of #181; notes that ADR 0021 is edited before merge,
which `docs/adr/README.md` permits, and that ADR 0013 is still untouched.
`docs/issues/m1/README.md` needs no change (the #134 tick and the #180
box are already there and still accurate).

### A5. Gate and PR body

Run `bin/check`; state the result in the PR body. The orchestrator owns
the PR body; it should now carry, in addition to what step 6 lists:

- the qualifier wherever it says the trap message names the model and the
  path ("in debug builds; a release build traps without printing it");
- the four-row probe table from "What the trap actually prints" (the
  review noted the original body omitted the probe transcript and the
  step 1 grep output);
- one line: "ADR 0021 line 13 reworded before merge per review; decision
  unchanged; `Predicate.swift` not touched";
- the A1 verification grep output.

### What the amendment deliberately leaves alone

See Non-Goals: no change to `Predicate.swift` (neither the
`preconditionFailure` nor its doc comment), no new issue filed for
release-build diagnostics unless the owner asks, no edit to #180's body,
no other edit to ADR 0021, no exit test here.
