# Issue #170: Gap: template plugin output names collide for same-basename views (show.html/index.html in different dirs)

## Understanding

`Plugins/CumulusTemplatePlugin/plugin.swift` writes each template's
generated Swift to `<pluginWorkDir>/Generated/<viewPath minus .html>.swift`,
mirroring the views tree (`Generated/authors/show.swift`,
`Generated/categories/show.swift`). SwiftPM compiles every output of a
build-tool plugin into the target's one module and requires every source
of a module to have a unique *basename* (it derives `show.swift.o` from
it). Two views with the same file name in different directories — the
normal shape of any Rails-style app — therefore fail the build before the
compiler ever runs.

Confirmed by reading the plugin and by a minimal SwiftPM probe (a scratch
package with a build-tool plugin emitting `Generated/a/show.swift` and
`Generated/b/show.swift` into one target, Swift 6.4, 2026-11-04):

- `swift build` (swiftbuild): `error: filename "show.swift" used twice: …/Generated/a/show.swift and …/Generated/b/show.swift`
- `swift build --build-system native` (what the `swift:6.2-noble`
  container uses): `error: couldn't build …/App.build/show.swift.o because of multiple producers`

The #10 plan's "mirrors the directory shape, unique by construction"
(`docs/plans/issue-10.md` step 4) was wrong about SwiftPM, and nothing
caught it because `CumulusFixtures` and the `cumulus new` app template each
have exactly one `show`/`home`/`greeting`. #124 (one `show.html`, one
`index.html`) still fit; #125 is the first target with two.

The fix is in the plugin only: give each view a generated file name that is
unique whenever its type name is unique. The compiler, codegen, the type-name
rule (ADR 0007), the pragma name (`PragmaFileName`, `#fileID`) and every
golden are untouched.

### Decision: the generated file is named for the type it declares

`Generated/<TemplateTypeName.qualified>.swift` — `posts/show.html` →
`Generated/PostsShow.swift`, `components/card.html` → `Generated/Card.swift`,
`layouts/public.html` → `Generated/Layouts.Public.swift`.

Three schemes were weighed; all three were built in the probe under both
build systems:

| scheme | `authors/show.html` | collision-free? | verdict |
|---|---|---|---|
| nested path (today) | `authors/show.swift` | no — SwiftPM basename rule | the bug |
| dotted / underscored view path (`PragmaFileName`'s rule) | `authors.show.swift` / `authors_show.swift` | as injective as the type name, except `layouts/public.html` (`Layouts.Public`) vs a root-level `layouts.public.html` (`LayoutsPublic`), which are distinct types sharing one file name | **rejected**: a root-level `main.html` view emits `main.swift`, and under the **native** build system a plugin-emitted `main.swift` in an executable target (every `cumulus new` App) is treated as top-level code — `error: 'main' attribute cannot be used in a module that contains top-level code` (probed; swiftbuild passes, native fails, i.e. it fails on Linux only). Also a `.swift` file named like a view path is not what a Swift developer reading a build log expects to find |
| qualified type name | `AuthorsShow.swift` | **exactly** as injective as the type name: two views collide on file name if and only if they collide on type name, which swiftc already reports as a redeclaration | **chosen**. `Main.swift` builds under both systems (probed). The underscore ambiguity the issue asks about (`a/b_c.html` vs `a_b/c.html`) exists for every scheme but is the same ambiguity ADR 0007's flat rule already has (both are `ABC`), so it is never a *new* failure |

Deterministic: a pure function of the view path, no counters or hashes, so
the output path is stable across builds (incrementality keeps working: one
template → one unchanging output path). Nothing observable changes except
the on-disk name: the type name is the same seam (`TemplateTypeName.derive`),
and `#fileID` inside a template comes from `#sourceLocation(file:)` pragmas
(`posts.show.html`), not from the file name. (Code *outside* the pragma
regions — the struct header — now has `#fileID` `App/PostsShow.swift`
instead of `App/show.swift`; nothing pins or documents that string.)

Cost: the plugin cannot import `CumulusTemplates`, so it restates
`TemplateTypeName.derive` (~20 lines) the way it already restates the
views-root sentence. That duplication is accepted and documented in both
places (see Non-Goals for the self-checking alternative that was rejected).

Nothing in the repo or its consumers depends on the `Generated/<path>.swift`
layout: grep of `Sources`, `Tests`, `Plugins`, `docs/adr`, `docs/PRD.md`,
`Package.swift`, the `cumulus new` app template and the conventions skill
finds the old layout only in the historical `docs/plans/issue-10.md`.
`TemplateCompilerToolTests` already passes outputs named `PostsShow.swift`.

## Milestone

M1 (PRD §5): the Prose public site. Pulled by #125 (authors / categories /
tags / pages port), whose `app/views/{authors,categories,tags,pages,posts}/
show.html` and `{authors,categories,…}/index.html` cannot build today. The
gap is framework-side (CLAUDE.md: a port that reveals a gap fixes the
framework, never renames app views to dodge it).

