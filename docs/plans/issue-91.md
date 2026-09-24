# Issue #91: `@children` after disagreeing `@switch` arms: name it in the skill and pin it

## Understanding

A documentation-and-test chore handed off from #71 (ADR 0008, PR #92). The
compiler already refuses a `@children` that follows a `@switch` whose arms
leave the markup in different places, but two places do not say so:

1. The cumulus-conventions skill's `@children` placement bullet
   (`.claude/skills/cumulus-conventions/SKILL.md`, lines 150–159) says
   "not after an `@if` whose arms leave the markup in different places" and
   never mentions `@switch`.
2. `CodegenChildrenTests` (a `@Suite` inside
   `Tests/CumulusTemplatesTests/CodegenTests.swift`, line 567) pins the join
   for `@if`/`@else` (`refusedAfterDisagreeingArms`, line 668) but has no
   `@switch` case. ADR 0008 (lines 61–73) records the `@switch` rule in its
   "probe only … not yet pinned by a test — #91 asks for the pin" form.

**The issue's claim is verified against the code.** In
`Sources/CumulusTemplates/TemplateCodegen.swift`:

- `emit(_ nodes:indent:insideSwitch:context:into:errors:)` snapshots
  `let switchEntry = context` (line 408) and, for each `.directive` child
  when `insideSwitch` is true, scans the arm from that snapshot
  (`var arm = insideSwitch ? switchEntry : context`, line 494) and unions the
  exits (`switchJoin = switchJoin?.union(arm) ?? arm`, line 510). After the
  loop, `if let switchJoin { context = switchJoin }` (line 521).
- `emit(keyword:…)` for `.switch` then takes that as the directive's exit
  state: `case .switch: context = body` (lines 706–708) — the same
  union-of-arms an `@if`/`@else` chain produces. There is no implicit
  "no arm ran" path (Swift's `switch` is exhaustive; `Parser` admits only
  arms inside a `@switch`, see `ParserTests` line 927/931 and the
  `diagnostic-content-outside-switch-case` golden).
- The `.children` case (lines 421–428) then checks
  `context.isElementText` against the joined state and appends
  `.childrenOutsideContent(position:)` when any path is elsewhere.

So a `@children` after `@switch s { @case a { <a title=" } @case b { <a> } }`
is `childrenOutsideContent` today. The #71 plan's Amendment 2 probed exactly
this through the real compiler binary (`disagree.html` exit 1 with the
`childrenOutsideContent` message at the `@children` line; `agree.html`
exit 0). Nothing in the compiler changes here.

Scope, per the issue's own comment (from the #92 round-2 review): the skill
bullet, one test beside `refusedAfterDisagreeingArms`, the milestone tick,
and a PR body that names the pinning test. The ADR's "not yet pinned"
clause is **left as written** — accepted records are not edited
(`docs/adr/README.md`).

## Milestone

**M0** (docs/PRD.md §5, template compiler). Listed on
`docs/issues/m0/README.md` line 139 as an unticked box under the #71
hand-offs. The Prose need is the one that pulled #6/#71: Prose layouts and
components render `@children`, and the conventions skill is what `/port`
reads to know where a `@children` may sit — a skill that omits `@switch`
sends a porter to the compiler error instead of the rule. The test closes
the last enforced-but-unpinned bullet of ADR 0008's placement list that
has an issue number attached.

## ADR Coverage

