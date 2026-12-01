# Issue #142: cumulus new copies untracked build artifacts (.build/) from AppTemplate into generated apps

## Understanding

`cumulus new` generates an app by walking the `AppTemplate` directory that
SwiftPM bundles with the CLI (`resources: [.copy("AppTemplate")]`,
`Package.swift` line 141). `.copy` takes the directory as it sits on disk,
so anything a tool drops into `Sources/cumulus/AppTemplate/` in a developer's
checkout rides along, even though the repo's root `.gitignore` hides it from
`git status`. `AppGenerator.generate()` (`Sources/cumulus/AppGenerator.swift`
lines 216-265) then writes every entry the enumerator yields. Nothing is
filtered. Found on #120: 1210 `create` lines instead of 37, from a
SourceKit `.build/index-build` inside the template.

The issue asks for three things: such entries never reach a generated app,
a test that plants one in a template copy proves it, and a clean checkout
generates exactly what it does today.

**Chosen approach: skip during the walk, by entry name, with a three-name
list.** Bundle-time exclusion is not available. This was probed while
planning (2026-11-30, master d3bd1d0), with a scratch package that has an
executable target, `resources: [.copy("T")]`, and
`exclude: ["T/.build", "T/.swiftpm", "T/.DS_Store", "T/app/.DS_Store"]`:

| Toolchain / build system | `exclude:` inside the copied dir | `.build/`, `.swiftpm/` in bundle | `.DS_Store` in bundle |
|---|---|---|---|
| Swift 6.4.2 macOS, default (swiftbuild) | no effect | yes | no (swiftbuild strips it, with or without `exclude:`) |
| Swift 6.4.2 macOS, `--build-system native` | no effect | yes | yes |
| Swift 6.2.4, `swift:6.2-noble` container | no effect | yes | yes |

So `exclude:` does not reach into a `.copy` directory on any build system we
use, and it takes literal paths (no globs), so it could not name a
`.DS_Store` at arbitrary depth anyway. The only other bundle-time option is
replacing `.copy("AppTemplate")` with a per-file resource list, which
`Bundle.module` would flatten or which would need 35 hand-maintained
entries. Walk-time skipping is one small change, works whatever the bundle
holds (including a bundle left stale by an earlier build), and is testable
without SwiftPM.

**The exclusion list, and why each name is on it.** A name is listed when
(a) a tool creates it unasked in a directory that holds a `Package.swift`
or is browsed in Finder, (b) the repo's root `.gitignore` hides it, so the
developer never sees it, and (c) the generated app's own `.gitignore`
(`Sources/cumulus/AppTemplate/.gitignore`, first three lines) already says
it is never app source.

| Name | Kind | Who creates it |
|---|---|---|
| `.build` | directory | SourceKit-LSP / `swift build` run against the template's `Package.swift` (the #120 case: `.build/index-build`) |
| `.swiftpm` | directory | Xcode or SwiftPM opening the template's `Package.swift` |
| `.DS_Store` | file, any depth | Finder |

Matching is by exact path component, at any depth. It is not a "hidden
file" rule. These dot-entries are tracked template content and must still
be generated (verified with `git ls-files Sources/cumulus/AppTemplate`, 35
files): `.dockerignore`, `.env.example`, `.github/workflows/ci.yml`,
`.gitignore`, `.swift-format`, `app/assets/builds/.keep`, `public/.keep`.
None of them has a component equal to a listed name.

**A test seam is needed.** `generate()` calls `Self.templateRoot()`
directly, so a test cannot point it at a template copy today. The plan adds
an internal `generate(from:)` that takes the root; `generate()` keeps its
signature and delegates. Nothing else calls the walk
(`Sources/cumulus/New.swift` line 39 is the only production caller).

**Interaction with the two-way tree test.** `generatesTheTree`
(`Tests/CumulusCLITests/NewCommandTests.swift` lines 55-85) compares the
generated files against the `generatedTree` table as sets, both directions.
On a clean checkout it is unaffected. On a checkout with `.build/` in the
template it fails today (the planted files are extra); after this change it
passes. It also guards the list from the other side: if a future template
file had a listed name, the generator would skip it, the table would still
name it, and the test would fail.

## Milestone

M1 (Public Prose, read-only; `docs/PRD.md` §5), as a follow-up. The Prose
need is the port bootstrap itself: #120 ran
`cumulus new prose-swift --path <cumulus>` and got 1210 `create` lines.
The same command is what any later re-scaffold or demo of `cumulus new`
runs, and a stray `.DS_Store` or `.swiftpm/` would land in an app's first
commit.

## ADR Coverage

No new API surface. `cumulus new`'s command line, output format and
generated tree are unchanged. The two additions (`generate(from:)`, the
exclusion list) are internal to the `cumulus-cli` executable target and
reachable only through `@testable import cumulus_cli`. No app developer
writes code against them, so no ADR and no `/design-api` run is needed.

## Files to Touch

- `Sources/cumulus/AppGenerator.swift` — add the internal static exclusion
  list and predicate; split `generate()` into `generate()` plus
  `generate(from root: URL)`; skip excluded entries in the walk.
