# Issue #74: Goldens: move component companions under components/ and drop the Models.swift aliases

## Understanding

PR #73 (#47) taught the golden harness to discover a companion template one
directory below its fixture (`GoldenFixture.fixtures(in:)` →
`nestedCompanions`), name it `<fixture>/<dir>/<stem>`, keep its expectations
beside it (`<dir>/<stem>.expected.*`), and compile it by its fixture-relative
view path (`GoldenFixture.viewPath` returns `inputFileName` when it contains a
`/`). The three layout companions moved under `layouts/` on that PR; the
three component companions did not (the #47 plan's Non-Goals fenced them
off). Today:

- `Goldens/component-children/card.html` is fixture `component-children/card`,
  compiled by view path `component-children/card.html`, so its golden is
  `struct ComponentChildrenCard: Layout`.
- `Goldens/component-nested/panel.html` / `badge.html` likewise emit
  `struct ComponentNestedPanel: Layout` / `struct ComponentNestedBadge: Template`.
- Every *caller* golden already spells the bare name ADR 0007 decides
  (`Card(title: "Recent", …)`, `Panel(heading: …)`, `Badge(label: "new")` in
  `component-children/expected.swift`, `component-nested/expected.swift`,
  `component-nested/panel.expected.swift`), so the compiled corpus in
  `Tests/CumulusViewTests/CompiledGoldens/` only builds because
  `Models.swift` carries `typealias Card = ComponentChildrenCard`,
  `typealias Panel = ComponentNestedPanel`, `typealias Badge = ComponentNestedBadge`
  under a "Test glue, not a naming decision" comment.

This issue moves the three companions into a `components/` subdirectory of
their fixture so the existing nested-companion rule compiles them by view
path `components/card.html` etc., `TemplateTypeName.derive` strips the
leading `components/` (verified in `Sources/CumulusTemplates/TemplateTypeName.swift`,
`componentsPrefix`), and the goldens pin the bare `Card` / `Panel` / `Badge`
natively. The aliases are then a redeclaration and go. No framework code
changes; the change is a `git mv`, a golden refresh, a corpus rename, and pin
and doc updates.

**Interpretation flagged.** Acceptance criterion 1 says "no
`ComponentChildren*` / `ComponentNested*` name remains anywhere under
`Tests/`". Read literally that is unsatisfiable: `ComponentChildren` and
`ComponentNested` are the *primary* fixtures' type names (`struct
ComponentChildren: Template` in `component-children/expected.swift`, `struct
ComponentNested: Template` in `component-nested/expected.swift`, and their
render-test call sites `ComponentChildren(posts:)` /
`ComponentNested(post:)` in `CompiledGoldenTests.swift`). Those derive from
`component-children.html` / `component-nested.html` exactly as ADR 0007
says and must stay. The plan reads the criterion as: none of the three
*companion* names `ComponentChildrenCard`, `ComponentNestedPanel`,
`ComponentNestedBadge` remains under `Tests/`. The verification grep in Test
Strategy is written for that reading.

Other discrepancies between the issue body and the code, none blocking:

- The issue cites `GoldenFixture.swift`'s doc comment as if it were one
  site; there are two (`GoldenFixture` type doc, line 32, and `viewPath`,
  line 67). Both switch to the harness self-test example.
- The issue's "Goldens README companion paragraph and table rows" under-
  counts: line 20 ("Its generated type is named from that fixture name
  (`ComponentChildrenCard`)") describes the flat-companion rule with an
  example that will no longer exist in `Goldens/`; lines 98–99 (the
  `component-children` / `component-nested` table rows) name `card.html`,
  `panel.html`, `badge.html` bare; lines 154–158 are the alias paragraph.
  All three sites change; see Files to Touch.
- `docs/plans/issue-7.md` and ADR 0007's **Rejected** paragraph mention the
  old names/aliases historically. Plans are records of what was decided at
  the time and ADRs are never edited after acceptance
  (`docs/adr/README.md`); neither is touched.
- `docs/issues/m0/README.md` already has the `- [ ] #74 …` box (under
  "Follow-ups filed during M0", after `#71`); it needs ticking, not adding.

## Milestone

