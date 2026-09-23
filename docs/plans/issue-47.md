# Issue #47: Type-name rule for `layouts/`: emit `Layouts.<Name>` per ADR 0004

## Understanding

ADR 0004, PRD §4.2 and ADR 0002 all spell a layout reference as
`@layout(Layouts.Public(title: …))`, but `TemplateTypeName.derive` names
`layouts/public.html` the flat `LayoutsPublic`, so nothing in the framework
makes that spelling resolve. Three places bridge the gap today with the same
three lines of glue — `enum Layouts { typealias Public = LayoutsPublic }` —
and each carries a doc comment saying "delete this when #47 lands":

- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` (aliases `Public`,
  `Inner`, `Outer` to `LayoutBasicLayout`, `LayoutNestedInner`,
  `LayoutNestedOuter`);
- `Sources/CumulusFixtures/Layouts.swift` (`Public = LayoutsPublic`, added by
  #11 under its plan's interpretation (b));
- `Sources/cumulus/AppTemplate/app/Layouts.swift` (`Application =
  LayoutsApplication`, shipped into every `cumulus new` app by #12).

The issue asks for the native mechanism: a `public enum Layouts {}` namespace
in CumulusView, codegen emitting `extension Layouts { struct Public: Layout
{ … } }` for any template under `layouts/`, the three glue files deleted, a
golden and the compiled corpus proving `@layout(Layouts.Public(…))` compiles
against the emitted type, and the naming rule written into an ADR record and
the conventions skill. A comment on the issue (from the #10 plan approval)
widens the ADR's remit by one sentence: the record must also state the
**views-root rule** (a view's path is everything after the first `views`
directory under the target, and that path names the type).

Two things the issue text leaves open, decided here:

1. **Which ADR record.** The issue says "the extends-record #6 recommended".
   That record is now issue #71 (open, `complexity:low`, no PR yet), scoped to
   `@children` placement and reserved prop names. This plan has #47 write its
   **own** extends-record rather than fold into #71's: `docs/adr/README.md`
   says one file per decision, the two decisions share nothing but their
   parent, and two open issues editing one unwritten file would serialise on
   each other. Number it with the next free number at branch time (0007
   today; 0008 if #71 merges first) and cross-reference #71 in the PR body.
2. **Nested paths.** `layouts/admin/base.html` names `Layouts.AdminBase` —
   the same "only the first segment is special, the rest is flat" rule #7
   settled for `components/forms/field.html` → `FormsField`. No
   `Layouts.Admin.Base` nesting: it would need a namespace enum per
   directory, which nothing pulls.

Interpretation flagged: acceptance criterion 2 says "compiles in a golden".
The harness never passes a directory path (companions are named from their
fixture: `layout-basic/layout.html` → `LayoutBasicLayout`), so satisfying it
means teaching the harness one rule — a companion inside a subdirectory of
its fixture is compiled with the fixture-relative view path — and moving the
three layout companions into `layouts/` subdirectories. That is the smallest
change that makes a golden's `expected.swift` show `extension Layouts` and
lets `Models.swift`'s alias go; the alternative (keep the harness, keep the
alias) fails the criterion as written.

## Milestone

**M0** (PRD §5, template compiler). The Prose need is every Prose page:
each ends in a layout (`application.html.erb`, `admin.html.erb`,
`mailer.html.erb` — ADR 0004 "The Prose need"), so the port's first page,
`posts/show.html`, writes `@layout(Layouts.Public(…))` exactly as three
accepted documents spell it and must compile without an app-side alias. The
issue blocks #10's "real app paths compile" and is the last M0 item on the
ledger besides the demo script.

## ADR Coverage

- **The app-facing spelling `Layouts.<Name>` is already decided** — ADR 0004
  ("Generated Swift": `var layout = Layouts.Public(title: post.title)`;
  its template example `@layout(Layouts.Public(title: post.title))`), PRD
  §4.2 ("Layouts are declared: `@layout(Layouts.Public(title: post.title))`"),
  and ADR 0002's `@layout(…)` call side. This issue makes an accepted
  spelling true; it introduces no syntax.
- **`public enum Layouts {}` in CumulusView** is the mechanism behind that
  spelling — a case-less namespace enum an app developer never writes
  except as the `Layouts.` prefix ADR 0004 already shows. It is the exact
  shape the issue's "Proposed shape" names and the #7 plan's recommendation
  spelled out ("`public enum Layouts {}` in CumulusView + `extension Layouts
  { struct … }` emission"). It adds no signature a developer calls. By the
  precedent set at the #5/#6/#7/#10 gates (no `/design-api` for a record
  that documents a rule the compiler enforces and adds no syntax, type an
  app instantiates, or signature), **no `/design-api` run is needed**; the
  issue was filed without `needs-adr` on that basis. Flagged here so the
  maintainer can disagree at the gate.
- **Not yet recorded anywhere accepted, and recorded by this issue:** the
  rule itself. Write `docs/adr/000N-type-names-from-view-paths.md`, status
  line `**Status:** accepted · <date> · extends 0004 (does not supersede
  it)`, in ADR 0005's form. Its content, which the implementer transcribes
  (the substance is decided here; the prose is theirs):
  1. **Views root.** A template's view path is everything after the first
     `views` directory beneath the target directory
     (`app/views/posts/show.html` → `posts/show.html`); the plugin errors on
     an `.html` with no `views` ancestor. (From the #10 plan and its comment
     on this issue.)
  2. **Flat rule.** The view path minus `.html`, split on `/ - _ .` and
     whitespace, each piece capitalised and concatenated, characters outside
     `[A-Za-z0-9_]` dropped, digit-leading names prefixed `_`
     (`posts/show.html` → `PostsShow`, `admin/posts/index.html` →
     `AdminPostsIndex`). Nothing nameable is a compiler error.
  3. **`components/`.** A leading `components/` segment is dropped and the
     rest is flat: `components/card.html` → `Card`, invoked `<Card …>`;
     `components/forms/field.html` → `FormsField`. (Decided by #7; recorded
     here.)
  4. **`layouts/`.** A leading `layouts/` segment names the rest of the path
     flat *inside the `Layouts` namespace*: `layouts/public.html` →
     `Layouts.Public`, `layouts/admin/base.html` → `Layouts.AdminBase`.
     `Layouts` is a case-less `public enum` in CumulusView; codegen emits
     `extension Layouts { struct Public: Layout { … } }`. Why a namespace
     for layouts and not components: a component is invoked by a bare
     capitalised tag (ADR 0002), so its type must be bare; a layout is named
     in Swift (`@layout(…)`), where `Layouts.` reads as Rails's
     `layout "public"` does and autocompletes the set.
  5. **Only the first segment, only that spelling.** `admin/layouts/x.html`
     → `AdminLayoutsX`; `layouts.html` → `Layouts` (a flat type in the app
     module; the app's own `Layouts` then shadows CumulusView's and the
     emitted extensions attach to it — verified to compile, harmless, and
     pointless, so the record says "don't"); `components/layouts/x.html` →
     `LayoutsX`; `layouts/components/x.html` → `Layouts.ComponentsX`. The
     match is on the string `layouts/` exactly, so a `Layouts/` directory on
     a case-insensitive macOS filesystem still names the flat
     `LayoutsPublic` — the rule is the same on both platforms; only the
     filesystem's tolerance differs.
  6. **Access.** Generated structs are `internal` (the #4 decision), nested
     or not; a test target reaches `Layouts.Public` through `@testable
     import`, as it reaches `PostsShow`. Two modules extending `Layouts` with
     the same nested name do not collide (verified: each module sees its
     own internal member).
  7. **Rejected:** the app-side `enum Layouts { typealias … }` glue this
     issue deletes (a naming decision hidden in three copies);
     `@layout("public")` string lookup (stringly-typed, against CLAUDE.md);
     a namespace per directory (`Layouts.Admin.Base` — an enum per
     directory that nothing pulls); a `Pages`/`Views` namespace for
     everything else (PRD §4.3 spells `render(PostsShow(…))` bare).
  8. **Consequences.** CumulusView gains `Layouts`; `TemplateTypeName`
     carries a namespace; codegen gains the extension wrapper; the golden
     harness compiles subdirectory companions by their fixture-relative
     path; the three glue files are gone. Cite the pins:
     `TemplateTypeNameTests`, `Goldens/layout-basic/layouts/public.expected.swift`,
     `CompiledGoldenTests`, `FixtureTemplateTests`.

## Files to Touch

Framework:

- `Sources/CumulusView/Layouts.swift` — new: `public enum Layouts {}` with a
  `///` doc naming the Rails analogue (`layout "public"` / `app/views/layouts`)
  and stating that codegen extends it and an app never adds cases.
