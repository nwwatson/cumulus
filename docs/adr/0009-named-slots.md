# 0009 — Named slots: `name: Slot?` declared, `@slot(name)` rendered, `@fill(name) { … }` filled

**Status:** accepted · 2026-09-24 · extends 0004 (does not supersede it)

A template declares a named slot as a prop typed exactly `Slot?`, renders it
with `@slot(name)`, and a page fills it with a top-level `@fill(name) { … }`
block placed between its `@layout(…)` and its body. The same prop can also be
passed as an ordinary Swift value. The default slot (`children: Slot`,
`@children`) is unchanged.

```html
<!-- app/views/layouts/public.html -->
@template(title: String, head: Slot?, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <title>{ title }</title>
    <meta name="viewport" content="width=device-width,initial-scale=1">
    @slot(head)
    <JSONLD data={ Organization(site: Current.site) } />
  </head>
  <body><main class="site-main">@children</main></body>
</html>

<!-- app/views/posts/show.html -->
@template(post: Post, author: Identity, category: Category?, tags: [Tag])
@layout(Layouts.Public(title: "\(post.title) — \(Current.site.name)"))
@fill(head) {
  <PostMetaTags post={ post } author={ author } tags={ tags } />
  <JSONLD data={ ArticleSchema(post: post, author: author, tags: tags) } />
  <JSONLD data={ BreadcrumbSchema(post: post, category: category) } />
}
<article><h1 class="post-detail__title">{ post.title }</h1> …</article>
```

**Why now.** M1, issue #29. ADR 0004 left named slots out and said M1
already needed one. `layouts/application.html.erb:24` is
`<%= yield :head %>`, and four M1 public pages fill it with meta, Open
Graph, Twitter card, canonical and JSON-LD tags: `posts/index.html.erb:3`,
`posts/show.html.erb:3`, `authors/index.html.erb:3` and
`authors/show.html.erb:3`. #123 (the public layout) is blocked on this
record, and #124 and #125 (the pages) depend on it. M2 needs the same thing
again: `admin/posts/edit.html.erb:4` fills `:top_bar_actions`, which
`layouts/admin_editor.html.erb:51` yields, and it does so inside
`if @post.persisted?`.

## ADR 0004's forward-compatibility claim held

0004 claimed its shape would extend to `@template(head: Slot?)` rendered by
`@slot(head)` without revisiting the declaration side or inventing string
keys. It did. This record keeps both spellings exactly and adds only the
fill side, which 0004 did not need because `@layout` supplies `children`.
`Slot`, `Layout` and the `@layout` construct-assign-render codegen are
unchanged. Nothing in 0004 or 0008 is contradicted, so this record extends
them rather than superseding them.

## Generated Swift

A `Slot?` prop becomes a `var` defaulted to `nil`, kept in declaration
order. Like `children`'s `.empty`, the default lets a layout expression that
names no slot, such as `Layouts.Public(title: …)`, compile. Each `@fill`
adds one assignment to 0004's construct-assign-render sequence, in source
order, before `children`:

```swift
// posts/show.html
var layout = Layouts.Public(title: "\(post.title) — \(Current.site.name)")
layout.head = Slot { buffer, context in
  #sourceLocation(file: "app/views/posts/show.html", line: 4)
  PostMetaTags(post: post, author: author, tags: tags).render(into: &buffer, context: context)
  …
}
layout.children = Slot { buffer, context in … }
layout.render(into: &buffer, context: context)

// layouts/public.html
var head: Slot? = nil
…
self.head?.render(into: &buffer, context: context)   // @slot(head)
```

`@slot(name)` emits `self.name?.render(into:context:)`. The explicit `self.`
reads the stored property even when an `@if let head { … }` has shadowed it
with an unwrapped local, so both `@slot(head)` and
`@if let head { <div class="x">@slot(head)</div> }` compile. An unfilled
slot renders nothing.

## Decided edges

- **Only `Slot?` declares a named slot.** A prop other than `children`
  typed plain `Slot` is a template-compiler error that suggests
  `name: Slot?`. There is no point at which a named slot could be *required*:
  the layout value is built before any fill is assigned, so a non-optional
  named slot would need an `.empty` default and would claim a requirement it
  cannot enforce. The golden `diagnostic-slot-passed-as-attribute` changes its
  header from `body: Slot` to `body: Slot?`.
- **`@slot(name)` must name a declared `Slot?` prop.** Otherwise it is
  `undeclaredSlot`, the counterpart of 0008's `undeclaredChildren`.
  `@slot(children)` is refused and the message suggests `@children`: one
  spelling per slot. `@slot` follows `@children`'s placement rule exactly
  (0008: element content on every path, same refusals, same loop and join
  rules), and it does not change the markup context.
- **A declared `Slot?` that no `@slot` renders is a warning**, for the same
  reason 0004 warns when `@children` never appears. Passing it on as a value,
  as in `Layouts.Public(title: t, head: head)`, is a use and does not warn.
  The implementing plan decides how to detect that.
- **`@fill` sits at the top level, after `@layout` and before the body.**
  Anything else is `fillOutOfPlace`, including a fill inside an `@if`, a
  loop or the body markup, and a fill after body content. This is the one
  real divergence from Rails, and it is forced by the rendering model: the
  layout writes its `<head>` into the buffer before the page body runs, so a
  fill must be assigned before `layout.render`. Rails can put `content_for`
  anywhere only because it renders the page to a `String` before the layout
  (see Rejected). Whitespace and template comments may sit between fills.
