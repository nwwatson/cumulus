# Cumulus — Product Requirements Document

**Version 0.1 · 2026-09-02 · Status: agreed baseline for development**

Cumulus is a batteries-included, Rails-style full-stack layer on top of Vapor. Vapor stays the HTTP/routing foundation; Cumulus supplies the conventions, generators, and subsystems that make a solo developer productive: an ODM on MongoDB, HTML-first compiled templates, Hotwire integration, Mongo-backed jobs and caching, mailers, an asset pipeline, and a CLI. It is a personal toolkit first — no API-stability promises, no community-adoption goals for v1. Every feature must be justified by the driving application; nothing lands speculatively.

## References

* The `prose` Ruby on Rails application is located at `../prose-rails`

## 1. Goals

1. Rebuild **Prose** (the existing Rails 8.1 blog/newsletter/membership application) on Cumulus, milestone by milestone, until the Swift version can replace the Rails version in production.
2. Reach a Rails-grade inner loop: `cumulus new`, `cumulus g scaffold post`, edit an HTML template, reload, see the change — with compile-time safety Rails cannot offer.
3. Keep deployment to **app + MongoDB, nothing else** (Solid-* philosophy: no Redis, no Node, no external cache).
4. Encode the development process itself (API-first design, TDD, lint, CI) so Claude Code sessions are productive and consistent in this repo.

### Non-goals (v1)

- Community OSS polish: semver discipline, RFC process, backwards compatibility. (A docs site was on this list; the owner added it as M6 on 2026-12-17. The rest stays out: the guides document one moving "edge" version, not releases.)
- SQL databases. No Fluent, no Postgres/SQLite adapter, no storage-agnostic abstraction layer. Mongo-native is the design center; a SQL adapter would be a future extraction, not a current constraint.
- API-only / JSON-first apps, GraphQL, gRPC.
- Windows. Platforms are macOS 15+ (development) and Linux/Ubuntu 24.04 (CI + deployment).
- A JavaScript build pipeline. Turbo/Stimulus are vendored; Tailwind runs via its standalone CLI.

## 2. The driving application

Prose is a Rails 8.1 app with: public posts/categories/tags/authors, RSS + sitemap + robots, threaded comments with moderation, loves, subscriber magic-link sessions, newsletters with segments/labels and scheduled sends (SendGrid), Stripe membership tiers with comped memberships and a revenue dashboard, admin with session auth + WebAuthn passkeys, post versioning with restore, scheduled publishing, AI chat per post (ruby_llm) with featured-image generation, an MCP endpoint, API tokens, traffic/growth analytics, Action Text rich text (lexxy editor), Active Storage attachments, Solid Queue/Cache/Cable, Turbo/Stimulus/Tailwind/importmap, Kamal deployment.

The port is a **vertical-slice ladder**: each milestone is a running, deployable subset of Prose. The framework grows exactly what the current slice demands. This inventory — not a feature wishlist — defines Cumulus's scope.

## 3. Architecture

One repository, one `Package.swift`, focused targets:

| Target | Contents | Rails analogue |
|---|---|---|
| `CumulusCore` | App boot, environment/config, routing conventions, controllers, strong params, flash, sessions, `Current`-style request context | railties + ActionController core |
| `CumulusData` | ODM on MongoKitten: models, typed queries, validations, callbacks, scopes, dirty tracking, index/data migrations, seeds | ActiveRecord (as ActiveDocument) |
| `CumulusView` | Template runtime: `HTMLBuffer`, `Template` protocol, components, layouts, helpers, Turbo stream builders | ActionView + ViewComponent |
| `CumulusTemplates` | The template compiler: lexer, parser, Swift codegen, diagnostics | (none — ERB is runtime) |
| `CumulusTemplatePlugin` | SwiftPM build-tool plugin invoking the compiler | — |
| `CumulusQueue` | Mongo-backed job queue: atomic claiming, retries, scheduled + recurring jobs, worker lifecycle | ActiveJob + Solid Queue |
| `CumulusMail` | Mailers (structs returning `Mail` values) rendering templates; pluggable delivery (SendGrid HTTP first, file/log for dev) | ActionMailer |
| `CumulusAssets` | Digest/fingerprint pipeline, importmap pinning, Tailwind CLI integration, vendored Turbo/Stimulus | Propshaft + importmap-rails |
| `cumulus` (executable) | CLI: `new`, `generate`, `db`, `routes`, `dev`, `test` wrappers | rails CLI + generators |
| `CumulusFixtures` | A miniature app used by integration tests | dummy app |

