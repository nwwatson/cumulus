# 0098 — The guides toolchain: our own generator in `guides/`, showing regions of compiled files

**Status:** proposed · 2026-12-26 · M6, epic #560

The site is static and its generator is written in Swift (owner,
2026-12-17). This record settles which generator, how a compiled sample
reaches a page, and what the gate runs. It was written with a working trial:
`guides/` builds one page, `source/trial.md`, with two Swift samples and one
template sample. The trial page is not a guide. It goes away when the first
guide lands.

## What a guide's author writes

The sample is an ordinary file in the guide's own module, here
`guides/Samples/Trial/Post.swift`:

```swift
import CumulusData

// guide:begin model
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
}
// guide:end model
```

The guide, `guides/source/trial.md`, names the file and the region:

```markdown
## A model

@Sample(file: "Post.swift", region: "model")
```

`bin/guides check` compiles the sample and builds the site. When `Post.swift`
stops compiling, the compiler's own error is followed by the guide's line:

```
guide: guides/source/trial.md:10 shows Samples/Trial/Post.swift:9
```

**Rails analogue:** `RailsGuides::Generator`, which lives in the Rails
repository. **Divergence:** a Rails guide holds its code as text, so readers
find the drift. Here the compiler does.

## Decisions

1. **The generator is ours, on swift-markdown 0.9.0.** It is about 430 lines
   in `guides/Sources`. The layouts are Cumulus templates. Generated
   templates import CumulusData (ADR 0051), so the generator links the
   `Cumulus` product, not CumulusView alone as #560 expected.
2. **A sample is a file, or a marked region of one.** `@Sample` is a block
   directive, which swift-markdown parses natively. An unknown directive, a
   missing file or region, and Markdown the generator has no rule for are
   errors with a file and line.
3. **A fenced `swift`, `html`, `xml` or `rss` block is an error.** Otherwise
   a guide could show code nothing compiles. Shell and output blocks are
   allowed. How a guide shows code that is *meant* to fail is left to the
   guide-anatomy ADR.
4. **One module per guide**, under `guides/Samples/<Guide>`, with warnings
   as errors. Two guides can both declare a `Post`.
5. **`guides/` is its own package.** swift-markdown never enters the
   framework's graph, and a sample sees only the public API, as an app does.
6. **Highlighting happens at build time.** Swift is classified by
   swift-syntax (`SwiftIDEUtils`), templates by Cumulus's own `Lexer`. #560
   planned a browser script because it found no maintained Swift
   highlighter. swift-syntax is one, and the framework already depends on it.
7. **`bin/check` gains a guides step**, `bin/guides check`: lint, compile the
   samples, test the generator, build the site.
8. **A change that touches only `guides/` and docs-only paths runs only the
   guides step.** Without this, a typo fix in a guide runs the whole gate.
   Not built yet.
9. **No API reference in M6.** Guides explain; the `///` comments stay in the
   source. DocC can be added later without changing anything here.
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
- After an edit to the generator, `bin/guides check` took 23 s.
- On Linux (`swift:6.4-noble`, Ubuntu 24.04, one build job) the package built
  cold, passed its tests and wrote the site in 6 min.

## Rejected

- **Code written in the Markdown and extracted to compile.** One file per
  guide, and an error lands on the guide's line directly. But most samples
  need imports and surrounding code the page should not show, so the hidden
  parts end up in the Markdown anyway, with no editor support or
  swift-format.
- **The samples as a target of the root package.** It saves the second
  compile of the samples. But they would see `package` symbols an app cannot,
  and the generator needs the second build anyway, because its layouts are
  Cumulus templates.
- **Saga 4.0.0.** Active, but `@Sample`, the refusal of uncompiled code and
  the error mapping would be ours either way, and they are most of the work.
  It stays the fallback.
- **Publish, Ignite and Toucan.** Publish has had no push since 2024-07.
  Ignite's pages are mostly Swift code. Toucan has been quiet since 2026-05.

## Not covered yet

Search, previous and next links, the visual design, and the order of the
guides are later issues. In the trial, two guides with a template at the same
view path are both named when either breaks, because swiftc names a template
by its view path alone.
