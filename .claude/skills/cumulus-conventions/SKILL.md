---
name: cumulus-conventions
description: Cumulus framework idioms — template language syntax, ODM patterns, controller/routing conventions, and testing rules. Use when writing or reviewing any Swift or .html template code in the cumulus repo or an app built on it (e.g. the Prose port).
---

# Cumulus conventions

Authoritative sources: docs/PRD.md (scope, subsystem specs), docs/adr/
(settled decisions), CLAUDE.md (workflow). This skill is the quick idiom
reference so generated code matches the house style.

## Template language (see ADR 0002 for syntax, ADR 0004 and ADR 0009 for slots)

Files are HTML-first, compiled to Swift. Anatomy:

```html
@template(post: Post, currentUser: User?)
@layout(Layouts.Public(title: post.title))

<article>
  <h1>{ post.title }</h1>                      <!-- escaped, always -->
  @if let user = currentUser {
    <p>Hi { user.name }</p>
  }
  @for tag in post.tags {
    <a href={ tagPath(tag) }>{ tag.name }</a>
  }
  <CommentRow comment={ comment } depth={ 0 } />   <!-- component: capitalized tag, typed attrs -->
  { post.body.html }                           <!-- SafeHTML value renders raw BY TYPE -->
</article>
```

Wrapping templates — layouts and components that take content — declare a slot
and render it. There is no separate layout language: it is the same anatomy.

```html
<!-- app/views/layouts/public.html -->
@template(title: String, children: Slot)
<!DOCTYPE html>
<html>
  <head><title>{ title }</title></head>
  <body><main class="site-main">@children</main></body>   <!-- @children, not { children } -->
</html>

<!-- app/views/components/card.html -->
@template(title: String, children: Slot)
<section class="card"><h2>{ title }</h2><div class="card__body">@children</div></section>
```

Calling them: `@layout(Layouts.Public(title: post.title))` in the page header
supplies the body; `<Card title="Recent">…</Card>` supplies the children.
`<Card title="Empty" />` is legal and renders an empty slot. Passing children
to a component that declares none is a compile error.

A layout can also take *named* slots — Rails' `yield :head` /
`content_for :head` (ADR 0009). The layout declares each as `name: Slot?` and
renders it with `@slot(name)`; the page fills it with `@fill(name) { … }`
between its `@layout(…)` and its markup:

```html
<!-- app/views/layouts/public.html -->
@template(title: String, head: Slot?, sidebar: Slot?, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <title>{ title }</title>
    @slot(head)                                     <!-- renders nothing when unfilled -->
  </head>
  <body>
    @if let sidebar { <aside>@slot(sidebar)</aside> }   <!-- content_for?(:sidebar) -->
    <main class="site-main">@children</main>
  </body>
</html>

<!-- app/views/posts/show.html -->
@template(post: Post)
@layout(Layouts.Public(title: post.title))
@fill(head) {
  <meta name="description" content={ post.summary }>
  <link rel="canonical" href={ post.url }>
}
<article><h1>{ post.title }</h1></article>
```

Rules that must hold in every template you write:
- `{ expr }` is Swift, HTML-escaped unless the value is `SafeHTML`. There is
  no raw()/unsafe helper — if you need raw output, the value's type must be
  SafeHTML (sanitized upstream).
- A `SafeHTML` (or `SafeHTML?`) in `<title>` or `<textarea>` content or in an
  attribute value (`title="{ x }"`, `value={ x }`) is a compile error at the
  template line (ADR 0038): trusted markup there would end the region it
  sits in. Write `{ post.bodyHTML.value }` (`?.value` for an optional) to show
  the markup as text. Element text and `<noscript>` content keep `SafeHTML`
  raw.
- Outside `<style>` (below), `{ }` accepts `String`, `SafeHTML`, anything
  `CustomStringConvertible` (`Int`, `Double`, `Bool`, `Date`, `UUID`, …), and
  optionals of those; `nil` renders nothing. Inside `<style>` only a
  `SafeCSS?` is accepted as an optional. A model or a raw-value enum does NOT
  compile — spell out the field (`{ post.title }`, `{ post.status.rawValue }`).
- `name={ expr }` on an ordinary tag is quoted for you — codegen emits
  `name="…"` because escaping alone cannot make an unquoted value safe. A
  value longer than one expression must be written quoted:
  `href="{ base }/posts"`, `class="tag { tag.slug }"`. An interpolation
  anywhere else inside a tag (`<div { attrs }>`, `href=/t/{ slug }`) is a
  compile error; for a conditional attribute put the *whole* `name={ expr }`
  inside the `@if` (`<a @if tag.isNew { data-new={ tag.slug } }>`), or the
  `@if` inside the quotes.
- A directive whose arms leave a tag in different places
  (`<a @if x { href=" } @else { href= }`) makes any interpolation after it a
  compile error: codegen scans every arm and only one of them runs, so the
  markup around that interpolation is unknowable. The same goes for a loop
  whose body leaves the markup somewhere other than where it entered
  (`@for i in xs { <b title=" }`) — everything after such a loop is
  unknowable, because the body runs again from where it stopped. Make every
  arm, and every loop body, leave the tag in the same place.
- An element name is never an interpolation. `<{ tag }>` and `<h{ level }>`
  are compile errors — escaping cannot make that position safe — so write the
  tags out and choose between them with `@if` or `@switch`.
- `{ expr }` is a compile error inside an HTML comment (`<!-- … -->`, and
  `<!DOCTYPE>`/`<?…>`), inside `<script>` (HTML or inline SVG) and inside
  `<![CDATA[`: a runtime value could finish the closer together with the text
  after it. Pass a value to a script through a `data-` attribute the script
  reads — `<html data-theme-mode={ mode }>` read with
  `document.documentElement.dataset.themeMode`, or a Stimulus
  `data-*-value={ … }` — exactly as Prose's controllers do. Inside `<title>`
  and `<textarea>` it is legal where nothing before it in the element looks
  like a tag or a quote (`<title>{ title }</title>`); write `src="{ x }"`
  rather than `src={ x }` inside `<noscript>`. Inside `<xmp>`, `<iframe>`,
  `<noembed>`, `<noframes>` and `<plaintext>` it is a compile error (an
  attribute on the tag, `<iframe src={ url }>`, is fine).
- Inside `<style>` a value must be `SafeCSS` or a number (ADR 0021): a
  browser never entity-decodes `<style>`, so `{ }` there compiles to
  `buffer.css(…)`, not the escaping `text`. Validate the value in the model
  and wrap it once, `SafeCSS(trusted: "\"\(name)\", Georgia, serif")`
  (Rails: `tag.style(css.html_safe)`); a `String`, `SafeHTML` or `Bool` there
  is a compile error at the template line naming `SafeCSS(trusted:)`. The
  escaped alternative is an attribute, `style="font-family: { x }"`, which
  takes any value. Every `</` a `SafeCSS` holds is written `<\/`. CSS braces
  in a template are written `\{ \}`:
  `<style>:root \{ --font: { font }; \}</style>`. An optional number or
  string (`Double?`, `Int?`, `String?`) is not accepted inside `<style>` —
  swiftc reports `no exact matches in call to instance method 'css'` (or a
  `SafeCSS?` conversion error for `String?`); unwrap it with `??` or
  `@if let`.
- Control flow is literal Swift after `@` (`@if let`, `@for … where`,
  ternaries inside braces). Never invent template-only syntax.
- `@case` and `@default` live directly inside a `@switch` block — nothing but
  whitespace may sit between `@switch x {` and its first `@case` — and
  `@template` props take no default values (`@template(limit: Int)`, never
  `= 10`); both are what Swift itself forces on the generated code.
- Literal `{` `}` in text must be written `\{` `\}`.
- A view's Swift type is its path in UpperCamelCase: `posts/show.html` becomes
  `PostsShow`, constructed with its props and handed to `render`
  (`render(PostsShow(post: post))`). A leading
  `components/` is dropped, so a component is named by the rest of its path:
  `components/card.html` is `Card` (`<Card …>`), `components/comment_row.html`
  is `CommentRow`, `components/forms/field.html` is `FormsField`. A leading
  `layouts/` names the rest of the path inside the `Layouts` namespace
  CumulusView declares: `layouts/public.html` is `Layouts.Public`
  (`@layout(Layouts.Public(…))`), `layouts/admin/base.html` is
  `Layouts.AdminBase` — flat, no `Layouts.Admin.Base`. Never write an
  `enum Layouts { typealias … }` in an app; codegen emits
  `extension Layouts { struct Public … }` itself. Only the first segment is
  special, and only spelled exactly `components/` or `layouts/`
  (`admin/components/x.html` is `AdminComponentsX`, `admin/layouts/x.html` is
  `AdminLayoutsX`); don't name a view `layouts.html` or a directory `Layouts/`.
  The full rule is ADR 0007.
- Components = other templates, invoked as capitalized tags; props are typed;
  prefer a component over any repeated markup. `<Card title="x" limit={ 3 } />`
  compiles to `Card(title: "x", limit: 3).render(into: &buffer, context: context)`
  and a body becomes a trailing `children: Slot { … }` argument, so Swift
  itself reports an unknown component, a wrong or missing prop, and children
  passed to a slotless component at the tag's line.
- Write a component's attributes in the order its `@template` header declares
  them (`limit` before `title` if the header does) — Swift's memberwise init
  takes labels in declaration order and says `argument 'limit' must precede
  argument 'title'` otherwise. A literal attribute is a plain `String`, verbatim
  (`title="A &amp; B"` is six characters of `&amp;`, not `&`); anything dynamic
  is `title={ "Hi \(name)" }`. `<Card></Card>` is the same as `<Card />`. A tag
  that spans several lines is one Swift statement under its opening `<`, so
  Swift's errors about any of its attributes (wrong type, unknown prop, out of
  order) are reported at that line, not the attribute's own line; the template
  compiler's own diagnostics (a missing value, a digit-leading name) still point
  at the attribute itself.
- A component tag sits in element content only — the same places `@children`
  may (below) — and never inside a comment: delete a tag rather than commenting
  it out. `children` is not an attribute (`<Card children={ x } />` is an
  error); put the content between the tags.
- There are no view helpers for paragraphs, plurals or dates (ADR 0109):
  `<div style="white-space: pre-line">{ post.body }</div>` keeps a plain
  text's line breaks (the scaffold writes this for a `text` field),
  `{ n } { n == 1 ? "comment" : "comments" }` a count, and
  `{ post.createdAt.formatted(date: .long, time: .omitted) }` a date, in the
  server's locale and time zone.
