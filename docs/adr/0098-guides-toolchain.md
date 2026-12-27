# 0098 — The guides toolchain: our own generator in `guides/`, compiling the code in each guide's Markdown

**Status:** proposed · 2026-12-26 · M6, epic #560

The site is static and its generator is written in Swift (owner,
2026-12-17). This record settles which generator, how a compiled sample
reaches a page, and what the gate runs. It was written with a working trial:
`guides/` builds one page, `source/trial.md`, with two Swift samples and one
template sample. The trial page is not a guide. It goes away when the first
guide lands.

## What a guide's author writes

Everything is in the guide, `guides/source/trial.md`. A code block names the
file it compiles into:

````markdown
## An action

```swift PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
    func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.slug, slug, on: req.db)
        return render(PostsShow(post: post))
    }
# }
```
````

A line that starts with `# ` is compiled but not shown, so the page shows only
`show`, without its extra indentation. Blocks that name the same file are
joined in order, so a guide can build a file up piece by piece. A template
block is the same: ```` ```html views/posts/show.html ````.

`bin/guides check` writes the blocks to files, compiles them and builds the
site. When one stops compiling, the last line gives its place in the guide:

```
guides/source/trial.md:16:16: error: cannot find type 'Strin' in scope
```

**Rails analogue:** `RailsGuides::Generator`, which lives in the Rails
repository. **Divergence:** nothing compiles a Rails guide's code, so readers
find the drift. Here the compiler does. The `# ` rule is rustdoc's.

## Decisions

1. **The generator is ours, on swift-markdown 0.9.0.** It is about 510 lines
   in `guides/Sources`. The layouts are Cumulus templates. Generated
   templates import CumulusData (ADR 0051), so the generator links the
   `Cumulus` product, not CumulusView alone as #560 expected.
2. **Code lives in the Markdown** (owner, 2026-12-26). `guides extract` writes
   the blocks to `guides/Samples/<Guide>/`, which git ignores. It rewrites
   only files that changed, so the next build compiles only those. Markdown
   the generator has no rule for is an error with a file and line.
3. **A `swift`, `html`, `xml` or `rss` block without a file name is an
   error.** Otherwise a guide could show code nothing compiles. Shell and
   output blocks are allowed. How a guide shows code that is *meant* to fail
   is left to the guide-anatomy ADR.
4. **One module per guide**, with warnings as errors. Two guides can both
   declare a `Post`. `bin/guides` passes the modules to `Package.swift` in
   `CUMULUS_GUIDES`, because SwiftPM refuses a target whose directory does not
   exist yet. A new guide needs no change to `Package.swift`.
5. **`guides/` is its own package** (owner, 2026-12-26). swift-markdown never
   enters the framework's graph, and a guide's code sees only the public API,
   as an app does.
6. **Highlighting happens at build time** (owner, 2026-12-26). Swift is
   classified by swift-syntax (`SwiftIDEUtils`), templates by Cumulus's own
   `Lexer`. #560 planned a browser script because it found no maintained Swift
   highlighter. swift-syntax is one, and the framework already depends on it.
7. **`bin/check` gains a guides step**, `bin/guides check`: extract, lint
   and compile the guides' code, test the generator, build the site.
8. **A change that touches only `guides/` and docs-only paths runs only the
   guides step** (owner, 2026-12-26). Without this, a typo fix in a guide runs
   the whole gate. No framework test may read a file under `guides/`, and
   `GateScriptTests` checks that.
9. **No API reference in M6** (owner, 2026-12-26). Guides explain; the `///`
   comments stay in the source. DocC can be added later without changing anything here.
10. **The output is plain files with relative links**, so any static host or
    a local folder serves it. The host is chosen before publishing. The
    owner has said the repository becomes public when the guides launch;
    GitHub Pages is free for a public repository, and #560's
    recommendation of it stands. While the repository is private, Pages needs
    a paid plan.

## Dependencies

All are in `guides/Package.swift`. The root `Package.swift` does not change.

| Package | Status |
|---|---|
| swift-markdown, from 0.9.0 | new; brings swift-cmark, and swift-docc-plugin for its own use |
| swift-syntax, exact 602.0.0 | already the framework's pin (ADR 0017); the generator links it as a library |
| vapor | already in the graph; samples import it as an app does |

## What it costs

Measured on the development Mac, Swift 6.4.

- The first sample build in a new worktree took 2 min 45 s, and `guides/.build`
  was 1.9 GB after it. The package compiles Vapor, MongoKitten and the
  framework again, because SwiftPM shares no build products between packages.
- After an edit to the generator, `bin/guides check` took 23 s. With nothing to
  rebuild it took 12 s.
- On Linux (`swift:6.4-noble`, Ubuntu 24.04, one build job) the package built
  cold, passed its tests and wrote the site in 6 min on one run and 1 min 43 s
  on another.

## Rejected

- **Code in real files, shown by region** (this record's first
  recommendation). An editor completes and formats real files. But the author
  edits two files per change, and a guide is not readable in its source.
  With code in the Markdown, a formatting fault is reported but
  `swift format --in-place` cannot fix it, and the compiler's own snippet
  still numbers lines by the extracted file.
- **The samples as a target of the root package.** It saves the second
  compile of the samples. But the framework's `Package.swift` would list
  files that exist only after extraction, the samples would see `package`
  symbols an app cannot, and the generator needs the second build anyway,
  because its layouts are Cumulus templates.
- **Saga 4.0.0.** Active, but the extraction, the refusal of uncompiled code
  and the error mapping would be ours either way, and they are most of the
  work. It stays the fallback.
- **Publish, Ignite and Toucan.** Publish has had no push since 2024-07.
  Ignite's pages are mostly Swift code. Toucan has been quiet since 2026-05.

## Not covered yet

A code line that itself starts with `# ` cannot be shown. Search, previous
and next links, the visual design, and the order of the guides are later
issues. In the trial, two guides with a template at the same
view path are both named when either breaks, because swiftc names a template
by its view path alone.
