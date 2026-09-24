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
- `docs/issues/m0/README.md` — tick the `#91` box (line 139).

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
  Suggest a follow-up issue: "`childrenOutsideContent` /
  `componentOutsideContent` / `interpolationInAmbiguousContext` messages
  say `@if` arm, not `@switch`" — check all three messages together, since
  the same join backs all three.
- **Do not edit ADR 0008** to remove "not yet pinned by a test". Accepted
  records are not edited; the PR body carries the pointer to the test.
- **Do not add a golden fixture** for this shape. No new diagnostic case;
  `codegen-switch` and `diagnostic-children-outside-content` already
  exist.
- **Do not add the `@switch` mirror to `CodegenComponentTests`**
  (`refusedAfterDisagreeingArms` at line 1338 has the same gap for
  components). It is the same join, but the issue asks for one test in
  `CodegenChildrenTests`; file it as a follow-up if wanted, or fold it into
  the message-wording follow-up above.
- **Do not add the parametrised `arguments:` form** or extra arm shapes
  (`@default`-less, three arms, nested `@if` inside a `@case`). One
  disagree / one agree, as `switchArmsAreJoined` does.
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