**No new API surface.** The behaviour is already recorded by accepted ADR
0008 (`docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md`,
bullet at lines 61–73, which names #91 explicitly). This issue only pins
and documents what the ADR already says. Do not edit the ADR.

## Files to Touch

- `.claude/skills/cumulus-conventions/SKILL.md` — in the `@children`
  placement bullet (currently line 153), change "and not after an `@if`
  whose arms leave the markup in different places" to "and not after an
  `@if` or `@switch` whose arms leave the markup in different places".
  One phrase; re-wrap the bullet only if the line exceeds the file's
  existing wrap width.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — add one `@Test` to
  `CodegenChildrenTests` immediately after `refusedAfterDisagreeingArms`
  (after line 679, before `refusedAfterANonNeutralLoop`), using the suite's
  existing `emit([NodeKind])` / `directive(_:_:_:)` helpers.
- `docs/issues/m0/README.md` — tick the `#91` box (line 139). **Amendment
  1:** also add an unticked box for the follow-up issue the orchestrator
  files from Amendment 1 § Follow-up, on the line directly after #91.

No `Sources/` file changes. No golden changes.

## Order of Operations

1. **Skill wording.** Edit the bullet in
   `.claude/skills/cumulus-conventions/SKILL.md`. Verify with
   `grep -n '@if. or .@switch. whose arms' .claude/skills/cumulus-conventions/SKILL.md`
   (one hit) and confirm the surrounding sentence still reads as one
   list: "…not after an `@if` or `@switch` whose arms leave the markup in
   different places, and not inside, or after, a loop whose body leaves
   the markup somewhere else."

2. **Add the test.** Insert after `refusedAfterDisagreeingArms` in
   `CodegenChildrenTests`. It copies the two-part shape of
   `CodegenAttributeContextTests.switchArmsAreJoined` (line 1768) with
   `.children` in place of the interpolation, and reuses the exact arm
   texts already used by the suite's `@if` neighbours (`<a>` vs
   `<a title="`), so the refusal is the join and nothing else:

   ```swift
   @Test("@children after @switch arms that leave the markup in different places is refused")
   func refusedAfterDisagreeingSwitchArms() throws {
       // `@case`/`@default` arms are each scanned from the state the
       // `@switch` was entered in and their exits are unioned, exactly as
       // `@if` arms are (ADR 0008; `TemplateCodegen`, `case .switch:
       // context = body`). Swift's `switch` is exhaustive and the parser
       // admits nothing but arms, so there is no implicit empty arm to join.
       #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
           try emit([
               directive(
                   .switch,
                   "s",
                   [
                       directive(.case, ".published", [.text("<a title=\"")]),
                       directive(.default, "", [.text("<a>")]),
                   ]
               ),
               .children,
           ])
       }

       let swift = try emit([
           directive(
               .switch,
               "s",
               [
                   directive(.case, ".published", [.text("<span class=\"badge\">Published</span>")]),
                   directive(.default, "", [.text("<em>Draft</em>")]),
               ]
           ),
           .children,
       ])
       #expect(swift.contains("children.render("))
   }
   ```

   Notes for the implementer:
   - `directive(_:_:_:)` in this suite (line 800) builds a `.directive`
     with `elseBranch: nil`; `.default`'s condition string is ignored by
     `emit(keyword:)` (it emits the literal `default:` label, line 663), so
     `""` is fine and mirrors what `Parser` produces.
   - Every node in this suite carries `Self.position`, so the thrown
     error's position matches without further plumbing — same as the
     neighbours.
   - The template these nodes correspond to (for the doc comment or the
     PR body; the probe in `docs/plans/issue-71.md` Amendment 2 ran
     exactly this through the compiler binary) is:

     ```
     @template(children: Slot)
     @switch s {
     @case .published {
       <a title="
     }
     @default {
       <a>
     }
     }
     @children
     ```

     and the accepted twin replaces the arm bodies with
     `<span class="badge">Published</span>` and `<em>Draft</em>`.
   - The `throws` on the function is needed because the second half uses
     `try` outside `#expect(throws:)`; `acceptedAfterAgreeingArms` (line 703)
     is the precedent.

3. **Run the suite.**
   `swift test --filter CumulusTemplatesTests.CodegenChildrenTests` —
   the new case passes; every existing case still passes.

4. **Confirm nothing else moved.** `git status --porcelain` must list only
   the three files above. In particular no file under
   `Tests/CumulusTemplatesTests/Goldens/` changes — there is no new
   diagnostic case, and `diagnostic-children-outside-content` already
   covers `childrenOutsideContent`.

5. **Tick the box** in `docs/issues/m0/README.md` line 139 in the same
   commit.