- `Tests/CumulusCLITests/NewCommandTests.swift` — add a planted-artifact
  test that generates from a template copy, and a parameterized table test
  for the predicate. No existing test changes.
- `docs/issues/m1/README.md` — tick the #142 box (line 130 on master
  d3bd1d0; grep `#142`, do not add a second box).
- `.claude/agent-memory/issue-planner/project_swiftpm_consumer_facts.md`
  and `.claude/agent-memory/issue-planner/MEMORY.md` — already edited by
  the planner (probe results and their index line). Agent memory is
  versioned on purpose; stage both by explicit path if they show as
  modified, and do not gitignore them.

`Package.swift` does not change.

## Order of Operations

0. Branch from current `master`. Confirm the bug first, from the repo root:
   `mkdir -p Sources/cumulus/AppTemplate/.build && touch Sources/cumulus/AppTemplate/.build/x Sources/cumulus/AppTemplate/.DS_Store`,
   then `swift test --filter "generates the tree"`. It must fail with
   `.build/x` in the symmetric difference (on macOS's default build system
   `.DS_Store` will not appear, see the probe table). Leave the planted
   files in place until step 4.

1. In `AppGenerator.swift`, add next to `relativePath(of:under:)`:
   - `static let excludedTemplateEntryNames: Set<String> = [".build", ".swiftpm", ".DS_Store"]`,
     with a `///` comment that carries the three-row justification table
     above in prose, says the match is on exact names and not on a leading
     dot, lists the dot-entries that must still be generated, and names the
     Rails analogue honestly: there is none, because `rails new` renders
     templates from a gem's packaged file list, while SwiftPM copies the
     working-tree directory.
   - `static func isExcludedTemplateEntry(_ relative: String) -> Bool` —
     true when any `/`-separated component of `relative` is in the set.
     Both are internal, not `private` (tests need them).

2. Split the walk. `func generate() throws -> [String]` keeps its doc
   comment and becomes `try generate(from: Self.templateRoot())`.
   `func generate(from root: URL) throws -> [String]` takes the existing
   body. Keep the destination checks in the same order relative to the
   template lookup as today (destination validation first, then
   `templateRoot()`), because `refusesANonEmptyDestination`,
   `refusesAFileDestination` and `failsBeforeGeneratingOnABadPath` pin the
   errors thrown. The simplest form that preserves this: `generate()`
   resolves nothing itself and `generate(from:)` is given a root only after
   validation, for example by moving the destination checks into a private
   helper that both entry points call first.

3. In the loop, immediately after `relative` is computed and before
   `target` is used:
   - if `Self.isExcludedTemplateEntry(relative)`: read
     `resourceValues(forKeys: [.isDirectoryKey])`, call
     `enumerator.skipDescendants()` only when the entry is a directory,
     then `continue`.
   The entry is not created and not appended to `created`, so the CLI
   prints no `create` line for it. The component check is what guarantees
   correctness; `skipDescendants()` only avoids reading 1200 entries.
   (Probed: `skipDescendants()` on an `enumerator(at:)` enumerator prunes
   the subtree on Swift 6.4.2/macOS and 6.2.4/Linux.)

4. Re-run `swift test --filter "generates the tree"` with the step 0 junk
   still planted: it must pass. Then remove the junk
   (`rm -rf Sources/cumulus/AppTemplate/.build Sources/cumulus/AppTemplate/.DS_Store`)
   and confirm `git status --short --ignored Sources/cumulus` is empty.

5. Add the tests (Test Strategy). Run the mutant check described there.

6. Run the issue's reproduction end to end once, using the built binary
   (`.build/debug/cumulus new <scratch>/demo --path "$PWD"`): 37 `create`
   lines, no `.build`. Remove the planted directory afterwards.

7. Tick the #142 box in `docs/issues/m1/README.md`.

