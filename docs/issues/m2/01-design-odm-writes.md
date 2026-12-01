---
title: "Design: the ODM write surface — save/update/delete, validations, callbacks, partial updates"
labels: [complexity:high, area:odm, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M2. "Write and publish a post" is the first time the port changes a
document after creating it. Today CumulusData only inserts
(`Model+Insert.swift`, ADR 0013 §11). That file's doc comment says
outright that there are no validations and no callbacks yet ("M2"), and
ADR 0013 §11 leaves the dirty-tracking choice to M2: "a stored snapshot"
or "deriving `$set` paths from the `Draft` a form decoded into". ADR 0013
§7 says M2's `save`/create maintain `createdAt`/`updatedAt`.

What Prose needs (`app/models/post.rb`, `concerns/sluggable.rb`,
`concerns/publishable.rb`, `post/searchable.rb`):
- **Validations:** `title` presence; `meta_description` at most 160
  characters, blank allowed; `slug` presence, uniqueness and the format
  `/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/`. For users: email presence,
  case-insensitive uniqueness and format, and password complexity.
- **Callbacks:**
  - `before_validation` generates a slug only when it is blank, and
    makes it unique with `-1`, `-2`, …
  - `before_save` derives `body_plain` and `reading_time_minutes`.
  - `before_create` sets the session token and expiry.
- **Writes:** update (the edit form) and destroy (the delete button).

This ADR is one decision because the four parts interlock. Validations
run inside `save`, callbacks wrap it, and the partial-update strategy
decides what `save` sends.

## App-developer API
This is the PRD §4.1 sketch. The ADR either confirms it or diverges on
purpose:
```swift
@Model("posts")
struct Post {
  …
  static var validations: [Validation<Post>] {
    Validate(\.title, .presence)
    Validate(\.metaDescription, .length(max: 160), allowBlank: true)
    Validate(\.slug, .presence, .format(#/^[a-z0-9]+(?:-[a-z0-9]+)*$/#), .uniqueness)
  }
  static var callbacks: Callbacks<Post> {
    BeforeValidation { post, ctx in post.slug = try await post.slug.ifEmpty(then: Post.uniqueSlug(from: post.title, on: ctx.db)) }
    BeforeSave { $0.bodyPlain = PlainText(of: $0.bodyHTML); $0.readingTimeMinutes = … }
  }
}

var post = try await Post.find(\.slug, slug, on: req.db)
post.title = "New"
try await post.save(on: req.db)          // throws ValidationFailed(errors:) — or returns Bool? decide
try await post.delete(on: req.db)
if post.errors[\.title].isEmpty { … }    // or errors live on the thrown value — decide
```

Questions the ADR must answer:
1. **The `save` contract.** Does `save` throw on invalid input, or
   return `false` and leave errors on the value? Rails uses the second;
   Swift value types make "errors on the value" awkward. And does
   `insert` stay distinct from `save`?
2. **Where `ValidationErrors` live.** They have to reach a template the
   form builder (03) renders, and must carry the KeyPath for
   field-level messages.
3. **Uniqueness against the live database:** a query before the write,
   plus the unique index as the backstop. How is a duplicate-key error
   (11000) mapped back to a field error?
4. **Callback set and signature.** Which callbacks M2 needs
   (`BeforeValidation`, `BeforeSave`, `BeforeCreate`, `AfterCreate`?),
   whether they are async, and what context they get (db; the queue
   enqueue is M3).
5. **Partial updates.** Is it a stored snapshot (macro-emitted), a diff
   against the loaded document, or `$set` from a `Draft`? Name the
   failure each one allows, for example lost updates on concurrent
   edits. "Full replace, no dirty tracking" is a valid verdict for a
   single-admin blog. Say so if it wins.
6. **Timestamps per ADR 0013 §7:** which writes stamp `updatedAt`.

## Rails analogue / deliberate divergence
ActiveModel::Validations, ActiveRecord::Callbacks and `save`/`update`
with dirty tracking (`changes`, `saved_change_to_*`). Expected
divergences:
- validations and callbacks are static result-builder declarations
  checked at compile time, not runtime class macros;
- there are no string attribute names;
- if the snapshot route wins, it is done by a macro, not by
  method_missing.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-odm-writes.md` is accepted and answers the six
      questions above, each with a rejected alternative.
- [ ] The ADR shows Prose's `Post` and `User` write rules written
      in the chosen API, and each compiles mentally against ADR 0013's
      macro (no capability the macro can't provide).
- [ ] Every rejected PRD §4.1 element is named with its reason.
- [ ] `needs-adr` is removed from drafts 05–08 once the ADR is accepted.

## Tests
None. This is a design issue; drafts 05–08 carry the tests.

## Out of scope
- Transactions (PRD §8 Q4).
- Nested attribute writes.
- Optimistic locking, unless question 5 concludes it is needed.
- Enqueueing from callbacks (M3).