- Forms are plain HTML (ADR 0028): put `{ context.csrfTokenField }` first,
  and type each `name` to match its `Draft` field. Every form needs a round-trip
  test, because a misspelt optional field erases its stored value. In a
  `<textarea>`, write `{ post.bodyHTML.value }` — the `SafeHTML` itself does
  not compile there (ADR 0038) — and put the value on the line after the tag. A select must offer the stored value.
  A date is `<input type="datetime-local" step="1" name="publishedAt"
  value={ post.publishedAt?.datetimeLocal }>` — UTC, with seconds, which
  `req.form` reads back. A day only is `<input type="date" name="subscribedAfter"
  value={ segment.subscribedAfter?.dateValue }>` — `req.form` reads
  `2026-12-04` into the same `Date` field as midnight UTC (ADR 0058). The round-trip test (CumulusTesting's
  `RenderedForm`, in `AppTests`) renders the page with every field set, every
  box checked and no select on its first option:

  ```swift
  let html = AdminPostsEdit(post: .filled, savedSlug: "s", categories: [.filled], errors: [])
      .renderedHTML(context: RenderContext(csrfToken: "test"))
  let form = try RenderedForm(html, id: "post_form")
  let draft = try form.decode(Post.Draft.self)          // req.form's decoder
  #expect(form.unsetFields(of: draft).isEmpty)          // nil optionals, false Bools
  #expect(form["authenticity_token"] == "test")
  var saved = Post.filled; saved.apply(draft); #expect(saved == .filled)
  ```

  Add a fixture with one box checked and one not, so swapped checkbox names
  show. `RenderedForm` reads fields only; a request test's token comes from
  `TestBrowser`.
  An upload form (`enctype="multipart/form-data"`, file inputs) reads the same
  way: a file input decodes as left empty (`nil`), and one in a form without
  the enctype throws (ADR 0085).
- A template that wraps content declares `children: Slot` in its header and
  renders it with `@children` — same rule in layouts and components. Reserved
  prop names (no `@template(…)` prop may take one, whatever its type):
  `children` (must be typed `Slot`), `layout` (the generated `render` uses it
  for `@layout(…)`'s value), and `buffer` and `context` (`render(into buffer:
  inout HTMLBuffer, context: RenderContext)`'s own parameters, declared in
  every generated template). `render` is *not* reserved — the generated
  method's full name, `render(into:context:)`, does not collide with a prop
  named `render`. Every other Swift keyword (`self`, `Self`, `init`, …) is
  refused by `swiftc` itself, on the template's header line, not by the
  template compiler. The full rule is ADR 0008.
- `@children` sits in element content only — not in an attribute value (even
  a quoted one, where `{ expr }` is fine), a tag, a comment, `<script>`, or a
  text element such as `<title>`, `<textarea>`, `<style>` or `<noscript>`, and
  not after an `@if` or `@switch` whose arms leave the markup in different
  places, and not inside, or after, a loop whose body leaves the markup
  somewhere else.
  A `children: Slot` template conforms to `Layout`, and its init's last
  parameter is `children: Slot = .empty`. Everything in a page that uses
  `@layout(…)` — including markup written above the `@layout` line — renders
  inside the layout's `@children`, as ERB's `yield` does. The full rule is
  ADR 0008.
- A named slot is a prop typed exactly `Slot?` (`head: Slot?` — never plain
  `Slot`, which only `children` may be, and not `Optional<Slot>`). Render it
  with `@slot(head)` wherever `@children` may sit (same placement rule); an
  unfilled slot renders nothing, and `@if let head { … @slot(head) … }` wraps
  it only when filled. Fill it with `@fill(head) { … }` at the top level of
  the page, after `@layout(…)` and before any markup — whitespace and
  `<!-- -->` comments between fills are fine. Content that depends on a
  condition goes *inside* the fill (`@fill(actions) { @if post.isPersisted {
  … } }`), never a fill inside an `@if`, a loop or the body. Filling a slot
  twice, `@fill(children)`, `@slot(children)` (write `@children`), a fill in a
  file with no `@layout`, and a fill inside a component body are
  template-compiler errors; filling a slot the layout does not declare is a
  Swift error at the `@fill` line. A slot is also an ordinary value: pass it
  on as `@layout(Layouts.Public(title: t, head: head))` or
  `<Card header={ header } />`. A nested layout adds to its caller's slot with
  `@fill(head) { @slot(head) <meta …> }`. A declared slot that is never
  rendered or passed on is a warning. `@slot(head)` compiles to
  `(head as Slot?)?.render(…)`, which reads an `@if let head` binding when one
  is in scope (ADR 0014). The full rule is ADR 0009.

### Non-HTML templates (ADR 0012)

The same language writes XML and plain text; the file extension picks the
type, the buffer and the `Content-Type` (Rails: `index.xml.builder`,
`index.text.erb`):

| Extension | Compiles to | Buffer | `Content-Type` |
|---|---|---|---|
| `.html` | `Template` | `HTMLBuffer` | `text/html; charset=utf-8` |
| `.xml` | `XMLTemplate` (`mediaType == .xml`) | `XMLBuffer` | `application/xml; charset=utf-8` |
| `.rss` | `XMLTemplate` (`mediaType == .rss`) | `XMLBuffer` | `application/rss+xml; charset=utf-8` |
| `.txt` | `TextTemplate` | `TextBuffer` | `text/plain; charset=utf-8` |

```html
<!-- app/views/robots/index.txt → RobotsIndex: TextTemplate -->
@template(blockCrawlers: Bool, sitemapURL: String)
User-agent: *
@if blockCrawlers {
Disallow: /
} @else {
Allow: /
}

