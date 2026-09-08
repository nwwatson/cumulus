# 0004 — Slot syntax: `children: Slot` declared, `@children` rendered

**Status:** accepted · 2026-09-08

A template declares its single default slot as a prop named `children` of type
`Slot` in the `@template` header, and renders it with the `@children`
directive. The rule is identical in layouts and components — there is no
separate layout language.

```html
<!-- app/views/layouts/public.html -->
@template(title: String, children: Slot)
<!DOCTYPE html>
<html>
  <head><title>{ title }</title></head>
  <body><main class="site-main">@children</main></body>
</html>

<!-- app/views/posts/show.html -->
@template(post: Post)
@layout(Layouts.Public(title: post.title))
<article><h1>{ post.title }</h1></article>

<!-- app/views/components/card.html -->
@template(title: String, children: Slot)
<section class="card"><h2>{ title }</h2><div class="card__body">@children</div></section>
```

**Why now.** M0 (#25), blocking layouts (#6) and components (#7). ADR 0002
locked the *call* side — `@layout(…)`, `<Card>…</Card>` — and is silent on the
declaration side; two issues implemented independently would invent two
syntaxes and throw away the golden files written against either.

**The Prose need.** Every Prose layout ends in a bare `yield`
(`application.html.erb:87`, `admin.html.erb:56`, `mailer.html.erb:38`), which
is M0's acceptance case. No Prose partial takes a block, so *component*
children is not pulled by M1; it is pulled by `<Form model={ post }>…</Form>`,
already locked by ADR 0002, arriving in M2. Settling one syntax for both now
is the point of this record.

## The runtime type

`Slot` is a `Sendable` struct wrapping a buffer-passing closure, in
CumulusView:

```swift
public struct Slot: Sendable {
  private let body: @Sendable (inout HTMLBuffer, RenderContext) -> Void
  public init(_ body: @escaping @Sendable (inout HTMLBuffer, RenderContext) -> Void)
  public static let empty: Slot
  public func render(into buffer: inout HTMLBuffer, context: RenderContext)
}

/// A template that wraps a body. Conformance is emitted for any template
/// declaring `children: Slot`.
public protocol Layout: Template { var children: Slot { get set } }
```

A closure, not `any Template`: a page body is not a named template, so an
existential would force codegen to synthesize a struct per body purely to
capture the enclosing scope (`@for` variables and all); closures capture for
free. Not a pre-rendered `SafeHTML`: that is an intermediate `String` per
layer, which #6 rules out.

`@children` emits exactly `children.render(into: &buffer, context: context)`.
Rendering stays buffer-passing at every layer.

## Generated Swift

`@layout(expr)` constructs the layout from the pass-through Swift expression,
assigns the page body as its `children`, and renders it:

```swift
public struct PostsShow: Template {
  public let post: Post
  public func render(into buffer: inout HTMLBuffer, context: RenderContext) {
    var layout = Layouts.Public(title: post.title)
    layout.children = Slot { buffer, context in
      #sourceLocation(file: "app/views/posts/show.html", line: 3)
      buffer.raw("<article><h1>")
      buffer.text(post.title)
      buffer.raw("</h1></article>")
    }
    layout.render(into: &buffer, context: context)
  }
}
```

A children-bearing component call is generated at both ends, so it passes the
slot directly: `Card(title: "Recent", children: Slot { buffer, context in … })`.

Nested layouts follow without special cases: a layout carrying its own
`@layout` sets the outer layout's `children` to a closure that renders its own
body, `@children` included.

## Decided edges

- **`children` is a reserved prop name.** `@template(children: String)` is a
  template-compiler error with a clear message, not a confusing Swift one.
- **`<Card title="x" />` on a slot-declaring component is legal**, with an
  empty slot. The generated memberwise init defaults `children: Slot = .empty`.
  The same default is what lets the pass-through Swift in
  `@layout(Layouts.Public(title: post.title))` — which names no `children:` —
  compile. One rule, two uses. The cost accepted: no compile-time "you forgot
  the body", which is harmless because `@layout` always supplies one.
- **Children passed to a component that declares no slot is a Swift compile
  error** — its init has no `children:` label, so Swift reports *extra argument
  'children' in call* at the `#sourceLocation` template line. Free, and exactly
  the diagnostic wanted.
- **`@children` more than once is allowed** and renders the body twice, as
  `yield` twice does in ERB.
- **`@children` zero times in a template that declares it is a
  template-compiler warning** — it silently discards content the caller passed,
  which is bug-shaped — but not an error: a template mid-edit should not hard
  fail. `@children` inside an `@if` is one lexical occurrence, so zero
  occurrences is unambiguously dead.

## Rails analogue and the divergence

`yield` in layouts; `content` in ViewComponent. The divergence is that the slot
is a typed member of the generated struct rather than a runtime `@view_flow`
lookup: a component that declares no slot rejects children at compile time, a
layout cannot be rendered without a body, and the `@template` header remains
the complete typed contract of the file. ERB can express none of this.

## Non-goal: named slots

Named slots (`content_for :sidebar`) stay out. They are filed as a `kind:gap`
only when a Prose page needs them — but honestly: **M1 needs one already.**
`application.html.erb:24` is `<%= yield :head %>`, filled by `posts/index`,
`posts/show`, `authors/index` and `authors/show` with meta/OG/JSON-LD tags. So
forward-compatibility was a hard constraint on this decision, not a nicety:
the chosen shape extends to `@template(head: Slot?)` rendered by `@slot(head)`
without revisiting the declaration side or inventing string keys. That
constraint is what eliminated the two rejected alternatives below that could
not express it.

`content_for(:title)` is not a slot — it is a `String`, and ports to an
ordinary typed prop.

## Rejected

- **`{ children }` interpolation instead of `@children`.** Tempting: no new
  syntax, and `HTMLBuffer` already overloads on `SafeHTML`. But a `Slot` needs
  the `RenderContext`, which `{ }` codegen does not pass, so it would mean
  converting every interpolation to type-directed `emit(_:into:context:)`
  overloads — reopening #5 and diluting the sentence the XSS policy is written
  in: *braces hold values, and only `SafeHTML` values render raw*. A slot is
  control flow, and `@` is this language's sigil for control flow.
- **`<slot />`.** Looks like an element it is not, and its named form is
  `<slot name="head">` — stringly-typed, against CLAUDE.md.
- **Implicit `@children` with no header declaration.** Inferable, and it saves
  a line, but the `@template` header stops being the complete contract and it
  cannot express `Slot?`. More magic than it is worth.
- **Naming it `body` or `content`.** `body` collides visually with the `<body>`
  element beside it in every layout; `content` is vaguer than either and is
  already taken by `HTMLBuffer.content`.

## Consequences

CumulusView gains `Slot` and `Layout`. CumulusTemplates gains one token
(`@children`), one AST node, `Slot`-typed prop parsing, two diagnostics
(reserved name, zero occurrences), and the `@layout` construct-assign-render
codegen. The `{ }` interpolation and escaping path is untouched — this record
deliberately does not reopen ADR 0002's XSS policy or #5. No new dependency.
#6 and #7 lose `needs-adr` and restate their criteria in this syntax; the
conventions skill documents it.