## ADR Coverage

**No new app-developer-facing API.** An app opts a target into the plugin
with the same one `plugins:` line; the view path → type name mapping (ADR
0007) is unchanged; nothing a developer types changes. **Not a `needs-adr`
stop.**

The issue asks that the output-name rule be "documented in ADR 0007 or
0014". Per `docs/adr/README.md` accepted records are never edited, so the
note is a **new record, `docs/adr/0020-generated-file-named-for-its-type.md`,
status `accepted · <date> · extends 0007 (does not supersede it)`** — the
same shape as 0014→0009 and 0019→0013. **ADR 0007 is the right parent**: it
owns "what a view path becomes" and this is the second thing a view path
becomes. ADR 0014 (`@slot` reads the shadowing local) is unrelated — the
issue's "or 0014" is a mis-cite, not an option. The record is short: the
rule, the SwiftPM constraint that forces it, the `main.swift` reason for
rejecting the dotted spelling, the exact-injectivity sentence, what does
not change (type names, pragmas, goldens), and the pin.

## Files to Touch

- `Plugins/CumulusTemplatePlugin/plugin.swift` — replace the output path
  expression (`String(viewPath.dropLast(".html".count)) + ".swift"`) with
  `Generated/<fileName(forViewPath:)>.swift`; add
  `private static func fileName(forViewPath:) -> String?` restating ADR
  0007's rule (drop `.html`; a leading `components/` is dropped, a leading
  `layouts/` is dropped and prefixes `Layouts.`; split on `/`, `-`, `_`,
  `.`, whitespace; keep `[A-Za-z0-9_]`; capitalise first char of each
  piece; concatenate; digit-leading gains `_`); `nil` when nothing nameable
  remains → `Diagnostics.error` and `continue`, exactly like the
  no-`views`-ancestor branch. Doc comment: why (SwiftPM unique basenames,
  ADR 0020) and that it restates `TemplateTypeName.derive`.
- `Sources/CumulusTemplates/TemplateTypeName.swift` — doc comment only:
  the "`CumulusTemplatePlugin` restates this one sentence" line becomes
  "restates the views-root sentence *and this derivation*, because the
  generated file is named `<qualified>.swift` (ADR 0020) and plugins cannot
  import this module". Keeps the "lives here alone" promise honest.
- `docs/adr/0020-generated-file-named-for-its-type.md` — new, extends 0007
  (content above).
