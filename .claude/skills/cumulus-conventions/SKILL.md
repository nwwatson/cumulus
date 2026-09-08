---
name: cumulus-conventions
description: Cumulus framework idioms — template language syntax, ODM patterns, controller/routing conventions, and testing rules. Use when writing or reviewing any Swift or .html template code in the cumulus repo or an app built on it (e.g. the Prose port).
---

# Cumulus conventions

Authoritative sources: docs/PRD.md (scope, subsystem specs), docs/adr/
(settled decisions), CLAUDE.md (workflow). This skill is the quick idiom
reference so generated code matches the house style.

## Template language (see ADR 0002 for rationale)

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

Rules that must hold in every template you write:
- `{ expr }` is Swift, HTML-escaped unless the value is `SafeHTML`. There is
  no raw()/unsafe helper — if you need raw output, the value's type must be
  SafeHTML (sanitized upstream).
- Control flow is literal Swift after `@` (`@if let`, `@for … where`,
  ternaries inside braces). Never invent template-only syntax.
- Literal `{` `}` in text must be written `\{` `\}`.
- Components = other templates, invoked as capitalized tags; props are typed;
  prefer a component over any repeated markup.
- Forms bind KeyPaths: `<TextField field={ \.title } label="Title" />` inside
  `<Form model={ draft } …>`. Never name fields with strings.

## ODM idioms (CumulusData, see ADR 0001)

- Models are structs with `@Model("collection")`; embedded documents via
  `@Embedded` are PREFERRED over references when data is owned and read
  together (document-native thinking, not normalized-SQL thinking).
- Queries are KeyPath-typed: `Post.where(\.status == .published)`. Scopes are
  static query-builder properties (`Post.published`). No string field names
  anywhere in app code; the macro owns KeyPath→BSON path mapping.
- Aggregations use the pipeline builder, not raw Documents, unless the
  pipeline builder lacks a stage — then file the gap.
- Writes go through model `save()` (dirty-tracked `$set`), not raw collection
  updates, except in migrations.
- Migrations: declarative indexes on the model + ordered data migrations.
  Schema changes that Mongo doesn't need (new optional field) get no
  migration at all.

## Controllers and routing (CumulusCore)

- RESTful resources via the routes result builder; custom actions are a smell
  — prefer a new resource (Rails doctrine holds here).
- Mass assignment is impossible: forms decode into generated `Draft` structs,
  never into models directly.
- Anything request-scoped flows through the request context/TaskLocals, not
  globals.

## Testing rules

- Swift Testing only (`@Test`, `#expect`, `@Suite`).
- Template compiler changes = golden files (see /golden), reviewed by hand.
- ODM/queue = real MongoDB (env CUMULUS_TEST_MONGO_URL), skip cleanly when
  absent, never mock MongoKitten.
- Every public API lands with doc comments naming its Rails analogue.

## Hard boundaries

- Dependencies stay: Vapor, MongoKitten, swift-argument-parser (ADR required
  to add). CumulusTemplates stays dependency-free.
- No Redis, no Node, no SQL, no Fluent (ADRs 0001/0003).
- Framework code never contains Prose-specific logic; app code never
  contains framework workarounds — gaps get filed and fixed on the right
  side of the boundary.
