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
  *(Amended post-review:)* also a case-folded duplicate check in the loop
  with its own `Diagnostics.error`, the "exactly as injective" sentence in
  the `fileName` doc comment corrected, and the L39 diagnostic restated in
  the `<path>: <message>` format — see Amendment.
- `Sources/CumulusTemplates/TemplateTypeName.swift` — doc comment only:
  the "`CumulusTemplatePlugin` restates this one sentence" line becomes
  "restates the views-root sentence *and this derivation*, because the
  generated file is named `<qualified>.swift` (ADR 0020) and plugins cannot
  import this module". Keeps the "lives here alone" promise honest.
- `docs/adr/0020-generated-file-named-for-its-type.md` — new, extends 0007
  (content above). *(Amended post-review:)* the first Decision bullet drops
  the false "exactly" and records the case-insensitive-filesystem limit and
  the plugin's refusal; "Pinned by" says the refusal is probe-only; the
  "#10 plan" sentence cites `docs/plans/issue-10.md:286` — see Amendment.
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
   *(Amended post-review: daemon-availability fallback — see Amendment
   step A5.)*
8. `bin/check`; `/preflight`; PR body states the pre-fix failure lines, the
   container result, and the ADR-numbering choice (0020 extends 0007, not
   an edit to 0007/0014 — cite `docs/adr/README.md`).
