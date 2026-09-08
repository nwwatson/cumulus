---
title: "Design: slot syntax for layout body and component children (ADR 0004)"
labels: [complexity:high, area:templates, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M0. Layouts (#6) and components with children (#7) are both on the epic and
both need a way for the *declaring* template to say "the wrapped content
goes here". ADR 0002 locks only the *call* side — `@layout(Layouts.Public(
title: post.title))` and `<Card title="Recent">…</Card>` — and is silent on
the declaration side: how `Layouts.Public` marks its body slot, how `Card`
renders its children, and what Swift type a slot has. #6 currently says
"declares its content slot in a way that reads naturally in HTML and
type-checks", which is a design question, not a criterion. Two issues
implemented independently will invent two syntaxes; golden files written
against either are then thrown away. This is exactly the case
`/design-api` exists for, and the ADR must land before #6 or #7 starts.

## App-developer API
What a developer writes in the Prose port — the ADR must settle all three
files. Candidate shapes to evaluate (not a decision):

```html
<!-- app/views/layouts/public.html -->
@template(title: String, children: Slot)       <!-- (a) slot as a typed prop -->
<html><head><title>{ title }</title></head>
<body>
  <main>{ children }</main>                     <!-- (b) render via interpolation, or -->
  <main>@children</main>                        <!-- (c) a dedicated directive, or -->
  <main><slot /></main>                         <!-- (d) HTML-flavoured marker -->
</body></html>

<!-- app/views/posts/show.html -->
@template(post: Post)
@layout(Layouts.Public(title: post.title))
<article>{ post.title }</article>

<!-- app/views/components/card.html -->
@template(title: String, children: Slot)
<section class="card"><h2>{ title }</h2>{ children }</section>
```

The Swift type of the slot is the real decision: a `Template`-typed
existential, a `(inout HTMLBuffer, RenderContext) -> Void` closure, or a
pre-rendered `SafeHTML`. The last is rejected up front — #6 requires
buffer-passing with no intermediate `String` per layer.

## Rails analogue / deliberate divergence
`yield` in layouts; `content` / slots in ViewComponent; `content_for` for
named slots (explicitly out of scope). Divergence: the slot is a typed
parameter of the generated struct, so a layout that needs a body cannot be
constructed without one, and a component that declares no slot rejects
children at compile time — neither is expressible in ERB.

## Acceptance Criteria
- [ ] `docs/adr/0004-…md` is accepted and specifies: the declaration syntax
      for the single default slot in both layouts and components; the
      slot's Swift type; the generated Swift for a `@layout` page and for a
      children-bearing component call; and the naming (`children`, `body`,
      or other) used consistently in both.
- [ ] The ADR decides, with a stated reason, each edge: a self-closing call
      `<Card title="x" />` to a component that declares a slot (empty slot
      vs. compile error); children passed to a component with no slot
      (compile error via `#sourceLocation`, expected); a layout whose slot
      is rendered twice or not at all (allowed, warning, or error).
- [ ] The ADR names the rejected alternatives from the candidate list above
      and why — "more magic than it's worth" is an acceptable verdict for
      any of them (CLAUDE.md prime directive 4).
- [ ] The ADR states the explicit non-goal: named/multiple slots
      (`content_for :sidebar`) are filed as a `kind:gap` only when a Prose
      page in M1 needs them.
- [ ] #6 and #7 have `needs-adr` removed, link the ADR, and their
      acceptance criteria are rewritten to name the chosen syntax.
- [ ] `.claude/skills/cumulus-conventions` documents the chosen slot syntax
      alongside the component-naming convention #7 already requires.
- [ ] An input-only golden fixture pair (`layout-basic/input.html` +
      page, `component-children/input.html`) is committed alongside the
      ADR so #6/#7 start from an agreed expected input.

## Tests
None — this is a design issue. Its output is the ADR and the input-side
golden fixtures; #6 and #7 carry the tests.

## Out of scope
Implementation (#6, #7). Named slots. Passing slots as attributes
(`header={ … }`). Dynamic component dispatch. Form-builder tags
(`<TextField field={ \.title } />`) are already locked by ADR 0002 and
arrive in M2.
