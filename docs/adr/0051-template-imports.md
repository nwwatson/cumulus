# 0051 — Generated templates import Foundation and CumulusData

**Status:** accepted · 2026-12-09 · extends 0002 (templates)

Issue #166. A generated template file carried one import, `import
CumulusView`. Swift resolves top-level names per file, so a template could use
*members* of a value whose type lives elsewhere (`publishedAt.iso8601`,
`post.id`) but could not *name* the type: a prop typed `[ObjectID: Identity]`,
or `Date()` and `Calendar(…)` in an expression, failed with "cannot find type
'ObjectID' in scope". ADR 0002, 0004 and 0007 do not say how a template gets
imports.

## Pulling need (M3, carried from M1/M2)

prose-swift carries four app types that exist only because of this gap, each
labelled "cumulus#166": `PostPageCard`, `AuthorCard` and `FeedItem` resolve
the ODM's batched `[ObjectID: …]` maps in Swift because the templates
(`components/post_page.html`, `authors/index.html`, `feeds/index.xml`) cannot
take those maps as props; `Today` exists because `layouts/public.html` cannot
write `Calendar(identifier: .gregorian).component(.year, from: Date())`. M3's
pages add more: `admin/mailing_lists/index.html.erb` reads
`@subscriber_counts.fetch(list.id, 0)`, an `[ObjectID: Int]` prop.
ADR 0042 decision 11 already said mail does not wait on this; mail templates
get the same imports anyway, because the preamble is shared by every format.

## The surface

Nothing new to write. A template names `Date`, `Calendar`, `URL`, `ObjectID`
and the other public types of Foundation and CumulusData directly:

```html
@template(lists: [MailingList], subscriberCounts: [ObjectID: Int])
@for list in lists {
  <tr><td>{ list.name }</td><td>{ subscriberCounts[list.id, default: 0] }</td></tr>
}
```

```html
@template(page: Int, posts: [Post], authors: [ObjectID: Identity], categories: [ObjectID: Category], nextPage: Int?)
@for post in posts {
  <PostCard post={ post } author={ authors[post.authorID] } category={ post.categoryID.flatMap { categories[$0] } } />
}
```

```html
<SiteFooter name={ Current.site.value.name } year={ Calendar(identifier: .gregorian).component(.year, from: Date()) } />
```

## The decision

1. **Every generated file opens with the same three imports**, in this order,
   for every format (HTML, XML/RSS, text):

   ```swift
   import Foundation
   import CumulusData
   import CumulusView
   ```

   The list is fixed by codegen. There is no `@import` directive and no
   per-app configuration.
2. **Why these three.** They are the modules an app's own types are built
   from: models are `@Model` structs over `ObjectID` and `Date`; views render
   through CumulusView. Vapor, MongoKitten and CumulusCore stay out — nothing
   in the port needs to name their types in a template, and Vapor's and
   BSON's names (`Document`, `Environment`, `Request`) are the ones most
   likely to collide.
3. **Collisions.** An app type with the same name as an imported one wins
   (Swift prefers the current module), so the wider set of names cannot
   shadow app code. No public type of CumulusData or CumulusView shares a
   name with a Foundation top-level type, and neither module `@_exported`s
   anything, so BSON's `ObjectId` and MongoKitten's names do not leak in.
   *(ADR 0060: CumulusData now re-exports the one name `ObjectId`, by a scoped import, so its conformances reach template files.)*
4. **What it requires of a target.** A target that applies
   `CumulusTemplatePlugin` must link CumulusData. Every app does, through the
   `Cumulus` product; `CumulusFixtures` does directly. The repo's
   `CumulusViewTests`, which compiles byte-identical copies of the codegen
   goldens (`CompiledGoldens/`), gains a test-only dependency on CumulusData.
5. **CumulusTemplates stays dependency-free.** It only emits the import
   lines as text; it still imports nothing itself.

## Rails analogue and the divergence

ERB runs inside an `ActionView::Base` instance in a process where every
constant is autoloaded: a view can write `Date.current`, `Time.zone`, any
model or any gem's class. Swift has no autoloading and resolves top-level
names per file, so the compile-time equivalent is a choice of imports made by
codegen. Cumulus picks a small fixed set rather than "everything the target
links", trading a little of Rails' reach for names that stay predictable.

## Rejected

- **An `@import Module` header directive.** Explicit, but every template that
  shows a date or takes an id map would repeat the same line, for no safety
  the fixed set lacks; Rails has no such line either.
- **App-declared typealiases** (`typealias ObjectID = CumulusData.ObjectID` in
  app code). The status-quo workaround; every app would repeat it.
- **The plugin imports every module the target depends on.** More magic than
  it's worth: the visible names, and so the ambiguity errors, would depend on
  the app's `Package.swift`, and Vapor's and MongoKitten's names would reach
  every template.

## Consequences

- One change to `TemplateCodegen`'s preamble; every expected-Swift golden and
  its `CompiledGoldens/` copy gains two lines.
- The prose-swift workarounds (`PostPageCard`, `AuthorCard`, `FeedItem`,
  `Today`) can go; removing them is port work, not this ADR's. `Today` may
  stay for its UTC pin. `ShareLinks` stays: it exists to unit-test the URL
  encoding.
