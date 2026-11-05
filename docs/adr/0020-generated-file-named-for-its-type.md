# 0020 — The generated file is named for the type it declares

**Status:** accepted · 2026-11-04 · extends 0007 (does not supersede it)

ADR 0007 decides what a view path becomes as a Swift *type name*
(`posts/show.html` → `PostsShow`). The build plugin (#10) also has to decide
what it becomes as a *file*, and it chose to mirror the views tree:
`Generated/authors/show.swift`, `Generated/categories/show.swift`. That broke
the moment a target had two views with the same file name in different
directories (#170, found by the Prose port, #125).

SwiftPM compiles every output of a build-tool plugin into the target's one
module and requires every source in a module to have a unique *basename*
(it derives `show.swift.o` from it). The failure comes before the compiler runs:
`error: filename "show.swift" used twice` (swiftbuild) and `couldn't build
…/show.swift.o because of multiple producers` (the native build system, used
on Linux by the `swift:6.2-noble` image). Rails analogue: none — Rails compiles
templates in memory, keyed by virtual path.

## Decision

The generated file is `Generated/<TemplateTypeName.qualified>.swift`:
`posts/show.html` → `PostsShow.swift`, `components/card.html` → `Card.swift`,
`layouts/public.html` → `Layouts.Public.swift`.

- **As injective as the type name, up to case.** Two views collide on file name
  iff their type names are equal ignoring case. Equal names are a redeclaration
  either way. Names that differ only by case (`notes/r-s-s.html` → `NotesRSS`,
  `notes/rss.html` → `NotesRss`) are distinct Swift types but one file on a
  case-insensitive filesystem (macOS APFS by default), where swiftc then
  reports a misleading `invalid redeclaration`; the plugin therefore refuses
  any two views whose generated file names are equal ignoring case, on every
  platform, naming both, so an app that builds on Linux also builds on a Mac.
  The ambiguity `a/b_c.html` vs `a_b/c.html` (both `ABC`) is ADR 0007's own and
  is not a new failure.
- **Deterministic.** A pure function of the view path — no counters or hashes —
  so one template keeps one unchanging output path and incremental builds keep
  working.
- **Rejected: the dotted view path** (`authors.show.swift`, the spelling
  `PragmaFileName` uses). A root-level `main.html` would emit `main.swift`,
  which the native build system treats as top-level code in an executable
  target (every `cumulus new` app): `'main' attribute cannot be used in a
  module that contains top-level code`. Type names are capitalised, so
  `Main.swift` is safe. It also would not be injective (`layouts/public.html`
  vs a root `layouts.public.html`).
- **The plugin restates the derivation.** Plugins cannot import package
  targets, so `CumulusTemplatePlugin` carries a copy of
  `TemplateTypeName.derive(fromViewPath:)`, as it already does for the
  views-root sentence. Both doc comments name each other; a new special
  directory changes both places. Drift is cosmetic (a differently named, still
  unique file) so no check enforces it.

## What does not change

Type names (ADR 0007), the `#sourceLocation` pragma name (`PragmaFileName`,
`#fileID` stays `posts.show.html`), codegen and every golden. Only the
on-disk name moves. ADR 0007 is left as accepted; the claim in the #10 plan
(`docs/plans/issue-10.md:286`, "unique by construction") that the mirrored
layout was unique was wrong about SwiftPM and this record corrects it.

## Pinned by

`CumulusFixtures` carries two same-basename pairs (`notes/` and `authors/`
`show.html` and `index.html`); it compiles through the real plugin on every
build and `FixtureTemplateTests.sameBasenameViewsCompileToDistinctTypes`
renders all four.

The case-folded refusal is **probe-only**: no fixture can carry it (it would
fail the build it lives in) and no test shells out to `swift build`; the
before/after probe is recorded in PR #171. `CumulusFixtures` building with
seven distinct names is the negative control.