External dependencies: Vapor 4, MongoKitten 7, swift-argument-parser. That's the whole graph on purpose.

The Prose port lives in a **separate repo** created by `cumulus new prose`, consuming Cumulus via a local path dependency while both evolve. App code never leaks into framework targets; a framework gap discovered while porting becomes an issue/ADR, then a framework change, then app code.

## 4. Subsystem specifications

Each spec leads with the app-developer experience (the code someone writes in the Prose port), because that is the product. Implementation notes follow. Rails analogues are named; divergences are deliberate uses of Swift's compile-time machinery.

### 4.1 CumulusData — the ODM

Rails analogue: ActiveRecord. Divergence: document-native (embedded documents are a feature, not a workaround), macro-driven instead of runtime reflection, KeyPath-typed queries instead of strings.

```swift
@Model("posts")
struct Post {
  @ID var id: ObjectID
  var title: String
  var slug: String
  var summary: String?
  var body: RichText
  var status: Status = .draft          // Codable enum → BSON string
  var publishedAt: Date?
  @Embedded var seo: SEOSettings       // embedded document
  @References(Category.self) var categoryIDs: [ObjectID]
  @Timestamps var timestamps           // createdAt/updatedAt maintained by framework

  enum Status: String, Codable { case draft, scheduled, published }

  static var indexes: [Index] {
    Index(\.slug, unique: true)
    Index(\.status, \.publishedAt)
  }

  static var validations: [Validation<Post>] {
    Validate(\.title, .presence, .length(max: 200))
    Validate(\.slug, .presence, .format(#/[a-z0-9-]+/#), .uniqueness)
  }

  static var callbacks: Callbacks<Post> {
    BeforeSave { $0.slug = $0.slug.ifEmpty(then: $0.title.parameterized) }
    AfterCreate { post, ctx in try await ctx.enqueue(GenerateFeaturedImageJob(postID: post.id)) }
  }

  // Scopes are static query builders — composable, typed
  static var published: Query<Post> {
    `where`(\.status == .published, \.publishedAt <= .now).sort(\.publishedAt, .descending)
  }
}
```

Query DX:

```swift
let posts = try await Post.published.limit(10).all(on: db)
let post  = try await Post.find(slug: slug, on: db)           // findBy on unique index
let count = try await Post.where(\.categoryIDs.contains(cat.id)).count(on: db)
let stats = try await Post.aggregate(on: db) {                 // aggregation pipelines are first-class
  Match(\.status == .published)
  Group(by: \.categoryIDs) { Sum("count") }
}
```

Dirty tracking and partial updates: models loaded through the ODM carry a change set; `save()` issues `$set` on changed paths only. Migrations are **index migrations** (declarative, diffed against the live database by `cumulus db prepare`) plus **data migrations** (Swift types under `app/migrations`, run once per database in the order the app lists them, for backfills/renames; ADR 0119). `@Model` is a macro emitting Codable conformance, field metadata for KeyPath→BSON path mapping, and the dirty-tracking storage.

### 4.2 CumulusTemplates + CumulusView — HTML-first views

Rails analogue: ActionView/ERB + ViewComponent. Divergence: templates are HTML files **compiled to Swift** at build time (the Templ/HEEx model), so views are type-checked against models and props, and renaming a field breaks templates at compile time.

Agreed syntax (locked):

- `@template(post: Post, currentUser: User?)` header declares typed props; the compiler emits a struct conforming to `Template`.
- `{ expr }` interpolation, HTML-escaped by default. Raw output only via the `SafeHTML` type — there is no `raw()` in templates. That is the XSS policy.
- Control flow is literal Swift passed through: `@if let user = currentUser { … }`, `@for tag in post.tags { … }`, ternaries inside `{ }`. No second expression language.
- Components are templates invoked as capitalized tags with typed attributes: `<CommentRow comment={ comment } depth={ 0 } />`. Unknown component or wrong prop type = compile error.
- Layouts are declared: `@layout(Layouts.Public(title: post.title))`.
- Forms are plain HTML with `{ context.csrfTokenField }`; there is no form builder (ADR 0028).
- Generated Swift carries `#sourceLocation` pragmas so type errors point at the `.html` line.