- **Conditional content goes inside the fill:**
  `@fill(topBarActions) { @if post.isPersisted { … } }`. The slot is then
  non-`nil` but may render nothing. That is correct for a bare
  `@slot(topBarActions)`. A layout that wraps its slot in `@if let` renders
  the wrapper in that case. That is accepted, and M2's port decides if it
  matters.
- **Other `@fill` refusals:**
  - `@fill` in a file with no `@layout` is `fillWithoutLayout`.
  - `@fill(children)` is refused, because the body is the children.
  - Filling the same name twice is `duplicateFill`. Rails appends; here a
    second fill is always a mistake that the author should see.
- **A fill's body is checked from a fresh markup context**, like a component
  body. It runs at the callee's `@slot`, which the callee's own compilation
  has proved is element text. Its exit state is discarded.
- **Filling a slot the layout does not declare is a Swift compile error**
  that costs the compiler nothing, and it is the one issue #29 asks for:
  *value of type 'Layouts.Public' has no member 'sidebar'*, reported at the
  `@fill` line through its `#sourceLocation`. The template compiler cannot
  see the layout's header because it compiles one file at a time, and it
  does not need to. Filling a non-slot prop fails the same way, as an
  assignment to a `let` or as a type mismatch. This is pinned by a
  type-checking test, not a template-compiler golden.
- **Components have the same capability, spelled the same way.** Passing a
  slot as a value works today and stays: `<Card header={ header } />`, and a
  nested layout forwarding its own slot with
  `@layout(Layouts.Public(title: t, head: head))`. `@fill(name) { … }` inside
  a component body means the same thing as it does after `@layout`. It is
  **refused for now** as `fillInComponentBody`, whose message names this
  record, because no M1 or M2 Prose component needs it. When one does, the
  codegen is 0004's construct-assign-render inside a `do { }`, not new
  syntax. That keeps layouts and components from diverging, which is what
  0004 exists to prevent.
- **Reserved names** (0008) are unchanged. `slot` and `fill` are directive
  keywords, not header names.

## Rails analogue and the divergence

`content_for :head { … }` / `yield :head` / `content_for?(:head)`, backed by
a runtime `@view_flow` hash keyed by symbol. Cumulus diverges in four ways:

1. The slot is a declared, typed member of the generated struct. A layout
   says `head: Slot?` in its header, and a page filling a slot the layout
   does not declare is a compile error. There are no symbol or string keys.
2. Fills are hoisted to the top of the page rather than allowed anywhere,
   because rendering passes one buffer through every layer instead of
   rendering each layer to a string.
3. Filling twice is an error, not an append.
4. `content_for?` needs no API: it is `@if let head`.

## Rejected

- **`head: SafeHTML?` with no new syntax.** Priced honestly, it works:
  - The page writes
    `@layout(Layouts.Public(title: t, head: PostsShowHead(post: post).renderedHTML(context: context)))`
    and the layout writes `{ head }`.
  - The extra `String` is cheap for a `<head>` fragment and is not the
    reason for rejecting this, unlike #6's per-layer cost.
  - It is rejected because it makes the compiler-internal `render`
    parameter `context` part of the page's API.
  - It also moves each page's head into a separate file used only once
    (four in M1), away from the page it describes.
  - It cannot move into the controller either: a controller holds no
    `RenderContext` (ADR 0006 defers rendering to `encodeResponse`), and
    `SafeHTML` is deliberately impossible to assemble from pieces.
- **A `Slot.init(_ template:)` initializer plus `@slot`, with no fill
  directive.** This is the smallest honest option. It needs the same four
  single-use files, it hides the head content from anyone reading the page,
  and it adds public API to CumulusView that only this workaround uses.
- **A `@head { … }` directive** (the #124 draft's sketch). It fits Prose
  exactly, but it puts the slot name into the grammar, and M2's
  `top_bar_actions` would need a second keyword.
- **Rails-faithful `@fill` anywhere, including inside `@if` or mid-body.**
  The page body would have to render to a `String` before the layout so that
  late fills could land in the `<head>`. That is the intermediate string per
  layer #6 rejected, plus ordering rules the author cannot see. More magic
  than it is worth.
- **Markup-valued component attributes** (`<Card header={ <h2>…</h2> }>`).
  Attribute values are Swift expressions (ADR 0002), and giving them a
  second grammar is not worth it.

## Consequences

- **CumulusTemplates** gains:
  - two directive keywords (`@slot`, `@fill`) and two AST nodes;
  - `Slot?` recognition in `TemplateProp`, and the `var … = nil` lines in
    property emission;
  - per-fill assignments in `@layout` codegen;
  - errors: `plainSlotProp`, `undeclaredSlot`, `childrenNamedInSlot`
    (covers both `@slot(children)` and `@fill(children)`),
    `fillWithoutLayout`, `fillOutOfPlace`, `duplicateFill` and
    `fillInComponentBody`;
  - one warning: a declared slot that is never rendered.
- **CumulusView** is unchanged. `Slot` already carries everything. There is
  no new dependency and no migration.
- **Goldens:** `layout-named-slot-filled` and `layout-named-slot-nil`, one
  `diagnostic-*` per new error, and the header change to
  `diagnostic-slot-passed-as-attribute`. A type-checking test pins the Swift
  error for filling an undeclared slot.
- **#123** writes `@slot(head)` in `Layouts.Public`. **#124** and **#125**
  write `@fill(head) { … }`, which replaces the `@head { … }` sketch in the
  #124 draft. The `JSONLD` component stays #123's work: interpolation inside
  `<script>` is refused (ADR 0005), and this record does not reopen that.
- **cumulus-conventions** documents declaring, rendering, filling and the
  placement rule.
