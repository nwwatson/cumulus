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

- **Exactly as injective as the type name.** Two views collide on file name if
  and only if they collide on type name, and swiftc already reports that as a
  redeclaration. The ambiguity `a/b_c.html` vs `a_b/c.html` (both `ABC`) is
  ADR 0007's own and is not a new failure.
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
that the mirrored layout was "unique by construction" was wrong about SwiftPM
and this record corrects it.

## Pinned by

`CumulusFixtures` carries two same-basename pairs (`notes/` and `authors/`
`show.html` and `index.html`); it compiles through the real plugin on every
build and `FixtureTemplateTests.sameBasenameViewsCompileToDistinctTypes`
renders all four.