The compiler is a library (lexer → parser → AST → codegen) driven by a SwiftPM build-tool plugin, with golden-file tests (template in → generated Swift + rendered HTML out). It is the single largest piece of framework infrastructure and gets its own milestone (M0). Editors treat templates as HTML: Tailwind IntelliSense, Emmet, and diffs keep working.

Known costs, accepted: bare `{`/`}` in HTML text need escaping; diagnostics quality is our responsibility; the plugin must cache aggressively so incremental builds stay fast.

### 4.3 CumulusCore — routing, controllers, request context

Rails analogue: ActionController + routes.rb. Divergence: routes are declared with result builders and verified against controller methods at compile time; strong params become typed `Draft`/`Params` structs, not a runtime filter.

```swift
struct Routes: RouteDefinition {
  var body: some Routes {
    Root(PostsController.index)
    Resources(PostsController.self, param: \.slug, only: [.index, .show]) {
      Resource(LovesController.self, only: [.create, .destroy])
      Resources(CommentsController.self, only: [.create, .update, .destroy])
    }
    Namespace("admin", middleware: RequireAdmin()) {
      Resources(Admin.PostsController.self)
    }
    Get("feed", FeedsController.index)
  }
}

struct PostsController: Controller {
  @Inject var db: Database

  func show(_ req: Request) async throws -> some ResponseEncodable {
    let post = try await Post.published.find(slug: req.params.slug, on: db)
    return render(PostsShow(post: post, comments: try await post.approvedComments(on: db)))
  }
}
```

Strong params: `cumulus g scaffold` generates a `Post.Draft` struct (subset of fields, all optional/defaulted) that forms decode into; mass assignment is impossible by construction. Filters/middleware compose in declaration order (`before`, `after`, per-namespace middleware). Sessions are app models found by a signed cookie (ADR 0029); `Current`-style request context (identity, request ID) flows through TaskLocals.

### 4.4 Hotwire + CumulusAssets

Adopted wholesale (locked): vendored Turbo + Stimulus served through importmap-style pinning; no Node anywhere. Server side provides `TurboStream` response builders (`.stream(.append("comments", CommentRow(...)), orRedirect: …)`, ADR 0063), automatic `Accept: text/vnd.turbo-stream.html` negotiation, and (M4+) a Turbo-Streams-over-WebSocket channel on Vapor's WebSocket support. Assets: Propshaft-equivalent digesting/fingerprinting with a `path(asset:)` helper; Tailwind standalone CLI wired into `cumulus dev` (watch) and release builds.

### 4.5 CumulusQueue, cache, CumulusMail

Locked: Mongo-backed, no Redis. Jobs are Codable structs claimed via atomic `findAndModify` under a lease, with configurable retries/backoff, and typed recurring schedules (`.everyMinute`, `.daily`, `.weekly`, `.monthly`, in UTC) replacing Prose's `publish_scheduled_posts` and `send_scheduled_newsletters` (Prose's `PrunePostVersionsJob` is never enqueued; post versions are pruned inline when one is created, #397). Delayed execution is internal (retries) until a caller needs it. Workers run inside `serve`, as Prose's run inside Puma; a dedicated worker container arrives with a second server (ADR 0040). A cache store (a TTL-indexed collection behind an ActiveSupport-style `cache.fetch(key, expiresIn:)`) is built when a port reads it; M4 measured Prose's two caching sites and found neither pays against compiled templates, so neither the store nor fragment caching is built yet (ADR 0068). Mailers are plain structs whose methods return `Mail` values rendered from the same templates (plus `.text.txt` parts); `deliverLater` queues the rendered mail, and delivery goes through a `MailDelivery` protocol — SendGrid HTTP for all mail in production (no SMTP), file/log/recording adapters in development and test. Absolute URLs come from one `app.cumulus.baseURL` setting (ADR 0042).

### 4.6 CLI and generators

`cumulus new <app>` produces a runnable app (bin/setup, Dockerfile, importmap, Tailwind, dev/test/prod config, CI workflow). `cumulus g model|controller|scaffold|job|mailer|migration` generate model + templates + controller + routes entry + tests, following the conventions above. `cumulus db prepare|migrate|seed`, `cumulus routes`, `cumulus dev` (server + Tailwind watch + worker), `cumulus test`. Built on swift-argument-parser; generators are templated files checked by generator tests (generate into temp dir → `swift build` must pass).