Sitemap: { sitemapURL }
```

- The type is the view path minus its extension: `feeds/index.rss` is
  `FeedsIndex`, `robots/index.txt` is `RobotsIndex`. So `feeds/index.html` and
  `feeds/index.rss` cannot coexist — both name `FeedsIndex`, and the build
  fails naming both files. There is no `as:` and no `Accept` negotiation: a
  route serves one format.
- In XML, `{ }` escapes with the HTML five-entity escaper and replaces each
  character XML 1.0 forbids (U+0000–U+0008, U+000B, U+000C, U+000E–U+001F,
  U+FFFE, U+FFFF) with U+FFFD, as Builder does (ADR 0022), so the result is
  well-formed. Literals (`raw`) and `.txt` output are not touched.
  `SafeHTML` does not reach an `XMLBuffer`: `{ post.bodyHTML }` in a `.rss`
  does not compile; write `{ post.bodyHTML.value }`, which escapes (an HTML
  body in `<content:encoded>` renders `&lt;p&gt;…`, entities double-escaped
  on purpose). There is no `SafeXML` and no raw door beyond literals. In
  `.txt`, `{ }` appends verbatim — a URL's `&` stays `&`.
- Whitespace differs from HTML. The line break ending the `@template(…)` line
  is not output, so `<?xml` on line 2 is byte 0. A line holding only
  directive syntax (`@if … {`, `} @else {`, `@for … {`, `@switch … {`,
  `@case …`, `@default`, `}`, plus indentation) vanishes with its line break
  — Erubi's `trim`. A line holding `{ x }` stays, even alone; blank lines and
  the file's final newline stay; CRLF trims the same way. HTML keeps today's
  whitespace.
- `.xml`/`.rss` use the HTML markup scanner unchanged: the `<?xml …?>`
  prolog, namespaced names (`dc:creator`) and self-closing elements are fine;
  `{ }` inside `<?xml …?>` is an error (write the prolog literally);
  attribute rules are HTML's (`href="{ base }/feed"`). A capitalised tag is a
  component call, and components are HTML-only — so capitalised XML element
  names are unavailable. `.txt` has the scanner off: `<` and capitalised
  words are literal; `@`-directives, `{ }` and `\{` `\}` work as in HTML.
- Components, `@layout`, `@children`, `@slot`/`@fill` and `Slot` props are
  HTML-only: each is a template-compiler error in `.xml`/`.rss`/`.txt`, and so
  is any non-HTML file under `components/` or `layouts/`.
- In tests, `FeedsIndex(…).renderedXML()` and `RobotsIndex(…).renderedText()`
  return the response's exact bytes, beside `renderedHTML()`. There is no
  framework date helper — an RFC 822 date is app code.

### How templates get compiled

A target opts in with one line in `Package.swift` —
`plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]` — and
never registers a view by hand. The plugin runs `cumulus-template-compiler`
once per template in the target — every `.html`, `.xml`, `.rss` and `.txt`
under `views/`, matched by exact lower-case extension (ADR 0012); editing one
template re-runs only its command.
The views root is the first `views` directory under the target's directory, and
the view path minus its extension names the type (`app/views/posts/show.html` →
`posts/show.html` → `PostsShow`; the generated file is `PostsShow.swift` in the
plugin's work directory, so same-named views in different directories coexist,
ADR 0020), so an app target's `path:` must contain
`views/`; an `.html` outside any `views/` fails the build, while an `.xml`,
`.rss` or `.txt` outside `views/` is ignored (those are routinely fixtures and
resources). Two views naming one type — `feeds/index.html` beside
`feeds/index.rss`, or names that differ only by case (`NotesRSS`, `NotesRss`) —
fail the build with an error naming both files and the type. A template is
reported under two names on purpose: the compiler's own errors carry the real
absolute path (clickable), while swiftc's errors inside a `{ expr }` carry the
dotted view path (`posts.show.html:2:`), because a real path makes swiftc warn
about a conflicting `#fileID` for every pair of views sharing a file name
(`PragmaFileName`).

Every generated file imports `Foundation`, `CumulusData` and `CumulusView`
— a fixed set, no `@import` directive (ADR 0051) — so a template names
`Date`, `Calendar` or `ObjectID` directly: take the controller's batched
`[ObjectID: Identity]` map as a prop rather than pre-resolving it into a
helper struct. A template also names `Attachment` (CumulusCore's), which
CumulusData re-exports as that one name (ADR 0086). A target that applies the plugin must link CumulusData
(the `Cumulus` product does).

## ODM idioms (CumulusData, see ADR 0001 and ADR 0013)

- Models are structs: `@Model("posts") struct Post { var id: ObjectID; … }`.
  `id` maps to `_id` by convention — there is no `@ID`. Declared defaults
  (`var featured = false`) apply when a stored document lacks the key, so a
  new defaulted field needs no backfill. `id` may be declared
  `var id: ObjectID = ObjectID()`; that default is for new values only —
  decoding a document without `_id` still throws.
- Embedded documents: mark the *type* `@Embedded struct Typography { … }` and
  hold it non-optionally (`var typography: Typography`); its fields query as
  `\.typography.headingFont`. PREFER embedding over references when data is
  owned and read together (document-native, not normalized-SQL thinking).
- Queries are KeyPath-typed values: `Post.where(\.featured == true)`,
  `.in(\.status, [.published, .scheduled])`, `.contains(\.tagIDs, id)`,
  `.containsAny`, `.exists`, `.or(…)`, and a literal substring of a `String`
  field, `.contains(\.title, q, caseSensitive: false)` (Rails `LIKE '%q%'`,
  ADR 0059; admin lists only, public search is `text`). Never `\.status.in(…)` — a key-path
  literal swallows the call and it does not compile. No string field names.
  Only stored fields: a computed property, a path through an optional
  embedded value or an `EncryptedString` compiles, and the query then throws
  `UnqueryableField` when it runs (ADR 0111).
- Scopes are computed `static var`s returning `Query<Self>` — never
  `static let` (it would freeze `.now`). Write `Post.where(…)` inside them.
- Boot: `try await app.cumulus.database.connect()` first in `configure`
  (#103). It reads `MONGO_URL`; development falls back to
  `mongodb://localhost:27017/<app>_development`, testing reads
  `CUMULUS_TEST_MONGO_URL` else `<app>_test` (never `MONGO_URL`), and every
  other environment refuses to boot without it. Connecting twice throws
  `DatabaseError.alreadyConnected`. `req.db` traps if `connect()` never ran;
  boot code and tests read `app.cumulus.database.current`.
- Terminals take the database explicitly: `all(on:)`, `first(on:)`,
  `find(\.slug, slug, on:)` (throws `ModelNotFound` → 404), `count(on:)`,
  `exists(on:)`, `count(groupedBy:on:)`. Controllers use `req.db`.
- References are plain ids (`categoryID: ObjectID?`, `tagIDs: [ObjectID]`)
  with a one-line hand-written accessor (`var tags: Query<Tag> {
  Tag.where(.in(\.id, tagIDs)) }`). Nothing loads lazily; batch a listing's
  references with one `where(.in(\.id, ids))` query and `.byID()`.
- Timestamps are plain `createdAt`/`updatedAt: Date` fields, recognised by
  name. M1 never writes them; M2's save maintains them.
- Indexes: `static var indexes: [Index<Self>] { [Index(\.slug, unique:
  true), .text(\.title, \.bodyPlain, weights: [\.title: 10]), …] }` (at
  most one `.text` per collection); only `cumulus db prepare` creates them. Register models in
  `app.cumulus.models`. `db prepare` is idempotent and never drops an index
  without `--prune` (undeclared) or `--force` (conflicting, data-affecting);
  `--check` is the deploy gate (exit 1 when anything would change). Generated
  startup paths (`bin/setup`, the container entrypoint) run it plain — the
  flags are a hand-run after the old version has drained. `App serve` in
  development logs one warning while a declared index is missing (#663).
  Output contract: `docs/cli/db-prepare-output.md`.
- Text search: `query.text(q)` is a filter that keeps the query's sort
  (`Post.byPublicationDate.text(q)` is newest-first); a blank `q` matches
  nothing without a round trip; every token must match; there is no
  relevance sort in M1 (ADR 0016). The model must declare a `.text` index.
- Seeds (ADR 0025): one `@Sendable func seeds(_ app: Application, _ db:
  Database) async throws` in `app/config/seeds.swift`, registered as
  `app.cumulus.seeds = seeds`. Write every record with
  `Post.where(\.slug == s).firstOrInsert(on: db) { Post(…) }` — find, else
  insert; never updates (drop the dev database to reseed); throws
  `SeedMismatch` when the made document does not match its own query. Take
  references from the *returned* document. `cumulus db seed` / `App db seed`
  prints `seeded: <collection> <n>, …`, creates no indexes, and refuses
  production without `--allow-production`. Output contract:
  `docs/cli/db-seed-output.md`.
- Writes (ADR 0026): `var post = …; try await post.create(on: db)` inserts
  and stamps `createdAt`/`updatedAt` (throws `InsertFailed`);
  `post.save(on: db)` replaces the whole document by `_id` and stamps
  `updatedAt` (throws `UpdateFailed` on a refused write, `ModelNotFound` when
  the `_id` is not stored — it never upserts); `post.delete(on: db)` is
  silent when the document is gone, and returns a discardable `Bool`, `true`
  only when this call removed the document (ADR 0067; `try?` needs
  `_ =`). `insert(on:)` writes verbatim, no stamping and no validations
  (imports, seeds).
- Reading a few fields (ADR 0102): `Post.live.pluck(\.id, on: db)` is
  `[ObjectID]`, `pluck(\.id, \.lovesCount, on: db)` is `[(ObjectID, Int)]`.
  Use it instead of `all(on:).map` when the rest of the document is unused.
  Sort, `skip` and `limit` apply; a missing key reads as the declared default.
- Bulk writes and walks (ADR 0046): `Query.updateAll(.set(\.x, to: v), …,
  on: db)` sends one `updateMany` and returns the **matched** count, so a
  conditional update is the claim idiom (`if claimed == 1`). It skips
  validations, hooks and timestamps (set `\.updatedAt` yourself); `nil`
  unsets the field; `skip`/`limit` on the query throws `InvalidQuery`, as
  does any mistake in a query that compiles (ADR 0112).
  `.increment(\.lovesCount, by: 1)` is an atomic `$inc` on an `Int` field
  (ADR 0066); a negative `by:` decrements, and the counter belongs in
  `readonlyFields`. `batches(of:on:)`
  (`[M]` per batch) and `each(batchSize:on:)` (one `M` at a time) walk by
  `_id` ascending, replacing the query's sort, one fresh query per batch —
  use them in jobs instead of `all(on:)` over an audience.
- Bulk deletes (ADR 0100): `PostView.where(\.postID == id).deleteAll(on: db)`
  sends one `delete` and returns the count removed. No hooks, no cascade and
  **no attached file is purged**: a model with an `Attachment` keeps a loop.
  With no conditions it throws `DeleteAllRefused`; `force: true` empties the
  collection on purpose. `skip`/`limit` throws, so "all but the newest" collects
  ids first and matches them with `.in(\.id, ids)`.
  For Rails' `dependent: :delete_all`, the action deletes the children with
  it first, then the parent: if the second delete fails, deleting again
  finishes (the generated README, "Deleting a record with its children").
- Readonly fields (ADR 0061, ADR 0062): `static var readonlyFields:
  [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }` in the struct body,
  spelled exactly so; it counts only there. `save` leaves those fields as
  stored; `create`, `insert` and `updateAll` still write them. Any other
  spelling, or a static or instance declaration in a same-module extension,
  is a compile error; one in another module's extension, or a protocol or
  constrained-extension default, is silently unused. A field inside
  an embedded value counts (`\.email.headerLogo`, ADR 0094). A computed
  property, `\.id`, a path through an optional embedded value, or listing an
  embedded value and a field inside it stops the app at
  `app.cumulus.models = …`. So does an `Attachment?` field left out of the
  list: every one belongs in it.
- Validations (ADR 0030): `static var validations: [ValidationRule<Post>] {
  [.presence(\.title), .length(\.metaDescription, max: 160), .format(\.slug,
  Slug.format), .unique(\.slug), .custom { post, errors, write in … }] }`.
  `create` and `save` run them all first and throw `ValidationFailed<Post>`
  (`errors[\.title]`, `errors.fullMessages`); a blank string passes
  `length` and `format`. A shared regex is a computed static (`static var format:
  Regex<Substring> { /…/ }`) — `Regex` is not `Sendable`, so `static let` does
  not compile. Declare the unique index beside `.unique`: a duplicate it
  refuses becomes the same field error.
- There are no after-save hooks (ADR 0026 decision 5, ADR 0040 §8). Work
  that follows a write — enqueueing a job, notifying — is an explicit call
  the caller makes after `create`/`save`, written so a second call is
  harmless (claim a field with a conditional `updateAll` before enqueueing).
- Jobs (ADR 0040): a `Codable` struct conforming to `Job`, listed in
  `app.cumulus.queue.jobs` (scheduled ones are listed by being in
  `app.cumulus.queue.recurring`; the framework's mail job is not listed),
  enqueued with
  `try await req.queue.enqueue(…)`; a job for later is
  `enqueue(_:at:)` (ADR 0080), an ordinary job record, and inside a job the
  instant is built from `job.now`. Delivery is **at-least-once**: every job
  must be idempotent. Compare due times against `job.now`, not `Date()`.
  Workers run inside `App serve`; there is no worker command.
  `app.cumulus.queue.concurrency` (default 10) caps jobs in `perform` at
  once, `app.cumulus.queue.pollInterval` (default 1 s) is the idle wait, which
  an enqueue in the same process ends at once. At
  shutdown `perform` is cancelled after 8 s and the job put back without
  using an attempt: let `CancellationError` propagate.
- Schedules (ADR 0040 §6): `app.cumulus.queue.recurring = [.everyMinute(…),
  .daily(hour: 3, …), .weekly(on: .monday, hour: 8, …), .monthly(on: 1,
  hour: 8, …)]`, all in UTC; no cron strings. `monthly` takes days 1–28 only, and an hour or
  minute out of range traps, naming the job. Every `serve` process runs the
  scheduler; each tick enqueues once across processes. Missed ticks run
  once, late; a schedule seen for the first time records its past tick and
  does not run it. One job type under two cadences is fine; the same type
  and cadence twice is refused at boot. In tests, `try await
  app.cumulus.queue.runRecurring(at:)` does a scheduler pass at that
  instant — its first call on an empty database runs every schedule. The
  schedule records outlive a test, so call `try await
  app.cumulus.queue.reset()` first (it empties `cumulus_jobs` and
  `cumulus_recurring`; `.testing` only; ADR 0049). The first tick after a
  reset runs every schedule's latest past tick, so to show one schedule
  firing alone, prime at an earlier instant and drain it first.
  `try await app.cumulus.queue.enqueued(J.self)` lists the ready jobs of one
  type, and `performEnqueued(at:)` runs every job claimable at the instant,
  including those they enqueue, then rethrows the first failure (what
  `perform` threw, or `JobNotPerformed` for a job failed without running;
  ADR 0047).
- There is no aggregation builder in M1 — rank in
  Swift or use `count(groupedBy:)`; if a page truly needs a pipeline, file
  the gap.
- Apps never `import MongoKitten`; `db.mongo` is the one documented escape
  hatch. It is always the first connection, so a slow command there holds up
  the queries that share it.
- An app opens up to 8 connections to MongoDB, when it needs them, and each
  operation takes the least busy one (ADR 0114). Change the number with
  `app.cumulus.database.maxConnections = 16` before `connect()`. Two
  operations started together (`async let`) have no order between them; a
  write that has returned is visible to the next query. Framework code runs
  operations through `db.run { mongo in … }`, never `db.mongo`
  (`DriverBoundaryTests`).
- Migrations: declarative indexes on the model + (later) ordered data
  migrations. Schema changes Mongo doesn't need (a new optional or
  defaulted field) get no migration at all.

### Encrypted fields (ADR 0073)

Rails: `encrypts :signing_secret, deterministic: false`. For a secret the
app itself generates per record (a webhook's signing secret, a generated
private key).

- Configure both keys in `configure.swift`; they are independent:
  `try app.cumulus.secrets.configure()` (`SECRET_KEY_BASE`) and
  `try app.cumulus.secrets.configureEncryption()` (`ENCRYPTION_KEY`).
  Development and testing use a fixed public key; every other environment
  refuses to boot when `ENCRYPTION_KEY` is unset, under 32 bytes, or equal
  to `SECRET_KEY_BASE`. `cumulus new` apps do not call it — add it with the
  first encrypted field. Without it, encrypting or decrypting throws
  `SecretsError.notConfigured(feature: "EncryptedString")`.
- Declare `var signingSecret: EncryptedString` (or `EncryptedString?`; a
  missing key reads `nil`). Mint the id first — the ciphertext is bound to
  collection, field and id — then
  `try EncryptedString(secret, for: \Webhook.signingSecret, of: id, with: req.application.cumulus.secrets)`.
  To replace it, assign a new `EncryptedString` and `save`.
- Decrypt only at the point of use, never in a controller that renders:
  `try webhook.decrypt(\.signingSecret, with: job.application.cumulus.secrets)`.
  Jobs and commands pass `application.cumulus.secrets`; no `Request`.
- A query, `== nil`, sort, `.set`, `presence`/`unique` or any validation
  rule on the field throws `UnqueryableField` when the query or the write
  runs (ADR 0111, ADR 0112); an `Index` on it stops `db prepare`.
  Rendering it (`{ webhook.signingSecret }`) does **not compile**; printing,
  `dump` and logs show `EncryptedString([redacted])`. `Equatable` compares
  ciphertext, so two encryptions of one secret are unequal.
- A value that will not decrypt throws `DecryptionFailed` (`.malformed`,
  `.notAuthentic`; a 500 whose answer says only "Internal Server Error").
  The document still loads, so the edit page can regenerate the secret. A
  plain string written into the field by hand is `.malformed`, never
  plaintext.
- **No rotation.** Changing or losing `ENCRYPTION_KEY` makes every stored
  value `.notAuthentic`; back it up with the database. Recovery is
  regenerating each secret (and telling whoever held the old one).
- **When not to use one:** a secret an operator types in (Stripe, AI,
  SendGrid keys) is an environment variable, not a field. Never put an
  `EncryptedString` in a form struct (a client could post an old ciphertext
  back), and never put the plaintext in the flash (signed, not encrypted) —
  show a just-generated secret from the value in hand.

## Controllers and routing (CumulusCore)

- A controller is a `Sendable` struct conforming to `Controller` (ADR
  0006; its one requirement, `init()`, is ADR 0010). An action is a method
  `func show(_ req: Request) async throws -> some AsyncResponseEncodable`
  that loads what it needs and returns `render(PostsShow(post: post))`
  (`render(_:status:)`, default `.ok`) — the Rails implicit render, made
  explicit and typed. `render` takes no request; `Rendered<Page>` renders
  when Vapor encodes the response, with `Content-Type: text/html;
  charset=utf-8`, and builds the `RenderContext` there — the request never
  reaches a template. The same `render` takes a non-HTML template (ADR 0012):
  `render(FeedsIndex(…))` returns `RenderedXML<FeedsIndex>` with
  `application/rss+xml; charset=utf-8` for a `.rss` or
  `application/xml; charset=utf-8` for a `.xml`, and `render(RobotsIndex(…))`
  returns `RenderedText<RobotsIndex>` with `text/plain; charset=utf-8`. The
  action still returns `some AsyncResponseEncodable`; never hand-build a
  `Response` for a feed or `robots.txt`. The template's extension does not
  create a route — register `Get("robots.txt", …)` and `Get("sitemap.xml", …)`
  literally.
- Routes (ADR 0010, #112): `enum Routes: RouteDefinition`
  in `app/config/routes.swift`, registered with
  `try app.cumulus.routes(Routes.self)`. A route you link to is a
  `static let` — `Root(PostsController.index)`,
  `Resources(param: "slug", index: PostsController.index, show: PostsController.show)`,
  `Get("feed.xml", FeedsController.index)`,
  `Get(":slug", PagesController.show, constraint: .slug)` — and is listed
  again in `static var body`; routes nobody links to (`/up`) are written
  inline in `body` only. Forgetting the `body` line makes the helper link
  to a 404 — keep the two lists adjacent.
- A filter on some actions (ADR 0108): Rails' `before_action
  :require_authentication, except: %i[index show]` is
  `Resources(…).before(RequireAuthentication(), except: .index, .show)`, or
  `only: .destroy`. It runs after the groups' filters. Keep one `Resources`
  per controller this way instead of a public and a signed-in one: a path
  helper on a value that does not serve the route returns a link that 404s
  and logs an error.
- Two GETs on one path (Rails: a route `constraints:` lambda on `Accept`,
  ADR 0103): `Get("posts/:slug", ActivityPub.ObjectsController.show, accepts:
  [.activityJSON, .ldJSON])` is chosen when `Accept` names a listed type;
  the plain route on the path answers the rest, `*/*` and no header included.
  Each runs only its own group's filters, and both answers get `Vary:
  Accept`. Keep both in one table. Never branch on `Accept` in an action.
- Member and nested writes (ADR 0057): Rails' `member { post :send_newsletter }`
  is `Member(of: adminNewsletters, post: "send_newsletter",
  Admin.NewslettersController.sendNewsletter)` — `(Request, P) -> FormOutcome`,
  `Routes.x.path(id)`. Rails' nested `resources :subscriber_labelings` is
  `NestedResources(under: adminSubscribers, param: "label_id", create:,
  destroy:)` — `create(_:subscriberID:)`, `destroy(_:subscriberID:labelID:)`,
  `path(parent)` / `path(parent, value)`. The parent's placeholder keeps its
  own name, so `param:` must differ (`RouteError.duplicatePlaceholder`). Both
  check the form token; list each beside its parent (filters come from the
  group it is listed in). A member GET stays a `Get`. ADR 0064 adds:
  `NestedResources(under:param:index:create:show:update:destroy:)` (labels
  in that order; `update` takes `PATCH`/`PUT` and `_method=patch`; an
  `index`/`create`-only table annotates its type, since nothing names `P`);
  Rails' nested `resource :love, only: [:create, :destroy]` is
  `NestedResource("love", under: posts, create:, destroy:)` —
  `(Request, Q) -> FormOutcome`, `path(parent)`, and `show:` (between them)
  is a GET returning a rendered page, `(Request, Q) -> some
  AsyncResponseEncodable` (`NestedResource("dashboard", under: posts, show:
  DashboardController.show)`); a `member { post :restore }`
  inside a nested `resources` is `NestedMember(of: postVersions, post:
  "restore", PostVersionsController.restore)` — `(Request, Q, P) ->
  FormOutcome`, `path(parent, value)`. One level of nesting only.
- `cumulus routes` (#114) prints `app.cumulus.routeTable`, one aligned line
  per route in registration order. A `Resources` row shows its role
  (`PostsController#show`); a `Root`/`Get` row shows the controller and its
  declaration site (`PagesController (App/routes.swift:12)`), because Swift
  cannot recover a method name (ADR 0010 §6); no helper-name column. A
  non-GET row inside `Group(formToken: .skip)` ends its filters cell with
  `formToken: .skip` (`RouteEntry.checksFormToken`, ADR 0033 decision 7),
  then `accepts: [application/ld+json]` (ADR 0103), `errors: .json`, `body: 16mb` and `uploads: 10mb` where they apply
  (ADR 0079, ADR 0081).
- `Resources` has no `only:`: the actions are the labelled method
  references you pass, in the order `index:`, `new:`, `create:`, `show:`,
  `edit:`, `update:`, `destroy:` (Rails' verbs and paths; `update` answers
  PATCH and PUT), so a missing method is a compile error. The path segment
  is the controller name minus `Controller`, snake-cased. No
  `PostsController.self` argument.
- A member action takes its param as a typed second argument:
  `func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable`.
  Collection actions keep ADR 0006's `(Request)` signature. A param that
  fails to parse or fails its constraint is a 404 before any filter runs.
  Never `req.parameters.require` in new code. Query strings stay Vapor's
  (`req.query[Int.self, at: "page"]`).
- `Controller` requires `init()` — the DSL instantiates it once per route
  value, when the value is first used, and reuses it. Controllers stay
  stateless structs.
- Path helpers are methods on the route value: `Routes.posts.path()`,
  `Routes.posts.path(post.slug)`, `Routes.page.path(slug)`,
  `Routes.posts.path().query(["page": "2", "q": q])`. They return
  `RoutePath` (origin-relative, `CustomStringConvertible`) — use them in
  templates as `href={ … }`; never hand-write `"/posts/\(slug)"`. Absolute
  URLs wait on #118.
- No implicit `(.:format)`: write `Get("feed.xml", …)`. Literal segments beat
  parameters at every position regardless of declaration order, and the
  router never backtracks (`/categories` with no index 404s, it does not
  reach the `:slug` catch-all). The one exception: a `Resources` with `new`
  and `edit` serves `GET <base>/new/edit` as `edit("new")` (ADR 0037).
- Before filters: `struct X: BeforeFilter { func before(_ req: Request) async throws }`
  attached by `Group(before: X()) { … }`, outer group first, then argument
  order. A filter may throw (`Abort`) and set request locals; it cannot
  render. No per-controller filters — call a helper in the action.
- Request context: `enum Current { static let site = RequestLocal<SiteSetting>() }`,
  set `Current.site.value = …` in a filter, read `Current.site.value` in
  actions and templates. Not `@RequestLocal static var` — that is global
  mutable state and does not compile in Swift 6 mode. One scope spans
  filters → action → render.
  Reading one nothing set ends the process, unless it was declared with a
  default: `RequestLocal<User?>(default: nil)` reads `nil` anywhere, outside
  a request too (ADR 0104). Give a default to any local a layout shared by
  every page reads.
- Namespaces (ADR 0010 §5): `static let admin = Namespace("admin")`, passed
  as `in: admin` to `Root`, `Resources` or `Resource`. The prefix lives on
  the value, filters live in `body`'s `Group`. No `Namespace("admin") { … }`
  block form.
- Use `Resource("session", in: admin, new:, create:, …)` for a thing there
  is one of: no param, no `index:`, name written out (no singularizer).
- Form pages have helpers: `newPath()` and `editPath(slug)` (`editPath()` on
  a singular `Resource`). A form posts to `path()` or `path(slug)`.
- `create`, `update` and `destroy` return `FormOutcome` (ADR 0027) or,
  for a JSON answer, `JSONResponse` (both are `any WriteResponse`, ADR
  0070 decision 2): `.redirect(to: Routes.posts.path(), notice: "…")` is a
  303, `.invalid(render(PostsNew(…)))` is a 422. A plain page does not compile.
  Never hand-build a `Response` for this. `notice:`/`alert:` on
  `.redirect` become the flash for the next rendered page.
- Redirect back (ADR 0089; Rails `redirect_back fallback_location:`):
  `.redirect(to: req.back(or: Routes.root.path()), notice: "…")`, or as
  `orRedirect:` of `.stream`. It follows only a single absolute `http(s)`
  `Referer` whose host is the `Host` header's (no case, port ignored), and
  only its path and query; anything else, and any test request without
  `Host` and `Referer` headers, gets the fallback. Never read `Referer` yourself.
- Turbo Streams (ADR 0063; Rails: `respond_to` with `format.turbo_stream`
  and a `format.html` redirect): return
  `.stream(.append("comments", CommentRow(…)), orRedirect: Routes.posts.path(post.slug))`.
  The action does not branch: a request whose `Accept` names
  `text/vnd.turbo-stream.html` (Turbo sends it with every non-GET form) gets
  200 with the streams, success or failure (`.replace("comment_form",
  CommentForm(…errors…))`); every other request gets exactly the
  `.redirect` 303. The 200 carries `Cache-Control: no-store` (a write action
  returning `FormOutcome` cannot set response headers itself). Only
  `TurboStream.append(_:_:)`, `.replace(_:_:)` and `.remove(_:)` (no
  `<template>`; it reads back from `RenderedTurboStreams` with an empty
  `html`, so tell it from an empty append by `action`); the target is the
  `id` the page's template wrote. Stream components, not
  pages: a template with `@layout` renders its layout inside `<template>`.
  Streamed templates get the request's form token and asset paths and an
  empty `context.flash`; `notice:`/`alert:` are for the redirect only (the
  stream ignores them and leaves an incoming flash for the next page), so put
  a message in the streamed markup. `.redirect` and `.invalid` answer a Turbo
  request as before. `Routes.posts.path(slug).anchor("comment_1")` →
  `/posts/slug#comment_1` (Rails `anchor:`), and `query(_:)` after it still
  goes before the `#`.
- Broadcasts (ADR 0071; Rails: `turbo_stream_from` plus
  `broadcast_replace_to`), over server-sent events, in-process only:
  - names: `extension StreamName { static let exports = StreamName("exports") }`;
  - route: `static let adminStreams = Broadcasts("streams", in: admin)`,
    listed in `body` inside the group whose filters guard it (`in:` is
    required);
  - the controller signs, the template renders:
    `updates: try Routes.adminStreams.subscription(to: .exports, on: req)`
    as a `StreamSubscription` prop, then
    `<TurboStreamSource subscription={ updates } />`, one per page (pass
    several names for several streams);
  - a job sends `job.application.cumulus.streams.broadcast(to: .exports,
    .replace("export_\(export.id.hexString)", AdminExportRow(export: export)))`:
    no `try`, no `await`. Streamed text is `.append(target, text: chunk)`,
    escaped; there is no raw-HTML factory;
  - broadcast templates get asset paths only: no flash, no form token, no
    importmap. A form in them posts through Turbo's `X-CSRF-Token` header,
    never with `data-turbo="false"`. No replay: a late page misses earlier
    broadcasts;
  - test with `let exports = app.cumulus.streams.record(.exports)`, run the
    job, then `try exports.received()` (a `RenderedTurboStreams`).
- A form that updates or deletes POSTs to the member path with a hidden
  `_method` field: `patch`, `put` or `delete`, in a URL-encoded body, or in
  a multipart body on an upload route. The router reads it before any
  filter runs. Unknown value: 400. Action not declared, or no `_method`
  where there is no `create`: 404.
- File uploads (ADR 0069, ADR 0079; Rails' `params[:post][:image]`): only a
  route declared with `.acceptingUploads(upTo: "10mb")` (on `Resources`,
  `Resource`, `PostRoute` or `Member`) reads `multipart/form-data`; its
  POST/PATCH/PUT body is read and file parts spooled before the token,
  `_method` and filters, so `_method` and `authenticity_token` work in a
  multipart form there. The Draft declares `var avatar: UploadedFile?`
  (`filename` is display-only); everything else is the URL-encoded rules.
  Multipart on any other route is a 415. In app tests,
  `browser.multipart(fields:files:)` builds the headers and body.
- RESTful resources over ad-hoc `Get`s; custom actions are a smell —
  prefer a new resource (Rails doctrine holds here).
- Mass assignment is impossible: forms decode into generated `Draft` structs,
  never into models directly.
- Anything request-scoped flows through the request context/TaskLocals, not
  globals.

### JSON APIs (ADR 0070, ADR 0081)

Rails analogue: `render json:`, `head :no_content`, `rescue_from … render
json: { error: }`, Rails 8 `rate_limit`.

- **Answer:** `JSONResponse<Body>`: `.ok(value)`, `.created(value)`,
  `.status(.unprocessableEntity, value)`, `JSONResponse<Never>.noContent`
  (204). Vapor's global encoder, so dates are ISO 8601. Use it when the
  answer has no HTML page or redirect beside it (tag create, reorder, the
  token API). `FormOutcome`'s `json:` twin (ADR 0063) stays for a form that
  also has an HTML answer (autosave). Never hand-build a `Response`.
- **Body:** `try req.json(NewPost.self)` reads `application/json` only
  (415 otherwise) with typed `JSONBodyError`s (400 naming the key). A
  browser form's `URLSearchParams` stays `req.form`; only a nested body
  (a passkey credential, the token API) is JSON.
- **PATCH:** a field the client may leave out is `Patch<Value>`, decoded
  with `container.decode(Patch<String>.self, forKey: .title)` (absent is
  `.unchanged`; `null` is a 400 unless `Value` is optional), applied with
  `patch.title.apply(to: &post.title)`.
- **Errors:** wrap an API in `Group(…, errors: .json)`: every error any
  route in it throws (form token, param, filter, action) answers
  `{"error": "…"}` with its status; `ModelNotFound` is 404 "Post not
  found", `ValidationFailed` 422 with the messages as a sentence, anything
  unknown 500 "Internal server error" (logged with method and path only).
  A thrown redirect passes through. Outside such a group errors follow
  `Accept` (ADR 0039).
- **Bearer auth is app code:** a `BeforeFilter` reading
  `req.headers.bearerAuthorization?.token`, finding the token by its SHA-256
  digest with an indexed equality match, and setting a `Current` local.
  Never log the header or the token. A token API lives in
  `Group(formToken: .skip, errors: .json)`, and under `.skip` a session
  cookie must never authenticate: the filter reads only the bearer header.
  Browser JSON endpoints stay in their usual token-checked group (Turbo and
  `lib/request.js` send `X-CSRF-Token`).
- **Rate limit:** `RateLimit(60, per: .seconds(60), name: "api")`, a
  `BeforeFilter` in CumulusData counting per `req.clientIP` and window in
  `cumulus_rate_limits` (shared across processes; `db prepare` creates its
  TTL index). List it **before** the auth filter so unauthenticated
  requests count. Over the limit is a 429 with `Retry-After`. In tests
  (`.testing` only; the in-memory tester has no client address, so all
  requests share one bucket): `try await app.cumulus.rateLimits.reset(named:
  "api")` in a suite's setup (`reset()` for every limiter) and `try await
  app.cumulus.rateLimits.at(instant) { … }` to fix the limiter's clock; pick
  an instant whose window ends in the future (ADR 0090).
- **Client IP:** `req.clientIP` is the peer address unless
  `app.cumulus.trustedProxies = try TrustedProxies("10.0.0.0/8")` names the
  peer; only then is `X-Forwarded-For` walked right to left. Default: no
  proxy trusted, so a spoofed header is ignored.
- **Large bodies:** `PostRoute("mcp", …).acceptingBody(upTo: "16mb")` (also
  `Resources`, `Resource`, `Member`) runs the filters with the body unread,
  then collects up to the limit (413 over). Only inside
  `Group(formToken: .skip)`, never with `acceptingUploads`; such a resource
  reads no `_method`.
- **Tests:** `browser.jsonHeaders` (cookies, `X-CSRF-Token`, `Accept:
  application/json`); set `headers.bearerAuthorization =
  BearerAuthorization(token: raw)`; decode with `res.content.decode`.

### Sessions, cookies and flash (ADR 0029)

- Call `try app.cumulus.secrets.configure()` in `configure.swift` before
  routes. It reads `SECRET_KEY_BASE` (at least 32 bytes); every environment
  but development and testing refuses to boot without it. `routes(_:)`
  throws if any route isn't GET and secrets aren't configured.
- Signed cookies (Rails: `cookies.signed`):
  `req.signedCookies.set("session_token", token, expires: expiresAt)`,
  `req.signedCookies["session_token"]` (`String?`; tampered reads as nil),
  `req.signedCookies.delete("session_token")`. The framework sets HttpOnly,
  SameSite=Lax, `Path=/`, and `Secure` plus `__Host-` outside
  development/testing — never set cookie attributes by hand.
- Tokens: `SecureToken.urlSafe(bytes: 32)` (Rails:
  `SecureRandom.urlsafe_base64`). Never `UUID()` or `Int.random` for secrets.
- Signed, expiring links (Rails: `message_verifier(purpose).generate(id,
  expires_in:)`, ADR 0041): declare one type per purpose,
  `struct UnsubscribeLink: SignedMessage { static let purpose = "unsubscribe";
  static let lifetime: Duration = .seconds(30 * 24 * 60 * 60); let subscriberID: ObjectID }`,
  sign with `try link.sign(with: app.cumulus.secrets)` (a job uses
  `context.application`, a controller `req.application`) and read with
  `req.application.cumulus.secrets.verify(token, as: UnsubscribeLink.self)`
  (`nil` for expired, altered or wrong-purpose tokens). Signed, not
  encrypted: the holder can read the payload, so never put a secret in it.
  Never rename `purpose`: that voids every link already sent.
- A key of the app's own (Rails: `key_generator.generate_key(salt)`, ADR
  0101): `try req.application.cumulus.secrets.key(for: "post view ip hash")`
  gives a `SymmetricKey` derived from `SECRET_KEY_BASE` for that purpose, for
  a keyed hash. Never read `SECRET_KEY_BASE` in app code, never take the
  purpose from a request, and don't encrypt stored data with it (that is
  `EncryptedString`): changing `SECRET_KEY_BASE` changes the key.
- Flash (Rails: `flash` / `flash.now`), `notice` and `alert` only:
  - next page: `.redirect(to: Routes.adminRoot.path(), notice: "…")`, or
    `req.flash.alert = "…"` in a filter before throwing a redirect;
  - this page only: `.invalid(render(page, alert: "Invalid email or password."))`;
  - read it in a layout, never pass it from an action:
    `@if let notice = context.flash.notice { <div class="flash flash--notice">{ notice }</div> }`.
- Forms are protected against forgery (Rails: `protect_from_forgery`, ADR
  0029 decision 7, ADR 0032, ADR 0041 decision 3):
  - wrap the routes that render forms in `Group(before: StartFormToken())`;
    it sets the signed `form_token` cookie. Routes outside it set no
    cookie, and their `context.csrfTokenField` / `context.csrfMetaTags` are
    empty. With public forms (subscribe, comments) the whole public HTML
    group goes behind the filter; feeds, sitemap, robots and `/up` stay in
    groups without it;
  - put `{ context.csrfMetaTags }` in the layout's `<head>` (Turbo and
    `fetch` send `X-CSRF-Token` from it) and `{ context.csrfTokenField }`
    first in every non-GET form;
  - every non-GET route in the table is checked before `_method`, the param
    and the filters; a missing or wrong token is a fixed 422 HTML page and
    the action does not run. Plain `app.post` routes are not checked;
  - call `req.resetFormToken()` at sign-in and sign-out;
  - opt out with `Group(formToken: .skip) { … }` only for a webhook, or a
    one-click unsubscribe POST whose signed link is the credential (ADR 0041
    decision 4); never a browser form (combines with `before:`; inner groups
    are skipped too and cannot turn it back on);
  - a caller that must get a 200 rather than a redirect (RFC 8058 forbids a
    redirect for one-click unsubscribe) uses `PostRoute("unsubscribe",
    UnsubscribesController.create)`. Its action returns any
    `AsyncResponseEncodable` and it boots only inside
    `Group(formToken: .skip)` (else `RouteError.postChecksFormToken`,
    ADR 0044; named `PostRoute` so an app keeps its `Post` model name,
    ADR 0048). Collection actions only. A browser form posting to it sets
    `data-turbo="false"`. Every other write stays on `Resource`/`Resources`/
    `Member`/`NestedResources` plus `FormOutcome`;
  - never name a cookie starting `authenticity_token` (Turbo matches by
    prefix);
  - checks stay on in tests: load the form page into a `TestBrowser`
    (CumulusTesting), then send `browser.headers` with the write and
    `browser.absorb(res.headers, body: res.body)` each response. For a
    `.stream` action send `browser.turboStreamHeaders` (Turbo's exact
    `Accept`) and read the body with `RenderedTurboStreams(res.body.string)`
    — `streams.map(\.action)`, `streams[0].target`, `streams[0].html` — and
    check `res.headers.contentType == .turboStream`; a test of a
    secret-bearing stream answer also checks
    `res.headers[.cacheControl] == ["no-store"]`; `browser.headers` on
    the same request covers the JavaScript-off 303.
- Passwords: `req.passwordHasher` (jobs, tests: `app.cumulus.passwordHasher`),
  Vapor's hasher on threads of its own (ADR 0116); not `req.password.async`. In `configure.swift`:
  `if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }`.

### `cumulus g auth` (#212, ADR 0029 §5)

- Users and sessions are app code, not framework types. `cumulus g auth
  [dir] [--force | --skip]` (Rails: `bin/rails generate authentication`) copies
  `User`, `Session`, `Current`, `RequireAuthentication`,
  `startSession`/`endSession`, `Admin.{Sessions,Setup,Dashboard}Controller`,
  `auth_routes.swift`, the sign-in, setup and dashboard pages,
  `Layouts.Auth`, `<FormErrors>` and `AuthTests`/`AuthFormTests` into the
  app, through the shared write policy below: an unchanged re-run prints
  `identical`; a file with other bytes refuses the run unless `--skip` or
  `--force`.
- `Current` is split (ADR 0035): `app/models/Current.swift` holds only
  `enum Current {}` and is created only when missing — an app's own
  `Current.swift` is kept as `skip` under every policy, `--force` included,
  and never refuses the run. `Current.session`, `Current.user` and
  `Current.signedInUser` live in
  `app/models/Current+Authentication.swift` (`extension Current`), always
  written, so an app's own statics (`Current.site`) sit beside them. When
  `Current.swift` is kept, a printed step says to delete any `session` or
  `user` it already declares (an app that ran `g auth` before has them; the
  build fails with `ambiguous use of 'user'` at a reader until they go —
  deleting the extension does not help, the next run writes it again). An
  app that declares `Current` in a file with another name gets the empty
  `Current.swift` and "invalid redeclaration of 'Current'": delete the
  generated `Current.swift`.
- It edits no existing file. It prints what to add by hand: the
  `Group(before: StartFormToken(), ResumeSession()) { adminSetup; adminSession;
  Group(before: RequireAuthentication()) { adminRoot } }` block in
  `Routes.body`, `User.self, Session.self` in `app.cumulus.models`, the
  `secrets.configure()` and test bcrypt lines before `routes(_:)`, the
  `SECRET_KEY_BASE` step (the `compose.yaml` line and `.env`), `db prepare`, and the `AppTests` CumulusTesting
  line when `Package.swift` lacks it.
- A password a form typed lives in the model's own `password` and
  `passwordConfirmation: String?` fields, for the validations to check. Set
  them with `user.setPassword(plain, confirmation:, using: req.passwordHasher)`
  (tests: `app.cumulus.passwordHasher`), which also hashes, then `create`.
  `beforeSave` clears both, and a `nil` optional is not stored, so only the
  bcrypt digest reaches Mongo. `insert(on:)` runs no hooks: never `insert` a user whose
  `password` is set. Seeds pass `passwordDigest: try app.password.hash(…)`
  and an already-normalized email inside `firstOrInsert`, and leave
  `password` nil. `setPassword` ignores an empty password, as Rails' `password=`
  ignores `""` (create reports "can't be blank", update keeps the digest),
  and `User.authenticate` refuses one before any lookup.
- Email is trimmed and lowercased in `beforeValidation`, so the unique index
  makes it unique in any letter case.
- Sign-in and setup redirect when not needed: setup to `/admin` once any user
  exists; sign-in to setup while there are none and to `/admin` when signed
  in. `RequireAuthentication` sends a signed-out visitor to sign-in with
  "Please sign in to continue.", or to setup while there are no users.
- `Current.user` and `Current.session` are optional and `nil` when nobody is
  signed in, so any page can read them, the shared layout included:
  `@if let user = Current.user.value { … } @else { … }` (ADR 0104).
  `ResumeSession` sets them on pages open to everyone; a route outside it
  reads `nil` even for someone signed in. Behind `RequireAuthentication`,
  read `Current.signedInUser.value`, which is not optional; reading it
  anywhere else ends the process.
- Tests write `App.Session`: Vapor has a `Session` too.

### `cumulus g model|controller|scaffold` (#213, ADR 0033, ADR 0034)

- One write policy for every generator, `g auth` included: a missing file is
  `create`, the same bytes `identical` (untouched), other bytes refuse the
  whole run and write nothing — unless `--skip` (`skip`, kept) or `--force`
  (`force`, overwritten). `--skip --force` is a usage error. Generators edit
  no existing file; each prints the lines to add by hand. Under every
  policy, a run is refused, writing nothing, when it would leave two `.swift`
  files with one basename under `app/` (Swift refuses them in one module),
  or when a directory sits at a target path.
- Field specs are `name[:type[?]][:modifier]`: `string` (default), `text`,
  `int`, `double`, `bool`, `datetime`, `references` (`category` →
  `categoryID: ObjectID` plus `Index(\.categoryID)`). `?` makes it optional
  (no `bool?`: a checkbox cannot send nil). Modifiers `unique`, `index`;
  `unique` on an optional field is `Index(\.code, unique: true, sparse:
  true)`, so any number of records can leave it nil. In zsh, quote a spec
  that ends in `?`: `cumulus g model Post title 'published_at:datetime?'`.
  `published_at` → `publishedAt`. A required `String` gets `.presence`. Any
  other type (`date`, an enum) is a usage error listing the accepted types;
  enums are written by hand.
- `cumulus g model Post title body:text [--directory dir]` writes
  `app/models/Post.swift` (`@Model`, timestamps, `indexes`/`validations`
  when any, `init()` with empty values); it prints the models and `db
  prepare` steps only when the model has an index. No model test.
  A name that looks plural (`Comments`) is a usage error suggesting the
  singular; `--force-plural` keeps it (Rails' flag). `g scaffold` does the
  same.
- `cumulus g scaffold Post title body:text [--namespace admin]` writes the
  model, `Post+Draft.swift`, the namespace enum and `<FormErrors>` (shared
  with `g auth`, byte for byte), `Admin.PostsController` (Rails' seven
  actions) in `app/controllers/admin/AdminPostsController.swift` (the file
  carries the namespace, so it can sit beside a public
  `PostsController.swift`), `admin_posts_routes.swift` (`Routes.adminPosts`, a `Resources`
  with an `ObjectID` param), four pages, `AdminPostItem` and
  `AdminPostFields` (the fields new and edit share), `AdminPostsTests`
  (request tests through `TestBrowser`) and `AdminPostsFormTests`
  (`RenderedForm` round trips; both write the model `App.Post` and one
  record `record`, so a model named `Flag` or `Form` never clashes).
  Generated form tests render through `renderedPage(_:)`
  (`Tests/AppTests/RenderedPage.swift`, shared with `g auth`, never
  overwritten), which opens a `RequestScope`: a layout that reads a
  `RequestLocal` gets its test value there. Behind sign-in, the request
  tests' `withCleanApp` ends with `withSignedInBrowser(app, db) { browser in … }`
  (`SignedInBrowser.swift`, from `g auth`; Rails: `sign_in_as`); a suite
  that writes `users` or `sessions` itself runs inside `withUsers(db)`,
  which keeps parallel suites apart. Apply
  assigns `self.title = draft.title`. A required `int`, `double`, `datetime`
  or `references` input is `required`, since a blank one is a 400 (ADR 0105);
  a required reference's text is a prop of the new page and the fields
  component (`categoryID: String`), `""` on a new form (ADR 0106). It prints
  the
  `Group(before: StartFormToken()) { adminPosts }` line, the models line,
  the secrets call and the `SECRET_KEY_BASE` step (the `compose.yaml` line and
  `.env`; both only when `configure` lacks the call), and `db prepare`. #218 runs it
  with `--skip` over the existing `Post`; the compile errors are the edits.
- `cumulus g controller Admin::Reports index show about` (or
  `admin/reports`) writes the namespace enum (as the scaffold does), a
  read-only controller (`admin/AdminReportsController.swift`),
  `admin_reports_routes.swift`
  (`index`/`new`/`show`/`edit` as one `Resources` with `id: String`, any
  other action a `Get`), Rails' placeholder page per action and a test that
  GETs each; it prints the statics to list in `body`. `create`, `update` and
  `destroy` are refused: a write action is the scaffold's job.
- Names: plural by English's regular rules (`Category` → `categories`; an
  irregular plural is renamed by hand); one namespace segment only. A
  model whose variable, singular or plural, is a keyword (`Case`, `I`) or a
  local the controller and pages bind (`Req`, `Errors`, `Error`, `Context`),
  or one named for a type the generated code spells (`Request`, `Routes`,
  `Draft`, `Date`, the namespace's own type, and the types the `cumulus new`
  and `g auth` files spell, such as `Response` and `Abort`;
  `GeneratorNames.reservedTypes`; `Job`, `JobContext`, `Mail` and
  `EmailAddress` too, which `g job` and `g mailer` spell), is a usage error.

### `cumulus g job|mailer` (#303, ADR 0040 §10, ADR 0042 decision 10)

- `g job <Name> [name[:type[?]]…]` writes `app/jobs/<Name>Job.swift` and
  `Tests/AppTests/<Name>JobTests.swift`; `Job` is added to the name unless it
  ends in it. Fields are `g model`'s grammar with three differences: no
  modifier (`:unique`, `:index` are refused), `id`/`createdAt`/`updatedAt` are
  ordinary names, `bool?` is allowed. `newsletter:references` declares
  `newsletterID: ObjectID`; `newsletterID:ObjectID` is refused (ADR 0040's
  own sample is wrong about this). It prints one step: add
  `app.cumulus.queue.jobs = [XJob.self]` (and `import CumulusQueue`) to
  `app/config/configure.swift`. The generated test fails with "not
  registered" until that is done.
- `g mailer <Name> <action…>` writes `app/mailers/<Name>Mailer.swift`, per
  action `app/views/<name>_mailer/<action>.html` and `<action>.text.txt`
  (never a bare `.txt`: both parts would name one type), the test, and
  `app/views/layouts/mailer.html` only when missing (create-if-missing, kept
  under `--force`). No namespace, no printed step (a mailer is registered
  nowhere). At least one action is required.

## App layout (`cumulus new`, #12)

- `cumulus new <name>` generates `app/{config,controllers,models,views}`,
  `Tests/AppTests`, `public/`, `bin/{setup,check,docker-entrypoint,docker-healthcheck}`, a
  `Dockerfile`, `compose.yaml` (app + mongo; `app` has a healthcheck on `/up`), `.dockerignore`, a
  `HealthController` (`GET /up`, pings MongoDB, ADR 0019) and a CI
  workflow — a real SwiftPM package whose `App` target has `path: "app"`
  and opts into `CumulusTemplatePlugin`. An app with a `path:` Cumulus
  dependency builds its image with `docker build --build-context
  cumulus=<checkout> --build-arg CUMULUS_PATH=<the manifest's path:> .` (the
  Dockerfile's empty `cumulus` stage; the checkout may have any name).
- `config/` sits *inside* `app/` (`app/config/configure.swift`,
  `app/config/routes.swift`), not at the package root: SwiftPM only
  compiles files under a target's `path:`, and an executable target's
  `path:` is a single directory, so a root-level `config/` would need
  either `sources: ["app", "config"]` (which produces spurious "no rule to
  process file" warnings for every template under swiftbuild) or a `path:
  "."` with an `exclude:` list that must be kept in step with every root
  file. `path: "app"` with `config/` one level down is warning-free.
- `cumulus new … --path <checkout>` pins Cumulus as a local path
  dependency (`.package(name: "cumulus", path: …)`, `name:` required so
  `package: "cumulus"` product references work from a checkout not named
  `cumulus`, e.g. a worktree) — this is how the Prose port consumes
  Cumulus while both evolve. Without `--path`, the generated app pins
  `branch: "master"` on the framework's git URL.
- A `--path` app inherits cumulus's `treatAllWarnings(as: .error)` for
  cumulus's own targets — a `.package(path:)` dependency is not "remote" to
  SE-0480, so the flag survives into the app's build; a `branch:` app gets
  cumulus's warnings suppressed instead (`-suppress-warnings`, SE-0480's
  remote-target behaviour). The app's own targets carry no setting unless
  the developer adds one (#62).
- A new app ships `.env.example` naming `MONGO_URL` (copy it to the
  git-ignored `.env`). The app connects at boot, so its tests need MongoDB
  (`CUMULUS_TEST_MONGO_URL`); the generated macOS CI job is build-only.
- `cumulus dev [dir]` (#13) builds `App` (`swift build --product App`),
  serves `<swift build --show-bin-path>/App serve`, polls `app/**` (minus
  `app/assets` and `app/javascript`) plus `Package.swift`/`Package.resolved` every 500 ms, and
  rebuilds after one quiet poll; a failed build keeps the old server. When
  `app/assets/tailwind/application.css` exists it runs
  `tailwindcss --watch=always` (`bin/tailwindcss`, else `PATH`) into
  `app/assets/builds/tailwind.css`, served at `/assets/tailwind.css`. It is Foundation-only and polls on purpose: there
  is no `DispatchSource` vnode source on Linux. Prints `built in N.Ns` /
  `rebuilt in N.Ns` / `still serving the previous build` — scripts grep them.
  A failed build prints its errors without the compile command, and a
  template error names the view's real path (`BuildOutput`, #662).
- `cumulus routes [dir]` builds the app and runs `App routes` (registered by
  `app.cumulus.routes(_:)`), stdio inherited; it boots `configure`, so it
  needs the database like `db prepare`.
- Subprocesses in the CLI wait through `runToCompletion`
  (`Sources/cumulus/Subprocess.swift`) or `ChildProcess.stop`; a bare
  `Process.waitUntilExit()` hangs on Linux.

## Assets (CumulusAssets, ADR 0011 and ADR 0097)

Decided in ADR 0011. #116 landed the digest, manifest, serving and
`context.assetPath`; #117 landed the importmap, vendored JS and the Tailwind
release build. Mount it with `try app.cumulus.assets.configure(importmap: importmap)`
(or `app.cumulus.assets.configure()` for an app without JS) in `configure`, before
`FileMiddleware(…, cachePolicy: .noCache)`.

- Layouts write the tags themselves and take only the path from the
  framework: `<link rel="stylesheet" href={ context.assetPath("tailwind.css") }
  data-turbo-track="reload">` (Rails `asset_path`), one `<link>` per
  stylesheet — there is no `stylesheet_link_tag :app`. JS goes through
  `{ context.importmapTags }` (Rails `javascript_importmap_tags`), which
  already carries `data-turbo-track="reload"`.
- Logical paths are relative to a load path: each `app/assets/*` subdir
  except `tailwind/` (so `app/assets/stylesheets/x.css` is `x.css`),
  `app/javascript`, `vendor/javascript`. Two files with one logical path
  is a build error. `public/` is never digested and is served `no-cache`.
- An unknown asset is not a render error: `assetPath` returns
  `/assets/<path>` and the asset middleware's 404 logs the name. In
  production a pin that doesn't resolve stops `serve` from starting.
- The importmap is a Swift array literal in `app/config/importmap.swift`:
  `.pin("application")`, `.pin("@hotwired/turbo", to: "turbo.min.js")`,
  `.pinAll(from: "app/javascript/controllers", under: "controllers")`, CDN
  pins as `.pin(name, url: "https://…", preload: false)`. Not a result
  builder, not JSON.
- Turbo, Stimulus and `stimulus-loading.js` are vendored in
  `vendor/javascript/` at pinned versions (its README has the update
  steps); import `@hotwired/turbo`, not `@hotwired/turbo-rails`.
  `controllers/index.js` keeps Rails' `eagerLoadControllersFrom`.
- Release: `App assets build` (a command in the app binary, not the
  `cumulus` CLI) runs Tailwind `--minify` into `app/assets/builds/`, then
  digests into `public/assets/` + `.manifest.json`. Development ignores
  the manifest and serves logical paths `no-cache`; production serves
  digested files `immutable` for a year.
- `CumulusAssets` is Foundation + `CumulusView` only; Vapor glue
  (`app.cumulus.assets`, middleware, the command) lives in `CumulusCore`. The
  digest is FNV-1a 64 on purpose — it is a cache-buster.

## Mail (CumulusMail, ADR 0042 and ADR 0043)

#297 landed `Mail`, `BaseURL` and `deliverNow`, #298 the file delivery and
the test outbox, #299 SendGrid, #300 `deliverLater`; `cumulus g mailer` (#303)
landed. A mailer is a plain struct — no `Mailer` protocol, no base class —
whose methods return `Mail`, or `Mail?` to decline (Rails' early `return`):

```swift
// app/mailers/SubscriberMailer.swift — Rails: app/mailers/subscriber_mailer.rb
struct SubscriberMailer {
    var baseURL: BaseURL   // app.cumulus.baseURL — Rails: default_url_options

    func confirmation(_ subscriber: Subscriber, token: String) -> Mail {
        let link = baseURL.absolute(Routes.subscriberSession.path().query(["token": token]))
        return Mail(
            to: EmailAddress(subscriber.email), subject: "Confirm your subscription",
            html: SubscriberMailerConfirmation(magicLink: link),      // subscriber_mailer/confirmation.html
            text: SubscriberMailerConfirmationText(magicLink: link))  // subscriber_mailer/confirmation.text.txt
    }
}

try await mailer.digest(subscriber, posts: posts)?.deliverNow(on: req.mail)   // nil sends nothing
try await mailer.digest(subscriber, posts: posts)?.deliverLater(on: req.queue) // nil enqueues nothing
```

- `deliverLater(on: req.queue)` (#300; Rails: `deliver_later`) stores the
  rendered mail as one `Cumulus.DeliverMail` job and returns; a worker sends
  it with `deliverNow`. **Never list the mail job in `app.cumulus.queue.jobs`**:
  the framework registers it when `configure` sets `app.cumulus.mail.defaultFrom`
  (which also registers `cumulus_jobs` and makes `App serve` run workers).
  Without a sender, `deliverLater` throws `.noSender` at enqueue. It scans
  recipient, subject and `listUnsubscribe` for control characters at enqueue
  (the sender at delivery). At delivery `.rejected`, `.noSender` and
  `.unsafeHeaderValue` fail the job without retry; `.unavailable`,
  `.transport` and `.notWritten` retry with the queue's backoff. At-least-once,
  so a mail can arrive twice; the stored mail shows data as of enqueue. In
  tests: `app.cumulus.queue.performEnqueued()` delivers to the outbox.

- Views are ordinary templates under `app/views/<mailer>/`: `<action>.html`
  (with `@layout(Layouts.Mailer(…))` and components as on any page) and
  `<action>.text.txt` → `<Mailer><Action>Text` (no `@layout` in text).
  `Mail.init` takes both parts and renders them at once.
- Absolute links: `baseURL.absolute(Routes.x.path(…))`. `configure.swift`
  sets `if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }`
  before `routes(_:)`; development and testing default to
  `http://localhost:8080`, every other environment refuses to boot without
  it (`BaseURLError.notSet`). Never write `?? "http://localhost:8080"` — it
  defeats the refusal.
- The sender is configuration: `app.cumulus.mail.defaultFrom =
  EmailAddress(…)` (Rails' `default from:`). `Mail` has no `from`; with no
  default, delivery throws `MailDeliveryError.noSender`.
- The one header is `listUnsubscribe:` (writes the RFC 8058 pair). No
  headers dictionary. A control character (CR, LF, NUL, NEL…; tab is fine)
  in the recipient, sender, subject or `listUnsubscribe` is refused at
  delivery with `.unsafeHeaderValue(field:)`, naming the field, never the
  value.
- `app.cumulus.mail.delivery` defaults to `.log` (logs, sends nothing).
  `.file(directory:)` writes one `.eml` per mail (`<UTC timestamp>-<recipient>.eml`,
  text then HTML part, bodies 8-bit); `cumulus new` selects
  `.file(directory: "tmp/mail")` in development and git-ignores `tmp/mail/`.
  Rails: `delivery_method :file`.
  Once `defaultFrom` is set, every environment but development and testing
  refuses to boot on `.log` with `MailConfigurationError.logDelivery(environment:)`
  (ADR 0052; `assets` exempt); an app with no sender boots on `.log`.
- In tests, `let outbox = app.cumulus.mail.recording()` swaps in an in-memory
  `Outbox` (CumulusTesting; Rails: `ActionMailer::Base.deliveries`).
  `outbox.last(to: "a@example.com")` is a `SentMail` (`mail`, `from`,
  `linkPaths`); `outbox.all` is in delivery order. `sent.linkPaths` are the
  HTML part's `href`s on `app.cumulus.baseURL` as path and query, for
  `TestBrowser` to follow. It does not read the text part.
- Production sends with `.sendGrid(apiKey:sandbox:)` (#299): one POST to
  SendGrid's v3 Mail Send through `client`. `mail.metadata`
  (`[String: String]`) is sent as the personalization's `custom_args` and
  comes back on every event; `mail.tracking = [.opens, .clicks]` turns on
  open and click tracking for that mail, off by default (ADR 0078). File and
  log delivery ignore both.
  2xx returns; 429/5xx → `.unavailable(status:)`; other statuses →
  `.rejected(status:body:)` with SendGrid's body; no response →
  `.transport`. The app reads `SENDGRID_API_KEY` in `configure.swift`
  (the generated app carries the block commented); the framework never
  reads the environment and never logs or prints the key.
- **Mail templates get the empty `RenderContext()`**: `context.flash`, the
  CSRF members and `importmapTags` are empty, and `context.assetPath` is
  relative — don't use it in a mail. Use absolute URLs for images.
- **A mail template must not read a `RequestLocal`** (`Current.site`): there
  is no request, and the read traps. Pass what the layout needs as props.

## Attachments (CumulusCore and CumulusData, ADR 0069, ADR 0082 and ADR 0091)

#437 landed Disk storage, public and private attachments, the `/uploads/`
middleware and `attach`; #438 the `vips` variant builder (ADR 0084). Rails
analogue: Active Storage (`has_one_attached`, `ActiveStorage::Blob`, the
Disk service, `rails_blob_path`, `send_blob_stream`, `purge_later`), with
no callbacks and no `blobs` collection.

```swift
// configure.swift — before FileMiddleware, before routes(_:)
try app.cumulus.attachments.configure(
    root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)

// app/models/ImageVariant.swift — the only sizes /uploads/ serves
enum ImageVariant: AttachmentVariant {
    case card, column
    var transform: ImageTransform {
        switch self {
        case .card: .limit(width: 400, format: .webp(quality: 80))
        case .column: .fill(width: 768, height: 432, format: .original)
        }
    }
}

@Model("posts")
struct Post {
    var id: ObjectID; var title: String
    var featuredImage: Attachment?                                                    // has_one_attached
    static var readonlyFields: [PartialKeyPath<Post>] { [\.featuredImage] }           // required (ADR 0094)
}
@Model("exports")
struct Export { var id: ObjectID; var file: PrivateAttachment? }                    // no URL at all

static let adminPosts = Resources(…).acceptingUploads(upTo: "10mb")   // the size cap is the route's

// update: a refused file is a field error (422). `attach` runs `save`, writes the field
// by itself, then purges the file that write replaced
do {
    try await req.attachments.attach(draft.featuredImage, to: \.featuredImage, of: &post, on: req.db) {
        try await $0.save(on: req.db)
    }
} catch let failed as ValidationFailed<Post> {
    return .invalid(render(AdminPostsEdit(post: post, errors: failed.errors.fullMessages)))
}
// an image already in storage (`store(_:filename:accepting:)`) attaches the same way
try await req.attachments.attach(image, to: \.featuredImage, of: &post, on: req.db) { try await $0.save(on: req.db) }
// "Remove image": clears the stored field and removes its file, no save
try await req.attachments.purge(\.featuredImage, of: &post, on: req.db)
// destroy: purge explicitly after a removal
if try await post.delete(on: req.db) { await req.attachments.purge(post.featuredImage) }

// a job: no request needed
export.file = try await job.application.cumulus.attachments.storePrivate(data, filename: "x.zip", contentType: .zip)
// the admin download, behind its filter: streamed, Content-Disposition: attachment
return try await req.attachments.download(file)

// an upload of any type, kept private (ADR 0092): the spool file is moved, never read into memory
let stored = try await req.attachments.storePrivate(upload)   // upload: UploadedFile
// a route that shows video, audio and PDFs in the browser and downloads the rest
return try await req.attachments.serve(stored)
// a component picks its element from the type: .video, .audio, .pdf, or nil (a download link)
switch stored.inlineType?.kind { … }

// a public original's bytes (ADR 0091), e.g. to copy an image into an export
guard let bytes = try await job.application.cumulus.attachments.read(image) else { continue }  // nil: not on disk
```

```html
@if let image = post.featuredImage {
  <img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.card, .column]) }>
}
```

- **Refused, never stored:** anything but JPEG, PNG, GIF or WebP by its
  *bytes* (the client's type and filename are ignored), SVG and HTML
  renamed `.png` included, an empty file, and more than 40 megapixels.
  `attach` makes that a `ValidationFailed<M>` on the field; a bare
  `store(_:accepting: .images)` throws `AttachmentRefused`, which
  `Group(errors: .json)` answers 422.
- Storage failures (unwritable or missing root, full disk) are
  `AttachmentError.writeFailed`: a 500 page, and no document refers to the
  missing file. Outside development and testing, boot is refused for an
  unwritable root (`rootNotWritable`) and for an upload route with no
  `configure` (`uploadRouteWithoutStorage`); every command but `assets`
  needs the volume mounted.
- Keys are 32 lowercase hex characters (`AttachmentKey`); filenames never
  reach a path. URLs are `/uploads/<key>/original.<ext>` and
  `/uploads/<key>/<spec>.<ext>`, served `inline` with `nosniff`, immutable
  outside development and testing. A spec outside the registered enum is
  a 404.
- **Variants are built lazily** (Rails' `variant(...).processed` on first
  view): a registered variant not on disk is made by running `vips
  thumbnail` as a child process (never a linked library), at most two at
  once, coalesced per variant, killed after 30 s. A timeout is a 503, and
  that variant answers 503 for 10 minutes without a rebuild; a build
  that waited 10 s for a slot is a 503 too. Any other failed build (truncated
  original, vips error) is logged with key, spec and stderr and answers the
  500 page; nothing partial is ever left, and the next request tries again.
  A variant is never served without its original (`purge` removes the
  original first); a purge during a build is a 404. A served file is opened
  once and streamed from that descriptor, so a request racing a purge gets
  a 404 or the whole file, never a 500 (ADR 0084, amended 2026-12-17).
  Variants drop EXIF/GPS/ICC (sRGB
  first), apply EXIF orientation, and an animated GIF gives its first
  frame. The child's environment is four fixed variables, none of the
  server's secrets.
- **vips is a deploy dependency:** `libvips-tools` in the runtime image (a
  commented line in the generated `Dockerfile`, which also has a writable
  `storage/` on a compose volume, #661),
  `brew install vips` on macOS. Outside development and testing, boot is
  refused (`AttachmentError.vipsUnavailable`) when a variant set is
  registered and `vips --version` does not run (`assets` exempt). In
  development and testing without vips, a variant URL serves the original
  with `no-cache`.
- Files live under the root: `public/`, `private/`, `tmp/uploads/` (the
  upload spool) and `tmp/variants/` (variants being built); both `tmp/`
  directories are swept at `serve` boot. Never under `public/` of the
  app: `FileMiddleware` would serve private files.
- A rich-text image: `Attachment(rebuiltFrom: reference)` (nil for a bad
  key or type), then `await req.attachments.exists(image)` before rendering.
- **Reading bytes:** `read(_:) async throws -> Data?` takes a public
  `Attachment` only and reads the original, never a variant, whole into
  memory. A file not on disk (stray, purged or private key, wrong type) is
  `nil`; anything else (unreadable, a directory or FIFO at the path) throws
  `AttachmentError.readFailed`, and `notConfigured` before `configure`.
  A private file has no read: `download(_:)` and `serve(_:)` are its only
  ways out.
- **Showing a private file (ADR 0092):** `serve(_:)` is the only inline
  path. It shows an `InlineType` (MP4, WebM, M4A, MP3, WAV, Ogg, PDF; a
  closed enum) with its own content type, `nosniff`, an ETag and one byte
  `Range`, and sends anything else exactly as `download(_:)` does, so an
  uploaded page or script never runs on the site. `storePrivate(upload)`
  takes the type from the bytes, never the declared type or extension;
  `storePrivate(data, filename:, contentType:)` trusts the type the app
  names, so never pass it a client's. Neither `serve` nor `download` checks
  access: the route's filters do.
- In tests: `try app.cumulus.attachments.configureTemporaryRoot()` (or
  `(variants:)`) — a fresh temp root removed at shutdown. Framework tests
  that build real variants skip without vips (`.enabled(…) { await
  TestVips.isAvailable() }`) and run in the `swift:6.2-noble` container;
  builder behaviour is tested with a fake `vips` script, never skipped. Test files write
  the type as **`CumulusCore.Attachment`**: Swift Testing has its own
  `Attachment`, and the bare name is ambiguous there.

## Testing rules

- Swift Testing only (`@Test`, `#expect`, `@Suite`).
- Apps link the `CumulusTesting` product (`RenderedForm`, `TestBrowser`,
  `RenderedTurboStreams`) in `AppTests` only, never in `App`. `TestDatabase` is `package`: it is
  Cumulus's own `cumulus_test` database, not an app's.
- Template compiler changes = golden files (see /golden), reviewed by hand.
- ODM/queue = real MongoDB (env CUMULUS_TEST_MONGO_URL), skip cleanly when
  absent, never mock MongoKitten.
- Storage = a real temp directory: `app.cumulus.attachments.configureTemporaryRoot()`,
  never a mocked filesystem and never a root in the working directory.
- Every public API lands with doc comments naming its Rails analogue.

## Hard boundaries

- Dependencies stay: Vapor, MongoKitten, swift-argument-parser (ADR required
  to add). CumulusTemplates stays dependency-free.
- No Redis, no Node, no SQL, no Fluent (ADRs 0001/0003).
- Framework code never contains Prose-specific logic; app code never
  contains framework workarounds — gaps get filed and fixed on the right
  side of the boundary.