8. Gate: `swift format --in-place` on the two Swift files, `bin/check`,
   then `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (the generator changed). Linux proof: run
   `swift test --filter CumulusCLITests` in a `swift:6.2-noble` container
   on its native filesystem. When piping the tree in with macOS `tar`, set
   `COPYFILE_DISABLE=1`; without it bsdtar adds AppleDouble `._*` files,
   which land in the template and fail `generatesTheTree` for a reason
   unrelated to this change. State all three results in the PR body.
   Commit message: imperative subject, body names "M1 follow-up (#142)".

## Test Strategy

Swift Testing, in the existing `@Suite("cumulus new")`
(`NewCommandTests`). No golden files, no Mongo, no mocked anything. The
generate-then-build generator test already exists and is re-run, not
changed.

New cases:

- `@Test("skips build and IDE artifacts planted in the template")`.
  Inside `withTemporaryDirectory`: copy `try AppGenerator.templateRoot()`
  to `<tmp>/template` with `FileManager.copyItem` (probed: it keeps
  dot-entries on both platforms). Plant, in the copy:
  `.build/index-build/x`, `.swiftpm/xcode/package.xcworkspace/y`,
  `.DS_Store`, and `app/views/.DS_Store` (nested, to prove any depth).
  Call `generate(from:)` into `<tmp>/hello`. Assert:
  - the file set of `created` equals `Set(generatedTree)`, computed the
    same way `generatesTheTree` does. This is the positive control: every
    legitimate dot-entry (`.gitignore`, `.env.example`, `.dockerignore`,
    `.swift-format`, `.github/workflows/ci.yml`, both `.keep` files) is
    still generated;
  - no element of `created` satisfies `isExcludedTemplateEntry`;
  - on disk, `<tmp>/hello/.build`, `<tmp>/hello/.swiftpm`,
    `<tmp>/hello/.DS_Store` and `<tmp>/hello/app/views/.DS_Store` do not
    exist (`fileExists` false). The disk check matters separately from the
    `created` check: a version that filtered only the returned list would
    pass the first and fail this;
  - each name in `excludedTemplateEntryNames` appears as a line of the
    generated `.gitignore` (allowing a trailing `/`). This pins the rule
    that the generator only skips what the generated app ignores anyway,
    so the list cannot grow into a general filter unnoticed.
  The test must not depend on the checkout being clean: the copy may
  already contain such entries, which is harmless.

- `@Test("excludes artifacts by exact component", arguments: [...])` over
  `(path, expected)`:
  true — `.build`, `.build/index-build/x`, `.swiftpm`,
  `.swiftpm/xcode/y`, `.DS_Store`, `app/views/.DS_Store`;
  false — `.gitignore`, `.dockerignore`, `.env.example`, `.swift-format`,
  `.github`, `.github/workflows/ci.yml`, `app/assets/builds/.keep`,
  `public/.keep`, `Package.swift`, `.buildkite/x` (prefix, not equal),
  `app/build/x` (no dot), `.DS_Store.swift` (suffix, not equal).
  Plus one non-parameterized expectation: no entry of `generatedTree` is
  excluded.

Mutant check (run by the implementer, reported in the PR body, not
committed): comment out the `continue` branch from step 3 and run
`swift test --filter "skips build and IDE artifacts"`. It must fail. On
macOS's default build system the test still fails without the fix because
the artifacts are planted in a `FileManager` copy, not passed through
SwiftPM's resource copier, so `.DS_Store` stripping by swiftbuild does not
hide anything.

Existing tests: none change. `generatesTheTree` passes unchanged on a
clean checkout (acceptance criterion 3) and now also passes on a checkout
with the three artifact kinds in the template, which is the fix and not a
regression. Every other test in the suite calls `generate()` and is
unaffected by the split.

## Non-Goals

- No blanket "skip hidden entries" rule, and no allowlist or manifest of
  template files. The `generatedTree` table in the test file stays the
  single list of what ships.
- No names beyond the three: not editor swap files (`*.swp`, `*~`), not
  `DerivedData`, `*.xcodeproj`, `.vscode`, `.idea`, `.env`, or AppleDouble
  `._*`. None is created unasked by the tools this repo uses, some need
  glob matching, and `generatesTheTree` already fails loudly when any
  untracked file sits in the template at test time. If the port hits one,
  file a follow-up with the tool that produced it.
- No `Package.swift` change: no `exclude:` (probed, has no effect), no
  per-file resource list, no build-tool plugin or script that cleans the
  template before bundling.
- No deletion of junk from a developer's checkout, and no warning line
  when an entry is skipped. `cumulus new` output stays `create  <path>`
  lines only.
- No change to how files are read (`String(decoding:as:)`), to
  `relativePath(of:under:)`, or to the `bin/` permission rule.
- No public or `--template`-style option exposing `generate(from:)` on the
  command line. It is a test seam.
- No change to `DriverBoundaryTests`, which walks
  `Sources/cumulus/AppTemplate` in the source tree on its own and could in
  principle see `.swift` files under a stray `.build/` there. That is a
  separate walker with a separate purpose; file an issue if it is ever
  observed.
- Not regenerating prose-swift (issue's Out of scope).

## Risks

- **Error-order pins.** Three existing tests assert which `GeneratorError`
  is thrown for a bad destination. Step 2 must keep destination validation
  ahead of everything else. Run the whole suite, not only the new cases.
- **`skipDescendants()` on a file.** Harmless in the probe, but the plan
  calls it only for directories so behaviour does not rest on that.
- **Build-system differences hide the bug on macOS.** swiftbuild strips
  `.DS_Store` from copied resources; the native build system and Linux do
  not. A manual reproduction of the `.DS_Store` case through the built
  binary on macOS shows nothing either way, so the planted-copy test is
  the proof for that name, and the container run in step 8 is the Linux
  proof.
- **Stale bundles.** Whether an incremental build removes a file from the
  bundled `AppTemplate` after it is deleted from the source directory was
  not probed. Walk-time skipping makes it irrelevant for the three listed
  names; for anything else, `generatesTheTree` reports it.
- **The checkout the planner used** already has the memory file edit and
  this plan uncommitted; nothing else is modified.

## Complexity Assessment

low — the label is right: one production file gains a three-name set, a
predicate, a four-line skip and a delegating overload; one test file gains
two cases; no manifest, API, ADR, golden or data change, and the only
subtlety (bundle-time exclusion does not work) was settled by probe.