M0 (PRD §5). The Prose need is the same one that pulled #7 and #47: the
Prose port's views are compiled to Swift types whose names an app developer
types, and the golden corpus is the reference for what codegen emits. The
M0 demo (#27) and the port read `Tests/CumulusTemplatesTests/Goldens/` as
that reference; a corpus whose component goldens are named
`ComponentChildrenCard` and only compile through a test-only alias
misstates the contract ADR 0007 fixed. Removing the last naming glue before
the demo is the "why now".

## ADR Coverage

No new API surface. The naming rule exercised here is ADR 0007
(`components/card.html` → `Card`, invoked as `<Card …>`), already accepted;
the harness rule is #47's, already merged. Nothing in this issue adds or
changes an app-developer-facing type, function, or spelling.

## Files to Touch

Goldens (pure renames via `git mv`, then update mode rewrites three of them):

- `Tests/CumulusTemplatesTests/Goldens/component-children/card.html` →
  `component-children/components/card.html` — the companion template; content unchanged.
- `Tests/CumulusTemplatesTests/Goldens/component-children/card.expected.tokens` →
  `component-children/components/card.expected.tokens` — rename only; no path inside (verified `grep -c component- … == 0`), must be byte-identical.
- `Tests/CumulusTemplatesTests/Goldens/component-children/card.expected.ast` →
  `component-children/components/card.expected.ast` — rename only; byte-identical.
- `Tests/CumulusTemplatesTests/Goldens/component-children/card.expected.swift` →
  `component-children/components/card.expected.swift` — rename + refresh: header comment `from component-children/components/card.html`, `struct Card: Layout`, four `#sourceLocation(file: "component-children/components/card.html", …)` pragmas.
- `Tests/CumulusTemplatesTests/Goldens/component-nested/panel.{html,expected.tokens,expected.ast,expected.swift}` →
  `component-nested/components/panel.*` — same pattern; `expected.swift` becomes `struct Panel: Layout` with eight pragmas re-pathed.
- `Tests/CumulusTemplatesTests/Goldens/component-nested/badge.{html,expected.tokens,expected.ast,expected.swift}` →
  `component-nested/components/badge.*` — same pattern; `expected.swift` becomes `struct Badge: Template` with two pragmas re-pathed.

Compiled corpus (`Tests/CumulusViewTests/CompiledGoldens/`):

- `component-children.card.swift` → `component-children.components.card.swift` — `git mv`, then overwrite with the refreshed golden verbatim (`goldenPath(for:)` maps every dot after the first to `/`, so `component-children.components.card` → `Goldens/component-children/components/card.expected.swift`; no harness change).
- `component-nested.panel.swift` → `component-nested.components.panel.swift` — same.
- `component-nested.badge.swift` → `component-nested.components.badge.swift` — same.
- `Models.swift` — delete lines 37–44: the five-line "Test glue, not a naming decision" doc comment and the three `typealias` lines. `Post`, `User`, `Tag`, `Status` stay. Must land in the same step as the corpus refresh (a bare `struct Card` beside `typealias Card` is a redeclaration; the aliases without their targets are unresolved).

Test pins:

- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — `companionGoldenPath` (line ~104): change the `"component-children.card"` example to `"component-children.components.card"` → `"Goldens/component-children/components/card.expected.swift"`; the `goldenPath(for:)` doc comment (line 70) cites `component-children.card` as the `<fixture>.<stem>` example — reword to `GoldenHarnessFixtures`-free wording (e.g. keep the shape description, drop the concrete flat example, since no flat companion remains in the mirrored set) or cite the dotted form; `componentPropsAreTypedAtTheCallSite` (line 439): `ComponentNestedBadge(label: "x")` → `Badge(label: "x")`. `expectedMirroredCount` stays `25`. `ComponentChildren(posts:)` / `ComponentNested(post:)` call sites stay.
- `Tests/CumulusTemplatesTests/LexerTests.swift` — `LexerFullSyntaxTests` (suite "Lexer full syntax"), test "the component-children component, pinned by ADR 0004" (line 765): `kinds(ofGolden: "component-children/card.html")` → `"component-children/components/card.html"`. The pinned kinds do not change.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — `ParserFullSyntaxTests` (suite "Parser full syntax"), test titled `"component-children/card.html — the component that declares the slot"` (line 1072): retitle to `"component-children/components/card.html — …"` and change `parse(golden: "component-children/card.html")` (line 1074) to the new path. The pinned tree does not change.

Harness doc comments (comments only, no logic):

- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenFixture.swift` — type doc (line 32): the flat-companion example `component-children/card.html` → `GoldenHarnessFixtures/companion/part.html`; `viewPath` doc (line 67): `(component-children/card.html → ComponentChildrenCard)` → `(companion/part.html → CompanionPart)`. Optionally note that every companion in `Goldens/` now sits in a subdirectory and the flat form is exercised only by the harness self-test.
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` — `companionTemplates` doc comment (line 184): `component-children/card.html` → `GoldenHarnessFixtures/companion/part.html`.

Docs:

- `Tests/CumulusTemplatesTests/Goldens/README.md` —
  (a) lines 16–20: the flat-companion paragraph's example becomes the harness self-test `GoldenHarnessFixtures/companion/part.html` (or is stated abstractly), and the sentence "Its generated type is named from that fixture name (`ComponentChildrenCard`)" is reworded to "named from that fixture name (`companion/part` → `CompanionPart`); no companion in this corpus is flat today"; the subdirectory paragraph (lines 21–25) gains `components/` alongside `layouts/`: `component-children/components/card.html` → `Card`.
  (b) table rows 98–99: `card.html` → `components/card.html`, `panel.html` / `badge.html` → `components/panel.html` / `components/badge.html`.
  (c) lines 154–158: replace the "Flat companion types are named from their fixture … `Models.swift` aliases …" paragraph with one sentence: every companion derives its type from its fixture-relative view path (`components/card.html` → `Card`, `layouts/public.html` → `Layouts.Public`, ADR 0007); `CompiledGoldens/Models.swift` declares only the model types and no alias.
- `docs/issues/m0/README.md` — tick `- [ ] #74 …` → `- [x] #74 …` (the box exists; do not add a second).

Not touched, on purpose: `Sources/**`, `Plugins/**`, `Package.swift`
(`CumulusTemplatesTests` already excludes the whole `Goldens` directory, so a
new subdirectory needs no manifest change), `GoldenHarnessFixtures/**`,
`GoldenHarness/GoldenStage.swift`, `GoldenHarness/GoldenRunner.swift`,
`docs/adr/**`, `docs/plans/issue-7.md`, `docs/plans/issue-47.md`.

## Order of Operations

Every step is verifiable on its own; steps 1–2 are the tripwire the issue's
Notes demand ("if the refresh rewrites anything other than the three moved
goldens, stop").

1. **Baseline the stage files before moving anything.** From the worktree
   root, record checksums of the six `.tokens`/`.ast` files and of every
   `expected.swift` in `Goldens/`, into the session scratchpad:
   `shasum -a 256 Tests/CumulusTemplatesTests/Goldens/component-children/card.expected.{tokens,ast} Tests/CumulusTemplatesTests/Goldens/component-nested/{panel,badge}.expected.{tokens,ast} > <scratch>/before-stage.sha`
   and `find Tests/CumulusTemplatesTests/Goldens -name 'expected.swift' | sort | xargs shasum -a 256 > <scratch>/before-primary-swift.sha`.
   Also confirm the baseline gate is green: `swift build --build-tests && swift test --skip-build --filter CumulusTemplatesTests.GoldenTests`.

2. **Move the goldens.** `mkdir` the two `components/` directories, then
   `git mv` all twelve files (four per companion). Run the refresh:
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests`
   (type name, not the suite display name — `--filter "Golden files"`
   matches nothing). Then `git status --porcelain` must show exactly twelve
   `R` (rename) entries and, of those, exactly three with content changes —
   the moved `expected.swift` files (`git diff --stat -M HEAD` shows changes
   only in `component-children/components/card.expected.swift`,
   `component-nested/components/panel.expected.swift`,
   `component-nested/components/badge.expected.swift`). Verify byte-identity
   of the stage files by re-running the `shasum` from step 1 against the
   *new* paths and comparing hashes column-for-column (paths differ, hashes
   must not), and `find … -name 'expected.swift' | sort | xargs shasum -a
   256 | diff - <scratch>/before-primary-swift.sha` must differ only in the
   three moved entries (path and hash) — every primary `expected.swift`
   hash is unchanged. Inspect the three diffs by eye: header comment path,
   struct name, `#sourceLocation(file:)` paths; nothing else. If anything
   else moved, stop — something other than the move changed.

3. **Update the lexer/parser pins.** `LexerTests.swift` line 765,
   `ParserTests.swift` lines 1072/1074. Verify:
   `swift test --filter "CumulusTemplatesTests.(LexerFullSyntaxTests|ParserFullSyntaxTests|GoldenTests)"`
   — green, with the pinned kinds/trees untouched.

4. **Update the harness doc comments.** `GoldenFixture.swift` lines 32 and
   67; `GoldenHarnessTests.swift` line 184. Comments only. Verify
   `swift test --filter CumulusTemplatesTests.GoldenHarnessTests` — green,
   and `companionTemplates` still passes with `companion/part.html` flat.

5. **Compiled corpus, in one step.** `git mv` the three corpus copies to the
   dotted-subdirectory names; `cp` each refreshed golden over its copy
   (`cp Tests/CumulusTemplatesTests/Goldens/component-children/components/card.expected.swift Tests/CumulusViewTests/CompiledGoldens/component-children.components.card.swift`, etc.);
   delete the alias block from `Models.swift`; update `companionGoldenPath`
   and `componentPropsAreTypedAtTheCallSite` in `CompiledGoldenTests.swift`.
   Verify: `swift build --build-tests` (a leftover alias or a missed copy
   fails here as a redeclaration / unresolved identifier) then
   `swift test --skip-build --filter CumulusViewTests` — parity at 25, the
   three component render tests green.

6. **Docs.** Goldens README edits (a)–(c); tick the #74 box in
   `docs/issues/m0/README.md`. Verify by reading; then
   `grep -rn "ComponentChildrenCard\|ComponentNestedPanel\|ComponentNestedBadge\|component-children/card\|component-nested/panel\|component-nested/badge\|component-children\.card\|component-nested\.panel\|component-nested\.badge" Tests/ docs/ --exclude-dir=plans`
   must return nothing.

7. **Gate.** `swift format lint --strict --recursive Sources Tests Plugins`
   (the generated copies carry `// swift-format-ignore-file`, so nothing to
   format), then `bin/check`; state the result in the PR body. Do not run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` — the
   generator did not change.

8. **Linux container build, on the container's native filesystem.** The
   move is a lowercase rename into a new lowercase directory, so macOS's
   case-insensitive filesystem cannot prove anything about it; a
   case-sensitive filesystem can. Do not bind-mount the macOS checkout
   (that keeps the macOS filesystem semantics and, per prior measurement,
   is not a valid Linux run). Commit the branch first, then:

   ```
   docker run --rm -it swift:6.2-noble bash -lc '
     set -e
     git config --global --add safe.directory /src
     git clone --branch issue-74-move-component-companions \
       https://github.com/nwwatson/cumulus.git /src
     cd /src
     swift build --build-tests
     swift test --skip-build --filter "CumulusTemplatesTests|CumulusViewTests"
   '
   ```

   (If the branch is not pushed yet, `docker cp` a `git archive` tarball of
   the commit into a running container and extract it there instead —
   still the container's own filesystem, never a `-v` mount of the
   worktree.) Record the pass/fail and test count in the PR body as the
   implementer's run, as PR #73 did. The full `swift test` is acceptable
   too; the filtered set is what the move can affect (Mongo-backed suites
   skip cleanly either way).

9. **Commit.** Imperative subject, body naming M0, on the existing branch
   `issue-74-move-component-companions`. Stage explicit paths (the
   `.claude/agent-memory` directory is versioned on purpose; do not
   `git add -A` blindly and do not propose gitignoring it).

## Test Strategy

No new tests. Existing suites are the proof, and the diff shape is the
tripwire:

- **`GoldenTests` (suite "Golden files", CumulusTemplatesTests).** Discovers
  `component-children/components/card`, `component-nested/components/panel`,
  `component-nested/components/badge` as nested companions and checks all
  three stages against the moved files. Passing proves the harness rule
  from #47 covers `components/` with no harness change, and that the
  refreshed `expected.swift` files are what the compiler emits for view
  paths `components/card.html` etc. The `.tokens` / `.ast` goldens are
  pinned unchanged — the lexer and parser never see a path.
- **`LexerFullSyntaxTests` / `ParserFullSyntaxTests`.** The hand-pinned
  token kinds and AST for the card component read the golden at the new
  path; the pinned values do not change. Only the path string in each
  test (and the parser test's title) moves. This is not a regression: the
  input file is byte-identical, only its location changed.
- **`GoldenHarnessTests.companionTemplates`.** Unchanged in logic; still
  proves the *flat* companion path via `GoldenHarnessFixtures/companion/part.html`
  (the one flat companion that must stay) and the nested path via
  `companion/layouts/wrapper.html`. Doc comment only.
- **`CompiledGoldenParityTests` (CumulusViewTests).** `mirroredIsDiscovered`
  at `expectedMirroredCount == 25` (three renamed, none added or removed);
  `copyMatchesGolden` byte-equal for all 25, including the three renamed
  copies resolved through `goldenPath(for:)`'s existing dot-to-slash rule;
  `companionGoldenPath` pin updated to the dotted-subdirectory example.
- **`CompiledGoldenRenderTests` (suite "Compiled goldens render").**
  `componentChildrenRenderInsideTheCard`,
  `selfClosingOnASlotDeclaringComponentRendersAnEmptySlot`,
  `nestedComponentsComposeInOrder` compile against the bare `struct Card`,
  `struct Panel`, `struct Badge` with no alias — this is the proof the
  aliases were glue and not a naming decision.
  `componentPropsAreTypedAtTheCallSite` now spells `Badge(label: "x")`.
- **Golden diff shape** (step 2): exactly three `expected.swift` change;
  six `.tokens`/`.ast` are pure renames with identical SHA-256; no primary
  `expected.swift` changes. These goldens change *only* because their view
  path changed, which is the point of the issue — it is a deliberate
  refresh, not a regression.
- **Linux** (step 8): the corpus and both test targets build and pass on a
  case-sensitive filesystem in `swift:6.2-noble`.

No Mongo, no generator, no plugin-side test is affected.

## Non-Goals

- **Do not add a `components/` rule to the harness.** `GoldenFixture.fixtures(in:)`
  already discovers any one-level-down `.html`; `viewPath` already returns
  the fixture-relative path. A `components`-specific branch would be a
  second copy of ADR 0007's rule in test code.
- **Do not move `GoldenHarnessFixtures/companion/part.html`** or add a
  `components/` fixture under `GoldenHarnessFixtures/`. The self-test needs
  one flat companion to keep the `<fixture>/<stem>` naming path pinned.
- **Do not rename the primary fixtures or their types.** `ComponentChildren`
  and `ComponentNested` are correct derivations of their view paths.
- **Do not touch `Sources/`, `Plugins/` or `Package.swift`.** No compiler,
  runtime or plugin change is needed; `exclude: ["Goldens", …]` already
  covers the new subdirectories.
- **Do not edit ADR 0007 or `docs/plans/issue-7.md` / `issue-47.md`** to
  scrub historical mentions of the aliases; ADRs are never edited after
  acceptance and plans are records.
- **Do not "tidy" `Models.swift` further** (e.g. reorder types, rewrite the
  header comment beyond removing the alias block). The header still
  describes the four model types accurately.
- **Do not bump `expectedMirroredCount`** or add a `Layouts`-style
  namespace for components; nothing pulls it.
- **Do not refresh goldens with a broader filter** (`swift test` with
  `CUMULUS_UPDATE_GOLDENS=1` and no filter) — `GoldenTests` is the only
  suite that should run in update mode, and `GoldenHarnessFixtures/` must
  not be touched.
- **Do not fold in #68** (check mode refusing a stage file beside a
  rejected fixture) or any other harness follow-up.

## Risks

- **Redeclaration ordering.** If the alias deletion and the corpus rename
  land in different build states, `swift build --build-tests` fails with
  either "invalid redeclaration of 'Card'" or "cannot find type
  'ComponentChildrenCard'". Step 5 does both at once; the failure mode is
  loud, not silent.
- **`#fileID` uniqueness.** Pragmas now read
  `component-children/components/card.html`; the last path component
  `card.html` (and `panel.html`, `badge.html`) remains unique within the
  `CumulusViewTests` module, so the `#fileID` clash warning #47 documented
  in `GoldenCompiler.compile` does not arise. If a future fixture adds a
  second `components/card.html`, that is the same "pick a fresh name" rule
  the README already states for `layouts/public.html`.
- **Case-insensitive filesystem masks nothing here** — the new directory
  names are lowercase and new, so no case-only rename is involved — but the
  issue's acceptance criterion wants the container proof anyway; step 8
  gives it.
- **Stale scratch `.build` after the move.** SwiftPM does not track the
  goldens (they are excluded), so no stale-artifact risk; `GoldenFixture`
  reads the tree via `#filePath`, and a leftover empty
  `component-children/` file set cannot exist after `git mv`.
- **Update mode silently blessing an unintended change.** Mitigated by the
  step 1/2 checksum tripwire; the memory of #47's identical procedure says
  exactly three files moved there.

## Complexity Assessment

**low** — I agree with `complexity:low`. The harness rule, the type-name
rule, and the corpus path-mapping already exist and were each exercised by
#47 for the `layouts/` case; this issue is twelve `git mv`s, one
`CUMULUS_UPDATE_GOLDENS=1` run with a mechanical "exactly three files"
tripwire, three corpus copies, an eight-line deletion, four one-line pin
edits, and README wording. No framework code, no new test, no ADR. The only
judgement call is the over-broad acceptance criterion 1, resolved above.