9. *(Amended post-review:)* steps A1–A6 in the Amendment section, run on
   top of the existing commit `7d309eb`.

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
- *(Amended post-review:)* the case-folded duplicate refusal is
  **probe-only** — a scratchpad build, never an in-repo fixture, because a
  fixture carrying the collision fails the build it lives in. What the
  repo does pin is the negative control: `CumulusFixtures` (seven distinct
  generated names) still builds with the check in place. See Amendment.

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
- *(Amended post-review:)* **Do not make the duplicate check
  platform-conditional** (probe the filesystem, `#if os(Linux)`, or
  `FileManager` case tests). It is unconditional on purpose: an app that
  builds on Linux but not on a developer's Mac is the worse outcome. Do not
  move it into `cumulus-template-compiler` or `CumulusTemplates` either —
  only the plugin sees every view in the target at once. Do not add a
  `swift build`-shelling harness to pin it (same cost argument as the
  consumer-package test above).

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
- *(Amended post-review:)* **Case-insensitive filesystems.** macOS APFS
  (default, this machine's `/`) folds case, so two type names differing
  only by case (`NotesRSS` / `NotesRss`) write one file; the injectivity
  claim was false there and the failure mode was a misleading swiftc
  redeclaration. Handled by the Amendment's check. Linux is unaffected.
- *(Amended post-review:)* **Docker daemon down** at review time (and at
  amendment time: `docker info` fails). The container proof may have to
  be deferred to #125's rebase build; the PR body must say so as an
  unchecked item, never silently.

## Complexity Assessment

**low** — I disagree with `complexity:medium`. The code change is one
expression plus a ~20-line restated pure function in a single file; the
rest is a four-file fixture, one test case, and a short extends-ADR. The
investigation (which scheme, both build systems, the `main.swift` trap) is
done above and recorded in ADR 0020; the implementer verifies, not
discovers. The only reason to keep `medium` would be the mandatory
container run, which is routine for any `Plugins/` change.

## Amendment (post-review)

Review of PR #171 (`7d309eb`): no blocking findings, two should-fix, two
nits. The sections above are left as written; the `*(Amended post-review:)*`
lines in Files to Touch / Order / Test Strategy / Non-Goals / Risks point
here. Complexity stays **low**. Everything below lands as one further
commit on the PR branch; nothing in the already-merged-looking parts of the
diff (fixtures, test case, skill sentence, ledger box) changes.

### Finding 1 — the "exactly as injective as the type name" claim is false on case-insensitive filesystems

**Fact (reviewer's probe, re-checked by reading the plugin):** type names
are case-sensitive, macOS APFS is not (this machine's `/` and
`/System/Volumes/Data` are both "APFS", the default case-insensitive
personality). `notes/r-s-s.html` → `NotesRSS` and `notes/rss.html` →
`NotesRss` are two distinct Swift types, but both commands write one
`Generated/NotesRss.swift` (last writer wins); swiftbuild compiles that
one file under two paths and reports `invalid redeclaration of 'NotesRSS'`
— a type the developer declared once. Before #171 these two views emitted
`r-s-s.swift` and `rss.swift` and built, so this is a (contrived,
macOS-only, loud) regression class, and ADR 0020 L26-28 plus the
`fileName` doc comment at Plugin.swift L81-83 deny it exists.

**Decision: correct the claim AND add the case-folded check.** Reasons,
weighed against "no speculative features" and minimal size:

- It is not a feature; it is the error message for a hazard *this PR
  introduced*. Doc-only would leave a Mac developer (every Prose developer
  builds on a Mac; Linux is the deploy target) staring at a redeclaration
  of a type that exists once, with the real cause written only in an ADR.
- Cost is ~8 lines inside the loop the plugin already owns, using the
  `Diagnostics.error` + `continue` shape its two sibling errors already
  use. No new machinery, no new target, nothing added to `CumulusTemplates`
  (which stays dependency-free and untouched).
- It is **unconditional** (fires on Linux too, where the files would in
  fact coexist). Deliberate: a view pair that builds in the container but
  not on the developer's machine is the worse outcome, and "generated file
  names are unique ignoring case" is a rule a developer can state. See the
  amended Non-Goal.
- Side benefit: a *true* type-name collision (`a/b_c.html` vs `a_b/c.html`,
  both `ABC`) now also stops in the plugin with both view paths named,
  instead of two commands racing to write one output file. ADR 0007's
  "swiftc reports it as a redeclaration" stays true for hand-written
  Swift; for two templates the plugin now reports it first.

**Plugin change (`Plugins/CumulusTemplatePlugin/Plugin.swift`):**

- In `createBuildCommands`, before the `for` loop:
  `var claimed: [String: (viewPath: String, fileName: String)] = [:]`
  keyed by `fileName.lowercased()`. After the `fileName` guard:

  ```swift
  let key = fileName.lowercased()
  if let previous = claimed[key] {
      Diagnostics.error(
          "\(template.path): its generated file \(fileName).swift collides with "
              + "\(previous.fileName).swift from \(previous.viewPath); generated file names "
              + "must be unique ignoring case (ADR 0020)"
      )
      continue
  }
  claimed[key] = (viewPath, fileName)
  ```

  Templates are already sorted by path, so which of the pair is reported
  is deterministic (the later path in sort order). Truth table for the
  message: same name, same case (`ABC.swift` vs `ABC.swift`) — "collides
  with ABC.swift from a/b_c.html; must be unique ignoring case" is true;
  same name, different case (`NotesRSS.swift` vs `NotesRss.swift`) — true.
  No direction word, no second construct named, so no further cases.
  Exact wording is the implementer's to keep or tighten, but it must
  contain both view identities (the erroring template's path and the
  earlier template's view path) and the phrase "ignoring case".
- `fileName(forViewPath:)` doc comment, replace the sentence "The type name
  is already unique per view (a collision is a redeclaration swiftc
  reports), so naming the file for it is exactly as collision-free (ADR
  0020)." with: "Two views share a file name iff their type names are
  equal ignoring case — type names are case-sensitive, macOS's default
  filesystem is not — so the caller refuses case-folded duplicates with a
  diagnostic naming both views (ADR 0020)."
- The `fileName` function body itself is unchanged (the 49-path + 200 000
  random-string differential against `TemplateTypeName.derive` found 0
  mismatches; do not touch it).

**ADR 0020 change (`docs/adr/0020-generated-file-named-for-its-type.md`,
unmerged so still editable — this is not an edit to an accepted record):**

- Replace the first Decision bullet with, in substance: **"As injective as
  the type name, up to case.** Two views collide on file name iff their
  type names are equal ignoring case. Equal names are a redeclaration
  either way. Names that differ only by case (`notes/r-s-s.html` →
  `NotesRSS`, `notes/rss.html` → `NotesRss`) are distinct Swift types but
  one file on a case-insensitive filesystem (macOS APFS by default), where
  swiftc then reports a misleading `invalid redeclaration`; the plugin
  therefore refuses any two views whose generated file names are equal
  ignoring case, on every platform, naming both, so an app that builds on
  Linux also builds on a Mac. The ambiguity `a/b_c.html` vs `a_b/c.html`
  (both `ABC`) is ADR 0007's own and is not a new failure."
- "Pinned by": append "The case-folded refusal is **probe-only**: no
  fixture can carry it (it would fail the build it lives in) and no test
  shells out to `swift build`; the before/after probe is recorded in PR
  #171. `CumulusFixtures` building with seven distinct names is the
  negative control."
- Keep the status line's date; the record has not been accepted on
  `master` yet.

**How it is tested — honestly:** the plugin cannot be unit-tested (it
imports only `PackagePlugin`/Foundation and runs inside SwiftPM), and a
positive fixture is impossible by construction (the diagnostic is a build
failure). So:

- *Pinned in-repo:* the negative control only — `swift build` of the root
  package still emits exactly the seven `Generated/*.swift` files and no
  plugin diagnostic; `FixtureTemplateTests` (21 cases) still green.
- *Probe-only, in the scratchpad, never in the repo* (step A2 below): the
  old misleading error becoming the new clear one, both first lines pasted
  into the PR body.
- Nothing new is extracted into `CumulusTemplates`; `CodegenTests` already
  pins `derive`'s own nameable/unnameable behaviour and is untouched.

### Finding 2 — Linux container build not run

At amendment time `docker info` fails too (daemon down). Plan: step A5
below — check once, run if up, otherwise record explicitly.

### Nit — two diagnostic formats in one loop

Make all three plugin diagnostics `<absolute path>: <message>`, matching
the compiler tool's own `file:line:col: error:` lines. L39-43 becomes
`"\(template.path): not under a views/ directory; every .html in a target
that uses CumulusTemplatePlugin is a template"`. Nothing pins the old
spelling (grep of `Sources`, `Tests`, `Plugins`, `docs/adr`, the skill:
only Plugin.swift itself; `docs/plans/issue-10.md:282` is historical and
stays). The new duplicate diagnostic above already uses this format.

### Nit — cite the #10 plan line

Verified: `docs/plans/issue-10.md:286` is the line that reads "(mirrors
the directory shape, unique by construction; the". ADR 0020 "What does not
change": "the claim in the #10 plan" → "the claim in the #10 plan
(`docs/plans/issue-10.md:286`, 'unique by construction')". The cite
supports the sentence as written; nothing else to drop.

### Amended order of operations (on top of `7d309eb`)

- **A1. Before-probe (scratchpad only).** `git archive HEAD | tar -x -C
  <scratchpad>/probe-170-before` (HEAD = `7d309eb`, pre-amendment plugin).
  Add `Sources/CumulusFixtures/views/notes/rss.html` and
  `notes/r-s-s.html`, each `@template()` + `<p>x</p>` (the fixture's
  `notes/show.html` shows the shape; props are not needed). `swift build`
  there; expect `error: invalid redeclaration of 'NotesRSS'` (swiftbuild)
  and confirm `Generated/` holds one `NotesRss.swift`. The scratchpad is on
  the APFS data volume, i.e. case-insensitive — that is the point. Paste
  the first error line into the PR body.
- **A2. Plugin edit** — the check, the doc-comment correction, the L39
  format change. `swift build` in the worktree: seven generated files, no
  diagnostic, zero warnings. `swift format lint --strict` on Plugin.swift.
- **A3. After-probe.** Stage, then `git archive "$(git write-tree)" | tar
  -x -C <scratchpad>/probe-170-after`; same two views; `swift build`;
  expect the first error line to be the plugin's
  `…/notes/rss.html: its generated file NotesRss.swift collides with
  NotesRSS.swift from notes/r-s-s.html; …` (sort order puts `r-s-s.html`
  before `rss.html`, so `rss.html` is the one reported) and **no**
  `invalid redeclaration`. Also re-run the no-`views` probe
  (`views/_.html` at the target root is the nameless case; a root-level
  `.html` outside `views/` is the no-views case) to see the reformatted
  L39 line once. Paste the plugin line into the PR body. Delete both
  probe trees.
- **A4. ADR 0020** edits (bullet, Pinned by, cite). `swift test --filter
  CumulusFixturesTests` still 21/21.
- **A5. Container proof, conditionally.** Run `docker info` once. Do NOT
  start Docker Desktop or any app. If it answers, run step 7 as written
  (`git archive "$(git write-tree)"` into a `swift:6.2-noble` container,
  fresh scratch path, `swift build --build-tests`; the `Corrupted JSON`
  line is harmless per ADR 0017) and paste the result. If it does not,
  the PR body carries an explicit unchecked item:
  `- [ ] swift:6.2-noble container build (plan step 7) — Docker daemon
  unavailable; the first Linux proof is #125's rebase build`, and the
  merge commit body repeats that sentence. Never a silent omission; never
  a tick without the run.
- **A6.** `bin/check`; `/preflight`; PR body gains the A1/A3 lines, the
  A5 item, and one sentence on the decision (check added, unconditional,
  probe-only). Stage explicit paths — the worktree also carries
  uncommitted `#125` files (`docs/plans/issue-125.md`, agent-memory edits)
  that are not part of this PR.

### What the amendment does not change

The four fixture views, `FixtureTemplateTests`, every golden,
`TemplateTypeName.swift`, the skill sentence (it makes no injectivity
claim), the fixture README, the ledger box, and complexity (**low**: ~8
plugin lines, two doc edits, one ADR paragraph, two scratch builds).