6. **Format and gate.** `swift format lint` (the repo's `.swift-format`,
   `lineLength` 110 — the long `@Test` title string is under it), then
   `bin/check`; state the result in the PR body. The PR body must also say,
   per the issue comment, which test pins the `@switch` join for
   `@children`: `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms`
   — and that ADR 0008's "not yet pinned" clause is intentionally left
   unedited (accepted records are not edited; see `docs/adr/README.md`
   and the "ADR nits are declined" precedent from #92).

## Test Strategy

- **New:** `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms`
  (Swift Testing, in `Tests/CumulusTemplatesTests/CodegenTests.swift`).
  Two parts in one case, matching `switchArmsAreJoined`'s shape: (a) a
  `@switch` with one arm opening a quoted attribute value (`<a title="`)
  and one closing its tag (`<a>`), followed by `.children`, throws
  `CodegenError.childrenOutsideContent(position: Self.position)`; (b) the
  same `@switch` with both arms back in element content, followed by
  `.children`, emits `children.render(`.
- **Why AST-level and not a golden:** the suite pins placement rules
  through hand-built `NodeKind` trees (every neighbour does), and the
  parser-level path for `@switch`/`@case`/`@default` is already covered by
  the `codegen-switch` golden. `childrenOutsideContent` already has its
  `diagnostic-children-outside-content` fixture; the Goldens README rule
  ("every error case a template can reach has a `diagnostic-*` fixture")
  is per enum case, and no case is added.
- **No existing tests or goldens change.** The compiler is untouched, so
  a moved golden in `git status` at step 4 is a defect, not an update to
  bless.
- No Mongo, no generator build — `bin/check` alone is the gate.

## Non-Goals

- **Do not touch `TemplateCodegen.swift`** — no refactor of the
  fork/join, no rename of `switchEntry`/`switchJoin`, no comment edits.
  The acceptance criteria say "no change to `TemplateCodegen` behaviour",
  and the plan takes that as no change to the file at all.
- **Do not reword the `childrenOutsideContent` error message** ("make
  every `@if` arm and loop body before it leave the markup in element
  content" — it omits `@switch`). The issue comment names this as out of
  scope; ADR 0008 quotes the message verbatim, and a reword moves the
  `diagnostic-children-outside-content` golden and its ADR citation.
  The follow-up issue is drafted in Amendment 1 § Follow-up (it also
  carries the `CodegenComponentTests` mirror below); the orchestrator
  files it, the implementer adds its checklist box.
- **Do not edit ADR 0008** to remove "not yet pinned by a test". Accepted
  records are not edited; the PR body carries the pointer to the test.
- **Do not add a golden fixture** for this shape. No new diagnostic case;
  `codegen-switch` and `diagnostic-children-outside-content` already
  exist.
- **Do not add the `@switch` mirror to `CodegenComponentTests`**
  (`refusedAfterDisagreeingArms` at line 1338 has the same gap for
  components). It is the same join, but the issue asks for one test in
  `CodegenChildrenTests`; it is folded into the follow-up drafted in
  Amendment 1 § Follow-up.
- **Do not add the parametrised `arguments:` form** or extra arm shapes
  (`@default`-less, three arms, nested `@if` inside a `@case`). Two
  disagree (the same pair in both orders, per Amendment 1) / one agree.
- **Do not touch the skill beyond the one phrase** — no reflowing of
  other bullets, no adding a `@switch` example block.

## Risks

- **None material.** The change is one phrase and one test against
  verified behaviour. The only way the test fails is if the join is not
  what the code reads as — the #71 Amendment 2 probe already ran the
  disagree/agree templates through the built compiler with the expected
  exit codes, so that is excluded.
- **Hand-built `.default` with an empty condition:** `emit(keyword:)`
  ignores the condition for `.default` (line 663), so `""` cannot leak
  into the generated Swift. If a reviewer prefers, `directive(.case, "b", …)`
  for the second arm is equally valid and matches `switchArmsAreJoined`
  exactly; either is fine, but pick one and keep the doc comment honest
  about it.
- **Skill line width:** the bullet is hand-wrapped prose; adding
  " or `@switch`" to line 153 may push it past the file's wrap. Re-wrap
  just that bullet's lines; `swift format lint` does not cover `.md`, so
  eyeball it.

## Complexity Assessment

**low** — one phrase in a markdown skill, one ~30-line test copying an
existing neighbour's shape against behaviour already probed through the
real compiler, one checklist tick; no source, golden or ADR changes.

## Amendment 1 (from the PR #94 review)

The first build (commit `60952a3`, draft PR #94) shipped the skill phrase,
the test and the tick as planned. The review returned two "Should Fix"
findings and one nit; the user approved fixing both. Nothing in the
sections above is withdrawn — this amendment tightens the test and turns
the Non-Goals' "suggest a follow-up" into a filed issue.

### Finding 1 (should fix) — the refusal half cannot tell a union from "first arm wins"

`refusedAfterDisagreeingSwitchArms` (`Tests/CumulusTemplatesTests/CodegenTests.swift`,
lines 680–713 on the branch) puts the `<a title="` arm first. A mutant
join that keeps only the first arm's exit —

```swift
// Sources/CumulusTemplates/TemplateCodegen.swift:510, mutated
switchJoin = switchJoin ?? arm
```

— leaves the context in a quoted attribute value, so `.children` is
refused and the test passes for the wrong reason. Verified by reading
`MarkupContext.union` (`MarkupContext.swift:246`): the real join appends
`other`'s paths, so `isElementText` (`allSatisfy { $0.state == .text }`)
is false whenever *any* arm exits elsewhere, regardless of order. The
mutant is order-sensitive; the test as written is not.

For the record, the mutant does not survive the whole file: under it
`CodegenAttributeContextTests.switchArmsAreJoined`'s refusal half no longer
throws (its first arm ` href="` puts `{ y }` in a *legal* quoted value), so
that test fails. That is the `{ expr }` pin. ADR 0008 asks for a separate
`@children` pin, and the review's point stands: the `@children` test must
distinguish the join on its own.

**Fix — one test, two `#expect(throws:)`.** Replace lines 680–713 with the
following. The accept half is unchanged; the doc comment is trimmed (see
the nit); a second refusal with the arms swapped is added between the
first refusal and the accept half.

```swift
    @Test("@children after @switch arms that leave the markup in different places is refused")
    func refusedAfterDisagreeingSwitchArms() throws {
        // `@case`/`@default` arms are each scanned from the state the
        // `@switch` was entered in and their exits are unioned, exactly as
        // `@if` arms are (ADR 0008). Swift's `switch` is exhaustive and the
        // parser admits nothing but arms, so there is no implicit empty arm
        // to join. The same pair is refused in both orders: a join that kept
        // only the first arm's exit would pass one and fail the other.
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([
                directive(
                    .switch,
                    "s",
                    [
                        directive(.case, ".published", [.text("<a title=\"")]),
                        directive(.default, "", [.text("<a>")]),
                    ]
                ),
                .children,
            ])
        }
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([
                directive(
                    .switch,
                    "s",
                    [
                        directive(.case, ".published", [.text("<a>")]),
                        directive(.default, "", [.text("<a title=\"")]),
                    ]
                ),
                .children,
            ])
        }

        let swift = try emit([
            directive(
                .switch,
                "s",
                [
                    directive(.case, ".published", [.text("<span class=\"badge\">Published</span>")]),
                    directive(.default, "", [.text("<em>Draft</em>")]),
                ]
            ),
            .children,
        ])
        #expect(swift.contains("children.render("))
    }
```

Why the swapped pair and not a parametrised `arguments:` test: the
suite's neighbours are single-shape cases, the issue asked for "one test
beside `refusedAfterDisagreeingArms`", and the review asked for the
second `#expect` inside the same test. Two literal blocks are also the
shape a reader can diff against `switchArmsAreJoined`. The `@Test` title
stays as it is so the PR body's reference to the test does not move.

**The nit (doc comment cites `case .switch: context = body`).** Trim it to
the ADR citation, as the text above does. Reasons: (a) the quoted line is
where the joined state is *forwarded* (`emit(keyword:)`, `case .switch`),
not where the join happens (`switchJoin = switchJoin?.union(arm) ?? arm`
in `emit(_ nodes:…)`), so the citation points a reader one step away from
the mechanism the test pins; (b) a test comment quoting a source line by
content goes stale silently when `TemplateCodegen` is refactored, while
ADR 0008 is the settled record and itself carries the code pointer. The
test's job is to pin the ADR's rule, so the ADR is the right thing to
name.

### Finding 2 (should fix) — the follow-up named in Non-Goals was never filed

Non-Goals promised a follow-up for the `@if`-only wording of the placement
messages and for the missing `@switch` mirror in `CodegenComponentTests`.
No issue exists (`gh issue list --state all --search arm` shows only #91
and closed predecessors). Draft below; **the planner does not file it.**

#### Follow-up (draft — the orchestrator files it)

**Title:**
Placement diagnostics say `@if` arm only, and `CodegenComponentTests` has no `@switch` join pin (from #91)

**Labels:** `area:templates`, `kind:chore`, `complexity:low`

**Body:**

> `TemplateCodegen` joins `@switch` arms exactly as it joins `@if` arms
> (`emit(_ nodes:…)`: `switchJoin = switchJoin?.union(arm) ?? arm`), and
> ADR 0008 records that rule for `@children`. Two things still speak only
> of `@if` (from the #91 plan's Non-Goals and the PR #94 review):
>
> 1. **Three diagnostic messages** in `Sources/CumulusTemplates/CodegenError.swift`
>    name `@if` arms and not `@switch` arms, although the same join backs
>    all three:
>    - `childrenOutsideContent` (line 172): "…make every @if arm and loop
>      body before it leave the markup in element content"
>    - `componentOutsideContent` (line 179): the same clause
>    - `interpolationInAmbiguousContext` (line 133): "…depends on which
>      @if arm ran or on how many loop iterations came before it"
>
>    A porter who hits one after a `@switch` is told to fix an `@if` that
>    is not there. Reword each to name both (e.g. "every @if or @switch
>    arm", "which @if or @switch arm ran"); keep the rest of each message
>    verbatim. The messages are string literals, so no Linux re-probe is
>    needed.
>
>    Goldens that quote these messages move — all four are
>    `expected.diagnostics` only, no `expected.swift`/`expected.html`
>    beside them: `diagnostic-children-outside-content`,
>    `diagnostic-component-outside-content`,
>    `diagnostic-ambiguous-attribute-arms`,
>    `diagnostic-ambiguous-after-loop`. Re-bless them in the harness's
>    update mode and paste the diff in the PR body; a moved stage file of
>    any other kind is a defect. No `@Test` pins these strings
>    (`grep -rn 'every @if arm' Tests` hits only the goldens).
>
>    ADR 0008 (line 19) quotes the `childrenOutsideContent` remedy
>    verbatim. Accepted records are not edited (`docs/adr/README.md`); the
>    PR body notes that the ADR's quotation is the pre-#N wording. Error
>    text is not app-developer API, so no new ADR.
>
> 2. **`CodegenComponentTests` has no `@switch` mirror** of
>    `refusedAfterDisagreeingArms` (`Tests/CumulusTemplatesTests/CodegenTests.swift`
>    ~line 1373). Add one test beside it, mirroring
>    `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms` (#91): the
>    `<a title="` / `<a>` pair refused in **both orders** (so a join that
>    kept only the first arm cannot pass), plus an agreeing pair that
>    compiles. The suite's `codegen(_:).errors() == [refusal]` and
>    `emit(_:).contains("Card().render(")` idioms apply; `directive(_:_:_:)`
>    and `card(_:_:)` already exist there.
>
> No `TemplateCodegen` change. The skill bullet already names `@switch`
> (#91).
>
> ## Acceptance Criteria
> - [ ] `childrenOutsideContent`, `componentOutsideContent` and
>       `interpolationInAmbiguousContext` each name `@switch` alongside
>       `@if`; the rest of each message is unchanged.
> - [ ] The four `expected.diagnostics` goldens above are re-blessed and
>       are the only golden changes; the PR body pastes their diff.
> - [ ] `CodegenComponentTests` gains one test beside
>       `refusedAfterDisagreeingArms` that refuses a component after
>       disagreeing `@switch` arms in both arm orders and accepts agreeing
>       arms.
> - [ ] ADR 0008 is not edited; the PR body says its line-19 quotation is
>       the earlier wording.
> - [ ] `bin/check` passes; the milestone checklist box for this issue is
>       ticked.

#### Orchestration

1. **Orchestrator** files the issue:
   `gh issue create --title '<title above>' --body-file <draft> --label area:templates --label kind:chore --label complexity:low`
   and reports the number (#N below).
2. **Implementer** adds an unticked box to `docs/issues/m0/README.md` on
   the line directly after the `#91` line (currently line 139, before
   `#74`), in the same commit as the test fix:
   ```
   - [ ] #N — Placement diagnostics say `@if` arm only, and `CodegenComponentTests` has no `@switch` join pin (from #91)
   ```
3. **PR #94 body** gains one line naming it, e.g. "Follow-up filed: #N —
   the `@if`-only message wording and the `CodegenComponentTests`
   `@switch` mirror (from this plan's Non-Goals / the review)."

### Files to touch (amendment)

- `Tests/CumulusTemplatesTests/CodegenTests.swift` — replace
  `refusedAfterDisagreeingSwitchArms` (lines 680–713) with the text in
  Finding 1: trimmed doc comment, second `#expect(throws:)` with the arms
  swapped, accept half unchanged.
- `docs/issues/m0/README.md` — add the unticked `#N` box after line 139.
- PR #94 body — the follow-up line above.

Still untouched: `Sources/`, `Goldens/`, ADR 0008, the skill (already
done in the first build).

### Order of Operations (amendment)

1. Apply the Finding 1 test text.
2. `swift test --filter CumulusTemplatesTests.CodegenChildrenTests` — all
   cases pass.
3. **Mutant probe (verifies the fix does what the review asked).** Edit
   `Sources/CumulusTemplates/TemplateCodegen.swift:510` to
   `switchJoin = switchJoin ?? arm`, run **only**
   `swift test --filter CumulusTemplatesTests.CodegenChildrenTests`, and
   confirm `refusedAfterDisagreeingSwitchArms` now fails (the swapped
   refusal does not throw). Filter to this suite on purpose: run over the
   whole file the mutant is also caught by `switchArmsAreJoined`, which
   would hide whether the `@children` pin stands alone. Then `git checkout
   -- Sources/CumulusTemplates/TemplateCodegen.swift` and confirm
   `git diff --stat Sources/` is empty. Paste the failing-test line in the
   PR body.
4. Wait for #N from the orchestrator; add the checklist box.
5. `swift format lint`, `bin/check`; `git status --porcelain` lists only
   `Tests/CumulusTemplatesTests/CodegenTests.swift`,
   `docs/issues/m0/README.md` and `docs/plans/issue-91.md`.
6. Update the PR #94 body: the test now refuses the pair in both orders
   (state the mutant-probe result), the doc comment cites ADR 0008 only,
   and the follow-up line naming #N.

### Test Strategy (amendment)

- `refusedAfterDisagreeingSwitchArms` now has three parts: refuse
  (`<a title="`, `<a>`), refuse (`<a>`, `<a title="`), accept. The second
  refusal is the one the `?? arm` mutant fails; step 3 above proves it.
- No existing test or golden changes; no new fixture.

### Non-Goals (amendment)

- Do not reword the three messages or add the component mirror in this
  PR — that is #N, and the goldens it moves must not ride along with a
  test-only PR.
- Do not add a swapped-order refusal to `switchArmsAreJoined`; it already
  fails the mutant (its first arm is the legal state), so there is nothing
  to strengthen.
- Do not leave the mutant in the tree, even commented — step 3's revert
  check is mandatory.
