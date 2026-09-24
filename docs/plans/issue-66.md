# Issue #66: TemplateProp.isOptional: (User?) is missing from the enumerated miss list

## Understanding
`TemplateProp.isOptional` (`Sources/CumulusTemplates/TemplateProp.swift`)
is a two-test syntactic hint: the type text ends in `?`, or it ends in `>`
and begins `Optional<` / `Swift.Optional<`. Its doc comment enumerates the
forms that rule reads as non-optional even though Swift would resolve them
as optional. #35 (PR #63) established that because the list enumerates its
own misses, it must be complete. The round-2 review of PR #63
(`docs/reviews/issue-35-pr-63-round-2.md`, line 132) found one more shape:
a parenthesised optional. The review nit names two spellings — `(User?)`
and `(Optional<User>)` — the issue body names only the first. Plan against
the review: both spellings land in the doc and both get a test row.

Interpretation chosen: **document the miss; do not extend detection.**
Reasons, in order:

1. The issue's "Out of scope" carries #35's fence over the `isOptional`
   contract itself. Changing what the flag returns for any input is a
   contract change.
2. Extending is not "strip the outer parentheses." `(User?)` is `User?` in
   Swift only because a one-element parenthesised type is the type itself;
   `(Int, User?)` is a non-optional tuple, `(Int) -> User?` is a function
   type, and `((User?))` nests. Handling `(User?)` correctly means
   deciding whether the parentheses enclose exactly one top-level type,
   which is the first step of a Swift type parser — the thing the doc says
   this compiler deliberately does not have ("this compiler parses no
   Swift types").
3. Nothing about correctness rests on the flag; codegen emits `type`
   verbatim. A missed miss costs nothing today. A wrong "extension" would
   cost a later stage a false positive.

The doc's general rule statement ("two tests on the whole string") already
implies the miss, so this is the weakest entry on the list — but the list
is either complete or worthless, so it goes in.

## Milestone
M0 (docs/PRD.md §5). Prose need: the template compiler's `@template(…)`
header is the typed contract every Prose view declares; a later stage
(component call-site omission checks) will read `isOptional`, and the doc
that stage relies on must not claim more than the code does. This is
hand-off hygiene from #35, tracked at `docs/issues/m0/README.md` line 135.

## ADR Coverage
No new API surface. `isOptional` is unchanged in signature and behaviour;
only its doc comment and a test row change. ADR 0002 governs the header
and is untouched.

## Files to Touch
- `Sources/CumulusTemplates/TemplateProp.swift` — add one bullet to the
  `isOptional` miss list (lines ~36–46) covering `(User?)` and
  `(Optional<User>)`: the text ends in `)`, neither `?` nor `>`, and the
  compiler does not peel parentheses because doing so would need to tell a
  one-element parenthesised type from a tuple or a function type.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — add
  `("(User?)", false)` and `("(Optional<User>)", false)` to the
  `optionalityIsDecidedTextually` argument table (lines ~89–105).
- `docs/issues/m0/README.md` — tick the #66 box on line 135.

## Order of Operations
1. Add the two rows to `optionalityIsDecidedTextually` in
   `TemplatePropTests.swift`. Run
   `swift test --filter CumulusTemplatesTests.TemplatePropTests` — both
   rows must pass *before* any source change, which proves the rows pin
   existing behaviour rather than a change (there is none).
2. Add the miss-list bullet to the `isOptional` doc in
   `TemplateProp.swift`. Keep the bullet in the list's existing voice: the
   shape, then why the two tests do not see it. Suggested wording (adjust
   to fit the 100-column `.swift-format` limit; do not hand-align):

   ```
   /// - `(User?)`, `(Optional<User>)` — the text ends in `)`, neither `?`
   ///   nor `>`. Peeling the parentheses would mean telling a one-element
   ///   parenthesised type from a tuple (`(Int, User?)`) or a function
   ///   type (`(Int) -> User?`), and that is a Swift type parser.
   ```

   Place it after the `User?.Type` bullet (both are "ends in something
   else" misses) and before `Optional < User >`.
3. Tick line 135 of `docs/issues/m0/README.md`.
4. `swift format lint` on the two Swift files, then `bin/check`. State
   the result in the PR body.

## Test Strategy
- `TemplatePropTests.optionalityIsDecidedTextually` gains two rows:
  `("(User?)", false)` and `("(Optional<User>)", false)`. This is the
  existing idiom — every named miss in the doc has a row in this table
  (`User!`, `[User?]`, `Optional < User >`, `User?.Type`, …), so the doc
  and the table stay one-to-one. The row also exercises the splitter:
  `value: (User?)` must parse as exactly one prop (`parsed.count == 1`),
  which the test already asserts.
- No golden changes: `GoldenStage.swift` prints `optional` only when the
  flag is true, and no golden template uses a parenthesised optional.
  Confirm with `grep -rn "(User?)\|(Optional<" Tests/CumulusTemplatesTests/Goldens`
  — expected empty.
- No existing test changes. Nothing is a regression because behaviour is
  unchanged.

## Non-Goals
- Do **not** extend `isOptional` to peel parentheses, even for the
  "obvious" `(X?)` case — see Understanding (2). If a later stage needs
  it, that is a contract change under a new issue, and its first question
  is whether a stage that needs it should be asking the Swift compiler
  instead.
- Do not add a "parenthesised" or "paren depth" helper to `TemplateProp`;
  `indexOfTopLevel` already tracks depth for comma splitting and must not
  be repurposed as a type parser.
- Do not restructure the miss list (e.g. into a table, or grouped by
  "ends in X") — one added bullet, same voice.
- Do not touch `ParserTests.swift` or `CodegenTests.swift`; the
  `isOptional:` literals there construct props directly and are not about
  detection.
- Do not edit ADR 0002 to mention this (ADR nits are declined per
  `docs/adr/README.md`).
- Do not audit the doc for *further* misses beyond the two the review
  named. If the implementer notices another, file it as a new chore
  citing #35's rule; do not fold it in silently.

## Risks
- None technical. The only way to get this wrong is to "helpfully" extend
  detection and change a return value; step 1 (rows pass before the source
  edit) is the tripwire for that.
- `.swift-format` line limit: doc-comment lines over 100 columns are a
  lint failure, and warnings are errors — let the formatter wrap.

## Complexity Assessment
low — one doc bullet, two test rows, one checklist tick; behaviour is
unchanged and the test idiom already exists.