- `Sources/CumulusTemplates/TemplateTypeName.swift` — `TemplateTypeName`
  becomes a `public struct` (`namespace: String?`, `name: String`, computed
  `qualified`), `derive(fromViewPath:)` returns it, a leading `layouts/`
  segment sets `namespace = "Layouts"`; doc comment rewritten to state the
  full rule (views root, flat, `components/`, `layouts/`, first-segment-only,
  exact spelling) and to drop the "until the follow-up" sentence.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — `typeName` becomes a
  `TemplateTypeName`; `run()` wraps the struct in `extension <namespace> {
  … }` when a namespace is present (body indented one level, `#sourceLocation`
  lines left at column 0); "Layouts and slots" doc section gains the
  extension sentence.
- `Sources/CumulusTemplates/TemplateCompiler.swift` — passes the derived
  `TemplateTypeName` through instead of a `String`; doc comment on `path`
  updated.
- `Sources/CumulusTemplates/PragmaFileName.swift` — one doc sentence: the
  dotted pragma is as injective as the flat rule; `layouts/public.html` and a
  root-level `layouts.public.html` now differ in type (`Layouts.Public` vs
  `LayoutsPublic`) but share a pragma name, which is a `#fileID` warning, not
  an error.

Glue deleted (the delete list every glue file's comment promised):

- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — remove the
  `enum Layouts { … }` block and its comment; keep `Card`/`Panel`/`Badge`.
- `Sources/CumulusFixtures/Layouts.swift` — delete.
- `Sources/cumulus/AppTemplate/app/Layouts.swift` — delete.
- `Sources/CumulusFixtures/README.md` — "compiled to `LayoutsPublic`" →
  "compiled to `Layouts.Public`".

Golden harness and corpus:

- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenFixture.swift` —
  `fixtures(in:)` also discovers `.html` files one directory level below the
  fixture directory as companions named `<fixture>/<dir>/<stem>`, with
  `inputFileName = "<dir>/<stem>.html"` and `expectationPrefix =
  "<dir>/<stem>."` (so expectations sit beside the companion and `PENDING`
  stays shared); new `viewPath` property — `"<dir>/<stem>.html"` for a
  subdirectory companion, `"\(name).html"` otherwise; doc comment updated.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` —
  `GoldenCompiler.compile` passes `path: fixture.viewPath` and keeps
  `pragmaFile:`/`diagnosticsFile:` at `path(of:)` (`<fixture>/<dir>/<stem>.html`,
  unique per module); doc comment updated.
- `Tests/CumulusTemplatesTests/Goldens/layout-basic/` — `git mv layout.html
  layouts/public.html` and its three `layout.expected.*` files to
  `layouts/public.expected.*`; regenerate `layouts/public.expected.swift`.
- `Tests/CumulusTemplatesTests/Goldens/layout-nested/` — `git mv inner.*` and
  `outer.*` to `layouts/inner.*`, `layouts/outer.*`; regenerate both
  `expected.swift`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — companion paragraph
  (lines ~16–21) states the subdirectory rule and the new names; fixture
  table rows for `layout-basic` / `layout-nested` name the moved companions;
  the "companion types are named from their fixture" paragraph (~147) says
  that is now true only for flat companions, and that `layouts/` companions
  derive `Layouts.<Name>` natively.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/companion/layouts/wrapper.html`
  and `wrapper.expected.swift` — new harness self-test fixture pinning
  `extension Layouts {` from a subdirectory companion.
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` —
  `companionTemplates` extended for `companion/layouts/wrapper`; doc comment
  path updated.
- `Tests/CumulusTemplatesTests/LexerTests.swift` (~724) and
  `Tests/CumulusTemplatesTests/ParserTests.swift` (~1026–1028) — golden path
  `layout-basic/layout.html` → `layout-basic/layouts/public.html`.

Compiled corpus:

- `Tests/CumulusViewTests/CompiledGoldens/layout-basic.layout.swift` → renamed
  `layout-basic.layouts.public.swift`, contents replaced verbatim from the
  regenerated golden; likewise `layout-nested.inner.swift` →
  `layout-nested.layouts.inner.swift`, `layout-nested.outer.swift` →
  `layout-nested.layouts.outer.swift`.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — `goldenPath(for:)`
  maps every dot after the first to `/` (`layout-basic.layouts.public` →
  `Goldens/layout-basic/layouts/public.expected.swift`); the test pinning
  `goldenPath` gains that example; `layoutRendersBareWithAnEmptySlot`
  constructs `Layouts.Public(title:)`. `expectedMirroredCount` stays 25.

Unit and integration tests:

- `Tests/CumulusTemplatesTests/CodegenTests.swift` — `TemplateTypeNameTests`
  compares `.qualified`; `("layouts/public.html", "LayoutsPublic")` leaves the
  flat table; new parameterised case for the `layouts/` rule; every
  `TemplateCodegen(… typeName: "X" …)` becomes `TemplateTypeName(name: "X")`
  (mechanical); one new codegen test for the wrapper shape and one that a
  namespace-less name emits byte-identical output.
- `Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift` —
  `printsWarningsAndStillSucceeds` (already runs the tool on
  `layouts/public.html`) additionally expects the written file to contain
  `extension Layouts {` — the one end-to-end proof through the tool binary.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — new test:
  `Layouts.Public(title:)` is reachable and renders, the first proof of the
  rule under the real views-root path (mirrors
  `componentIsReachableByItsBareName`).
- `Tests/CumulusCLITests/NewCommandTests.swift` — remove `app/Layouts.swift`
  from `generatedTree`.

Docs:

- `docs/adr/000N-type-names-from-view-paths.md` — new record (content in ADR
  Coverage).
- `.claude/skills/cumulus-conventions/SKILL.md` — the type-name bullet
  (~line 99–106): replace "`layouts/` is not (yet)" with the `Layouts.<Name>`
  rule and nested example; point at the new record.
- `docs/issues/m0/README.md` — tick #47.

## Order of Operations

1. **`Layouts` namespace.** Add `Sources/CumulusView/Layouts.swift`. Build
   `CumulusView`. Independently verifiable: `swift build --target CumulusView`.
2. **`TemplateTypeName` as a value.** Convert to a struct, add the
   `layouts/` prefix rule, update `TemplateCompiler` and `TemplateCodegen`'s
   init to take it, update `CodegenTests` call sites, add the new
   `TemplateTypeNameTests` cases. At this step codegen still emits a flat
   struct named `typeName.name` — run `swift test --filter
   CumulusTemplatesTests` and confirm every golden is byte-identical (the
   harness passes no directory path, so nothing should move; a moved golden
   here is a bug).
3. **Extension wrapper in codegen.** Implement the wrap in `run()` — after the
   walk, when `typeName.namespace` is non-nil: prepend `extension
   \(namespace) {`, indent every non-empty line that does not begin with
   `#sourceLocation` by four spaces, append `}`. Add the two codegen unit
   tests. Goldens still unchanged (no fixture derives a namespace yet).
   Shape to match, verified with `swiftc -c -strict-concurrency=complete`
   against a stub runtime on 2026-09-22 (compiles, no `#fileID` warning, a
   bad prop type reports `layouts.public.html:1`):

   ```swift
   extension Layouts {
       struct Public: Layout {
   #sourceLocation(file: "layouts.public.html", line: 1)
           let title: String
   #sourceLocation(file: "layouts.public.html", line: 1)
           var children: Slot = .empty
   #sourceLocation()

           func render(into buffer: inout HTMLBuffer, context: RenderContext) {
               …
           }
       }
   }
   ```
4. **Harness: subdirectory companions.** `GoldenFixture.fixtures(in:)`,
   `viewPath`, `GoldenCompiler.compile`. Add the
   `GoldenHarnessFixtures/companion/layouts/wrapper.{html,expected.swift}`
   self-test fixture (hand-write `expected.swift` or bless it by calling
   `GoldenRunner.update` on a scratch `GoldenFixture` — `GoldenTests` never
   iterates `GoldenHarnessFixtures/`) and extend `companionTemplates`.
   Verify: `swift test --filter GoldenHarnessTests`.
5. **Move the layout companions.** `git mv` the `layout-basic` and
   `layout-nested` companions and their expectations into `layouts/`. Run
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter
   CumulusTemplatesTests.GoldenTests`, then `git status --porcelain`: exactly
   three `expected.swift` files change (the moved companions — header
   comment, pragma path, wrapper). `expected.tokens`/`expected.ast` contain
   no path and must not change. Update `LexerTests`/`ParserTests` golden
   paths and the Goldens README.
6. **Compiled corpus.** Rename and refresh the three copies, delete the
   `Layouts` block in `Models.swift`, update `goldenPath(for:)` and the two
   tests. `swift test --filter CumulusViewTests` — the parity test proves
   byte-equality with the goldens and `pageRendersInsideItsLayout` /
   `threeFileNestedLayoutsWrapInOrder` / `nestedLayoutsWrapInOrder`
   (`template-header` also resolves `Layouts.Public`) prove it renders.
7. **Fixtures and the app template.** Delete the two glue files, fix the
   fixtures README, add the `FixtureTemplateTests` case, remove the tree
   entry in `NewCommandTests`, extend the tool test. `swift test --filter
   CumulusFixturesTests`, then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` (the generator changed).
8. **Docs.** Write the ADR record, update the skill bullet, tick the ledger.
9. **Gate.** `bin/check`; state the result in the PR body. Probe Linux in a
   `swift:6.2-noble` container: the moved goldens are lowercase and the rule
   is a string match, but the container run is what proves the corpus moves
   cleanly on a case-sensitive filesystem.

## Test Strategy

- **`TemplateTypeNameTests` (CumulusTemplatesTests, Swift Testing,
  parameterised).** New case "a leading layouts/ directory names the type
  inside Layouts": `layouts/public.html` → `Layouts.Public`;
  `layouts/admin/base.html` → `Layouts.AdminBase`; `layouts/comment_row.html`
  → `Layouts.CommentRow`; `admin/layouts/x.html` → `AdminLayoutsX`;
  `layouts.html` → `Layouts`; `Layouts/public.html` → `LayoutsPublic`;
  `components/layouts/x.html` → `LayoutsX`; `layouts/components/x.html` →
  `Layouts.ComponentsX`; `layouts/.html` throws `unnameablePath`. The
  existing flat table drops its `layouts/public.html` row (it now belongs to
  the new case) — not a regression, the expectation moved with the rule.
- **Codegen unit tests (`CodegenTests`).** A `TemplateTypeName(namespace:
  "Layouts", name: "Public")` emits the wrapper above, pragmas at column 0;
  a namespace-less name emits exactly what it did before (pin against a
  literal, so a stray indent cannot slip into the flat path).
- **Goldens.** `layout-basic/layouts/public.expected.swift`,
  `layout-nested/layouts/{inner,outer}.expected.swift` are the pinned
  emission — the "compiles in a golden" criterion. These three are the
  *only* goldens that change, and only because their companion moved; every
  primary `expected.swift` (which merely passes `Layouts.Public(…)` through)
  is byte-identical. If update mode rewrites anything else, stop: step 2 or
  3 leaked.
- **Harness self-test (`GoldenHarnessTests.companionTemplates`).** Discovery
  of `companion/layouts/wrapper`, its expectation file names, and a clean
  `check`.
- **Compiled corpus (`CompiledGoldenParityTests`, CumulusViewTests).** The
  three renamed copies are byte-equal to their goldens and the layout render
  tests pass with `Models.swift` no longer declaring `Layouts` — the "compiled
  corpus … typealias goes away" criterion. `goldenPath(for:)` pin gains the
  dotted-subdirectory example.
- **`FixtureTemplateTests` (real plugin, real views root).**
  `Layouts.Public(title: "t").renderedHTML()` contains `<title>t</title>`
  with `Sources/CumulusFixtures/Layouts.swift` deleted. No Mongo needed.
- **`TemplateCompilerToolTests.printsWarningsAndStillSucceeds`.** The tool's
  output for view path `layouts/public.html` contains `extension Layouts {`.
- **Generator (`CumulusCLITests`, `CUMULUS_GENERATOR_BUILD=1`).** The
  generated app builds and its `AppTests` pass with `app/Layouts.swift` gone
  and `home.html` still writing `@layout(Layouts.Application(…))`. Generate-
  then-build, per CLAUDE.md.
- **`SourceLocationTests`** need no change: the `#fileID`/pragma claims were
  re-probed for the extension shape (no warning under `-c`, diagnostic maps
  to the template line) and the compiled corpus is the standing proof.

## Non-Goals

- **Do not move the component companions** (`component-children/card.html`,
  `component-nested/{panel,badge}.html`) into `components/` subdirectories or
  delete the `Card`/`Panel`/`Badge` aliases in `Models.swift`. The harness
  rule built here makes that a pure file move plus a refresh of three
  goldens and the `LexerFullSyntax`/`ParserFullSyntax` pins for
  `component-children/card.html`; file it as a follow-up ("goldens: move
  component companions under components/ and drop the Models.swift aliases")
  rather than widening this PR. **Amendment 1 (below) specifies that
  follow-up: title, body, labels, and the ledger box the implementer adds.**
- **Do not fold the record into #71's**, and do not write #71's content
  (`@children` placement, reserved names) here. Cross-reference only.
- **No `Components.` or `Pages.` namespace**, no per-directory nesting
  (`Layouts.Admin.Base`), no configurable namespace name. One namespace,
  one enum.
- **Do not refuse `layouts.html` or `Layouts/…`.** Both compile (the former
  shadows the namespace with a flat type, verified); the record documents
  them as "don't" and the compiler stays silent. A refusal needs an issue.
- **Do not change generated-struct visibility** (`internal` stays — #4's
  decision); do not make `Layouts.Public` `public` because it is nested.
- **Do not touch the plugin's view-path code** (`Plugin.swift`): it computes
  output paths from the view path, not the type name, and its one-sentence
  restatement of the views-root rule is still true.
- **Do not add `views/layouts/admin/…` to `CumulusFixtures`** to exercise
  nested paths — the fixture growth rule forbids it; the unit test covers
  nesting.
- **Do not rewrite `run()`'s hard-coded indentation** into a base-indent
  parameter threaded through every `emit` — the post-pass is smaller and
  leaves the flat path byte-identical.
- **Do not edit `docs/plans/issue-12.md`'s generated-tree table** or any
  other historical plan; plans are records.

## Risks

- **Nine files under three targets plus three doc surfaces:** the change is
  wide, not deep. The ordering above keeps every step green, and step 5's
  "exactly three goldens moved" check is the tripwire for a leaked codegen
  change.
- **Golden harness check-mode asymmetry.** After `git mv`, stale copies of
  the *old* companion expectations must not remain in the fixture directory
  (a leftover `layout.expected.swift` beside `layout.html`'s absence would be
  reported as an orphan only if something reads it — nothing does, so it
  would silently rot). Use `git mv`, then `git status` to confirm the old
  names are gone.
- **`TemplateCodegen.init` signature change** is source-breaking for any
  out-of-package caller; the only callers are `TemplateCompiler` and
  `CodegenTests` (grepped). No ADR needed — the driver's inputs were
  classified as build-system internals by the #8 plan.
- **Name collision in the compiled corpus.** All companions compile into one
  test module, so two fixtures with `layouts/public.html` would redeclare
  `Layouts.Public`. Today only `layout-basic` has it (`template-header`
  reuses it deliberately). Say so in the Goldens README so the next fixture
  author picks a fresh name.
- **`#fileID` uniqueness.** The pragma path for a moved companion is
  `layout-basic/layouts/public.html`; its last component `public.html` is
  unique in the corpus today. The PragmaFileName doc-note covers the general
  case.
- **`#71` numbering race.** If #71's PR lands first, this record is 0008.
  Check `ls docs/adr` when branching and again before merge.
- **Generator run time.** `CUMULUS_GENERATOR_BUILD=1` is ~3 minutes; do not
  skip it — the deleted `app/Layouts.swift` is exactly the thing it proves.

## Complexity Assessment

**medium** — agree with the label. The framework change is small and fully
probed (one enum, one prefix rule, a ten-line wrapper), but the acceptance
criteria drag in a harness rule, three moved goldens, a renamed compiled
corpus, two deleted glue files in two other targets, a generator re-test and
an ADR record, so the work is breadth and sequencing rather than difficulty.

## Amendment 1 — review of PR #73 (2026-09-22)

The review (https://github.com/nwwatson/cumulus/pull/73#issuecomment-5787796576)
found no blocking issues. It raised one should-fix and two nits, all docs.
This amendment specifies them; nothing in the sections above changes.

### A. The follow-up the Non-Goals promised

The Non-Goals bullet told the implementer to file a follow-up and it was
never filed; CLAUDE.md requires a ledger box for any follow-up filed against
the milestone. The orchestrator files the issue from the body written at the
scratchpad path `followup-issue-body.md` (the planner's session scratchpad;
the orchestrator has it). The implementer then substitutes the real number
for `#<followup>` below.

- **Title:** `Goldens: move component companions under components/ and drop the Models.swift aliases`
- **Body sections:** `## Milestone & why now` (M0 — #47 built the
  subdirectory-companion harness rule; the three component companions and
  the `Card`/`Panel`/`Badge` aliases in
  `Tests/CumulusViewTests/CompiledGoldens/Models.swift` are the last naming
  glue in the repo), `## Proposed shape` (`git mv` the three companions to
  `component-children/components/card.*` and
  `component-nested/components/{panel,badge}.*`; refresh exactly three
  `expected.swift`; rename the three corpus copies to the dotted form
  `component-children.components.card.swift` etc.; delete the alias block;
  update the `LexerTests`/`ParserTests`/`CompiledGoldenTests` pins and the
  Goldens README; `expectedMirroredCount` stays 25; no framework code),
  `## Acceptance Criteria` (five boxes: files moved and goldens declare the
  bare names; `Models.swift` holds only the model types with parity still
  green at 25; the golden diff is exactly three `expected.swift` plus pure
  renames with `.tokens`/`.ast` byte-identical; pins and README name the new
  paths; `bin/check` passes plus one Linux container build), `## Blocked By`
  (#47, merged in PR #73), `## Notes` (leave
  `GoldenHarnessFixtures/companion/part.html` flat — the harness self-test
  needs one flat companion; add no harness rule).
- **Labels:** `area:templates`, `kind:chore`, `complexity:low` — a file move
  and a golden refresh over a harness rule that already exists; no compiler,
  runtime or generator code changes, and the tripwire ("exactly three
  goldens change") is mechanical.

### B. Files to touch

- `docs/issues/m0/README.md` — two edits:
  1. Under "### Follow-ups filed during M0", after the `#71` line, add:
     `- [ ] #<followup> — Goldens: move component companions under components/ and drop the Models.swift aliases (from #47; the last naming glue)`
  2. The `#11` entry (lines 103–107): replace
     `the layout uses a \`Layouts.swift\` glue file bridging \`LayoutsPublic\` to \`Layouts.Public\` until #47 lands, per the #11 plan's interpretation (b)`
     with
     `the layout originally used a \`Layouts.swift\` glue file bridging \`LayoutsPublic\` to \`Layouts.Public\` per the #11 plan's interpretation (b); #47 removed it`.
     Re-wrap the bullet so no line exceeds the file's existing width.
- `docs/adr/0007-type-names-from-view-paths.md` — the **Access** paragraph.
  The record is new on this PR (not yet on `master`), so editing it here
  does not violate `docs/adr/README.md`'s "never edited after acceptance".
  Replace the last sentence
  `Two modules that each extend \`Layouts\` with the same nested name do not collide, because each module sees its own internal member.`
  with
  `Two modules that each extend \`Layouts\` with the same nested name do not collide, because each module sees its own internal member. (A single module that imports both — for instance a test target that \`@testable import\`s two such modules — would find \`Layouts.<Name>\` ambiguous at the use site; no target in this repo does that, and an app has one views root, so the case does not arise in practice.)`
- `docs/plans/issue-47.md` — this amendment (already written).

No other file changes. The review's third nit (the PR body presenting the
implementer's Linux run as a gate result) is a PR-body edit the orchestrator
makes, not a repo change.

### C. Order of operations

1. Orchestrator files the follow-up issue from the scratchpad body with the
   title and labels in §A; note its number.
2. Implementer edits `docs/issues/m0/README.md`: add the box with the real
   number; reword the #11 entry.
3. Implementer edits ADR 0007's Access paragraph as in §B.
4. Implementer amends the PR #73 body: cite the follow-up number, and state
   that the Linux figure (441 tests) was the implementer's run, not the
   orchestrator's gate.
5. `bin/check`; state the result in the PR body. Commit on the existing
   branch (`issue-47-layouts-type-name-rule`), message body naming M0.

### D. Test strategy

Docs-only; no test or golden changes. `bin/check` still runs the full
format-lint → build → test gate and must pass — the ADR and ledger are not
read by any test, so a green gate proves only that nothing else was touched.
Verify by eye that `git diff --stat` for the amendment commit lists exactly
`docs/issues/m0/README.md`, `docs/adr/0007-type-names-from-view-paths.md`
and `docs/plans/issue-47.md`. Do not re-run
`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`: the
generator did not change in this commit.

### E. Non-Goals of the amendment

- Do not do the follow-up's work here (no file moves, no alias deletion).
- Do not edit `docs/adr/README.md` or add a "records may be edited before
  merge" rule; the README's rule is about accepted-on-`master` records.
- Do not renumber or restructure the ledger; append one box, reword one.