### 4.7 Auth

Rails-8-style: auth is **generated into the app**, not hidden in the framework. `cumulus g auth` emits users, sessions and bcrypt sign-in; the framework supplies primitives (signed cookies, token generation, flash, CSRF). Identity is app code (`Current.user`), and there is no password reset, because Prose has none (ADR 0029). Prose additions arrive on the ladder: subscriber magic-link sessions (M3), WebAuthn passkeys via the swift-webauthn library (M5).

## 5. Milestone ladder

Every milestone ends with a running, deployable artifact and a demo script. Acceptance criteria are listed per milestone; CI green (macOS + Linux + Mongo integration + golden files) is implicit in all of them.

**M0 — Compiler + skeleton (framework only).** Template compiler handles the locked syntax end-to-end with golden tests; `cumulus new hello` builds and serves a compiled-template page with a layout and one component; CI pipeline live. *Accept: clone → bin/setup → cumulus dev → edited template rebuilds and renders.*

**M1 — Public Prose, read-only.** ODM reads (models, scopes, finds, aggregation for the archive), routing/controllers, layouts/components for public pages, assets + Tailwind, feeds/sitemap/robots, pages catch-all, and **seeds** (`cumulus db seed`) with a development data set — the Rails Prose database has no content to export (#127), so the seeded set is what M1 serves and demos. (M1 first built a SQLite→Mongo importer, #122; it never ran against real content and #476 removed it.) Deployed behind a Dockerfile. *Accept: prose-swift serves the seeded development content read-only in production-shaped deployment, every public route checked from inside the container.*

**M2 — Admin CRUD.** Generated auth (sessions + bcrypt), admin namespace, post CRUD with plain HTML forms (ADR 0028), Draft/strong-params structs, validations + error rendering, flash, slugs, dirty-tracked partial updates, index migrations in anger. *Accept: write and publish a post through the Swift admin.*

**M3 — Jobs, mail, subscribers.** CumulusQueue + recurring jobs, CumulusMail + SendGrid, subscriber signup/magic-link sessions, unsubscribe, newsletter composition + scheduled sends to segments, scheduled post publishing. *Accept: a scheduled newsletter reaches a real inbox from the Swift app.*

**M4 — Interactivity.** Comments (threaded, moderated) and loves via Turbo streams; comment-reply notification mail; caching layer; post versioning with restore. *Accept: comment/love flows work without full page loads; version restore works.*

**M5 — The long tail.** Stripe memberships (stripe-kit or raw HTTP), revenue/growth/traffic dashboards, API tokens, passkeys, Active-Storage-equivalent file attachments + image variants, rich-text editing story, AI chat + featured images (direct Anthropic/OpenAI HTTP), MCP endpoint (Swift MCP SDK), Kamal-style deploy polish; a parity inventory against the Rails site and a first production deploy before cutover (moved here from M1, #127); nothing is imported, because Prose never ran in production (owner, 2026-12-15, #476). *Accept: Rails Prose can be turned off.*

**M6 — Cumulus Guides.** A documentation site in the shape of guides.rubyonrails.org: a Getting Started guide that builds a small blog from `cumulus new` to a deployed app, then one guide per subsystem (ODM basics, queries, validations and callbacks, migrations and indexes, the template language, layouts and components, forms, routing, controllers, sessions and auth, Turbo, assets, jobs, mail, testing, security, the CLI and generators, configuring, deploying), an index page, and per-guide navigation. Every Swift and template sample in a guide is compiled by `bin/check`, so a guide cannot drift from the framework it describes; this is the deliberate divergence from Rails, whose guides are prose checked by readers. The site is built by a static site generator written in Swift, from Markdown sources, and published as static files (owner, 2026-12-17): the whole toolchain stays in Swift, it is not a running Cumulus app, and Cumulus gains no static-export feature for it. Recommended (2026-12-17, to be confirmed by the ADR): a small generator of our own on swiftlang's swift-markdown, rendering its layouts with Cumulus templates, with Saga as the fallback and GitHub Pages as the host. Which Swift generator, how it pulls compiled samples into a page, where the static files are hosted, and whether an API reference (DocC) ships alongside are decided by the milestone's first design issue and recorded as an ADR. The generator and anything it needs stay outside the root `Package.swift`'s framework targets. Added by the owner on 2026-12-17, after M5; epic #560. *Accept: a reader on a clean machine follows Getting Started to a running blog without help, the site is published, and every guide sample builds in `bin/check`.*

Sequencing rule: within a milestone, framework work is pulled by app need — port the app page first, hit the gap, fix the framework, continue. M6 has no Prose page to port, so the guides pull it instead. A guide documents only what exists. When a guide cannot be written honestly because the framework is awkward or missing something, that becomes a `kind:gap` issue, the framework is fixed, and the guide continues. No feature is built only to make a guide read better.

## 6. Ecosystem gaps and risks (named honestly)

- **Template compiler is the critical path.** Lexer/parser/codegen with good diagnostics is weeks, not days; everything downstream renders through it. Mitigation: M0 is exactly this, with golden tests before any Prose porting.
- **Rich text.** Action Text + lexxy have no Swift equivalent. Plan: keep a JS editor (lexxy or Trix) client-side; store its HTML output with sanitization server-side (need a Swift HTML sanitizer — likely a small allowlist sanitizer of our own; built and audited in M2, before #218 stores admin HTML; moved from M5 by #215).
- **Image processing.** No mature Swift libvips binding. Options at M5: shell out to vips/imagemagick in the container, or a thin C wrapper. Defer variants until then; store originals only in M1–M4.
- **MongoKitten bus factor.** Single-maintainer OSS. Mitigation: ODM isolates it behind CumulusData; the official mongo-swift-driver was the intended fallback but was archived 2023-08-28; see ADR 0015 for the audited boundary and the real fallback options.
- **Macro build cost.** Swift macros + a build plugin add compile time; budget for it in the fixture app and keep the plugin's dependency tracking correct, or the inner loop dies.
- **WebSocket Turbo streams** (M4+) — Vapor's WebSocket support is solid but the Action-Cable-equivalent protocol/bookkeeping is ours.
- **Solo-project scope risk.** The ladder and the "no feature without a Prose need" rule are the guardrails; the agentic workflow enforces them (every PR names its milestone).

## 7. Tooling, CI, agentic workflow

**Toolchain (locked):** Swift 6.2+, strict concurrency in all targets, macOS 15+ / Ubuntu 24.04. Swift Testing (`@Test`/`#expect`) everywhere; ODM and queue tests run against a real MongoDB (localhost in dev, `mongo:8` service in CI); template compiler has golden-file tests; generator tests build their output. Formatting: `swift format` with a checked-in `.swift-format`; `lint` job fails CI on drift. No SwiftLint until a missed rule earns it.

**CI (GitHub Actions):** jobs — `lint` (swift-format check), `test-macos` (build + test), `test-linux` (Ubuntu 24.04 container, `mongo:8` service, build + test). PRs to `main` require all three; `main` is protected even solo.

**Agentic workflow:** CLAUDE.md is the constitution: propose the app-developer API before implementation; name the Rails analogue and the deliberate divergence; no speculative features; strict concurrency idioms; Swift Testing patterns. Commands: `/design-api` (DX sketch + ADR before code), `/tdd` (red-green loop), `/golden` (add/refresh compiler golden files), `/port` (translate a Prose Ruby file, flagging framework gaps), `/preflight` (format + build + test before commit). A `cumulus-conventions` repo skill teaches the template syntax and ODM idioms to every session. Decisions land as ADRs in `docs/adr/`.

## 8. Open questions (deliberately deferred)

1. Hot reload ambition: is `cumulus dev` rebuild-and-restart (fine to start) or do we chase state-preserving reload later?
2. Config format for apps: Swift code, env-only, or a small YAML? (Leaning: Swift + env, no YAML.)
3. i18n: Prose doesn't need it; leave entirely out until something does.
4. Multi-database / transactions: Mongo multi-doc transactions exist — expose them, or design around single-document atomicity? (Leaning: expose a `withTransaction` escape hatch, design models to rarely need it.)
5. The Prose SQLite importer: one-shot script in the app repo, or a `cumulus import` framework feature? (Leaning: app-repo script; it dies after the migration.) Resolved: app-repo script (#122), deleted unused by #476.