- `Sources/CumulusFixtures/views/notes/show.html` — new: `@template(note: Note)` + one `<p>{ note.title }</p>`; compiles to `NotesShow`.
- `Sources/CumulusFixtures/views/authors/show.html` — new: `@template(author: Author)` + `<p>{ author.name }</p>`; `AuthorsShow`. The second `show.html` is the whole point.
- `Sources/CumulusFixtures/views/notes/index.html` — new: `@template(notes: [Note])` + a `@for` `<li>`; `NotesIndex`.
- `Sources/CumulusFixtures/views/authors/index.html` — new: `@template(authors: [Author])`; `AuthorsIndex`. The second `index.html` (the issue's "index.html likewise").
- `Sources/CumulusFixtures/README.md` — inventory: "One page" becomes the
  page plus the two same-basename pairs, naming the subsystem (plugin
  output naming, #170, ADR 0020) per the growth rule.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — new case
  rendering `NotesShow`, `AuthorsShow`, `NotesIndex`, `AuthorsIndex`.
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence in "How
  templates get compiled": the generated file is `<TypeName>.swift` in the
  plugin's work directory (ADR 0020).
- `docs/issues/m1/README.md` — add the #170 box under the "Filed" list
  where #165/#166/#168 sit and tick it. (It exists only on the uncommitted
  #125 branch, not on `master`; the #125 rebase takes a one-line conflict.)

Not touched: `Sources/cumulus-template-compiler/TemplateCompilerTool.swift`
(it writes wherever the plugin says), `PragmaFileName`, codegen, every
golden, `TemplateCompilerToolTests`, `PragmaFileNameTests`, `Package.swift`,
the `cumulus new` app template (its three views have unique basenames and
the generated app inherits the fix through the plugin).

## Order of Operations

1. **Branch from `origin/master`** (`git fetch` first; `f8ec25b` at planning).
2. **Reproduce in-repo first.** Add the four fixture templates (and the
   `FixtureTemplateTests` case, which will not compile yet). `swift build`
   must fail with `filename "show.swift" used twice` (swiftbuild) and
   `swift build --build-system native` with `multiple producers`. Paste the
   first line of each into the PR body — this is the "fails before the
   fix" evidence.
3. **Plugin fix.** `fileName(forViewPath:)` + the output path change +
   doc comment. `swift build` and `swift build --build-system native` go
   green; `swift build -v 2>&1 | grep 'Compiling template'` lists six
   templates under swiftbuild.
4. **Incrementality check by hand** (the #10 risk, re-run because the
   output path changed): no-op rebuild runs no template command; editing
   `notes/show.html` re-runs exactly one; the pre-fix stale
   `Generated/pages/home.swift` from step 2 stays on disk and is not
   compiled (expected per #10; do not add cleanup).
5. **Test.** `swift test --filter CumulusFixturesTests` — the new case
   passes; the four existing cases are unchanged.
6. **ADR 0020**, `TemplateTypeName` doc line, skill sentence, fixture
   README, ledger box.
7. **Linux proof.** Build in a `swift:6.2-noble` container on its native
   filesystem (`git archive "$(git write-tree)"` piped in — the worktree
   itself cannot be cloned there); the native build system is the one that
   produced `multiple producers`, and it is also where `Layouts.Public.swift`
   gets its first case-sensitive outing. The known-harmless `Corrupted JSON`
   line from the `@Model` plugin (ADR 0017) may appear.
8. `bin/check`; `/preflight`; PR body states the pre-fix failure lines, the
   container result, and the ADR-numbering choice (0020 extends 0007, not
   an edit to 0007/0014 — cite `docs/adr/README.md`).

## Test Strategy

- **`FixtureTemplateTests` (Swift Testing, `Tests/CumulusFixturesTests`),
  new case `sameBasenameViewsCompileToDistinctTypes`:** renders
  `NotesShow(note:)`, `AuthorsShow(author:)`, `NotesIndex(notes:)`,
  `AuthorsIndex(authors:)` and pins their HTML. This is the generate-then-
  build idiom CLAUDE.md asks of plugins, in the form this repo already uses
  for the plugin (`CumulusFixtures` compiles through the real plugin on
  every `swift build`, macOS and Linux). It fails before the fix at build
  time — the whole package does not compile — and passes after. Doc
  comment names the subsystem (plugin output naming, #170, ADR 0020).
- **Both build systems:** step 2/3 evidence in the PR body covers
  swiftbuild and native locally; step 7 covers Linux. No test harness
  shells out to `swift build` for this — the root build *is* the test.
- **Unchanged and must stay unchanged:** every golden under
  `Tests/CumulusTemplatesTests/Goldens/` (the harness never goes through
  the plugin and type names do not move — a moved golden is a regression,
  not a refresh); `PragmaFileNameTests` and `SourceLocationTests` (the
  pragma name is untouched); `TemplateCompilerToolTests` (the tool's CLI
  is untouched; its arbitrary `LayoutsPublic.swift` output name in
  `printsWarningsAndStillSucceeds` is fine to leave); `CompiledGoldenTests`;
  `CumulusCLITests` (app template views have unique basenames —
  `CUMULUS_GENERATOR_BUILD=1` is not required since the generator did not
  change, but it is cheap insurance that the generated app still builds
  through the renamed outputs).
- A nested consumer-package test (`.package(name:path:)` into a temp dir)
  is **not** added: it would cost a ~3-minute cold build to prove what
  the in-repo fixture proves for free on every run (see Non-Goals).

## Non-Goals

- **Do not change `PragmaFileName` or the pragma spelling** to match the
  file name, and do not "simplify" by making the file name the dotted
  pragma stem: `main.html` → `main.swift` breaks executable targets under
  the native build system (probed). The two names serve different masters
  (swiftc's `#fileID` warning vs SwiftPM's basename rule); leave both
  documented where they are.
- **Do not make the tool verify the output name** (`output.lastPathComponent
  == TemplateTypeName.derive(viewPath).qualified + ".swift"`, failing the
  build on drift). It would fence the plugin's restated copy, but drift
  between the copies is cosmetic (a differently named file, still unique)
  unless the plugin's copy is *less* injective than `derive`, which no
  plausible edit produces; the check adds a CLI coupling that breaks the
  hand-run probe recipe. More machinery than it is worth — if a reviewer
  wants it, file a follow-up.
- **Do not share the rule between plugin and library** via symlinked
  sources, a `sources:` reach-out (SwiftPM forbids escaping `path:`), or a
  third tiny target; plugins cannot depend on package targets and the
  existing views-root duplication sets the precedent.
- **Do not route the new fixture views** (no `NotesController.index`, no
  change to `NotesController.show` rendering `PagesHome`); the pairs exist
  to be compiled, and rendering them directly is the whole test. Keep
  each template to one or two lines — the fixture's growth rule.
- **Do not add a `main.html` fixture**: `CumulusFixtures` is a library
  target, where it would prove nothing; the hazard is recorded in ADR
  0020 and avoided by construction (type names are capitalised).
- **Do not clean stale files** out of `Generated/` (same decision as #10).
- **Do not edit ADR 0007, 0014 or `docs/plans/issue-10.md`** to correct
  "unique by construction"; 0020 records the correction.
- **Do not hash or number outputs** to make them unique — non-deterministic
  or order-dependent names break incrementality and readability.

## Risks

- **Rule drift between `TemplateTypeName.derive` and the plugin's copy** is
  the only standing hazard; both doc comments cross-reference each other
  and ADR 0020 names both homes so the next special directory (if ever)
  changes two places.
- **`Layouts.Public.swift` carries a dot.** Dotted basenames built under
  both build systems in the probe (`a.show.swift`); the container build in
  step 7 is the belt-and-braces check on Linux.
- **Native build system caches plugin outputs aggressively**: in the probe,
  editing *only* the plugin source did not always regenerate outputs under
  `--build-system native`; when checking step 3/4 on native, use a fresh
  `--scratch-path` rather than trusting a rebuild.
- **#125 branch coupling**: the #125 worktree already carries the #170
  ledger line (unticked) and five same-basename views; once this merges,
  #125 rebases onto it and the port build resumes at its plan step 5.
- Memory-recorded probe recipe (`cumulus-template-compiler <in> <out>
  <view-path>`) is unaffected since the tool does not check the name.

## Complexity Assessment

**low** — I disagree with `complexity:medium`. The code change is one
expression plus a ~20-line restated pure function in a single file; the
rest is a four-file fixture, one test case, and a short extends-ADR. The
investigation (which scheme, both build systems, the `main.swift` trap) is
done above and recorded in ADR 0020; the implementer verifies, not
discovers. The only reason to keep `medium` would be the mandatory
container run, which is routine for any `Plugins/` change.
