---
title: "ODM: lifecycle callbacks (BeforeValidation, BeforeSave, BeforeCreate, AfterCreate)"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-writes, 05-odm-save-update-delete, 06-odm-validations]
---
## Milestone & why now
M2. Prose computes on write:
- **Slug** (`concerns/sluggable.rb`, `before_validation`): `title.
  parameterize` when the slug is blank. The slug is made unique with
  `-1`, `-2`, … for posts only, and never regenerated after it is set.
- **Plain text and reading time** (`post/searchable.rb` and `post.rb`,
  `before_save`): `body_plain` from the content, and
  `reading_time_minutes = max(ceil(words / 238), 1)`.
- **Session token** (`session.rb`, `before_create`): a token and
  `expires_at` 14 days out.
- **User identity** (`concerns/identity_backed.rb`,
  `before_validation on: :create`): builds the identity.
  `Inflections.swift` already has `ifEmpty(then:)`, documented as "Used
  by slug callbacks".

## App-developer API
Per ADR 01. The placeholder is PRD §4.1:
```swift
static var callbacks: Callbacks<Post> {
  BeforeValidation { post, ctx in
    if post.slug.isEmpty, !post.title.isEmpty { post.slug = try await Post.uniqueSlug(from: post.title, on: ctx.db) }
  }
  BeforeSave { post, _ in post.readingTimeMinutes = max(Int((Double(post.bodyPlain.wordCount) / 238).rounded(.up)), 1) }
}
```

## Rails analogue / deliberate divergence
ActiveRecord callbacks. The expected divergences:
- callbacks are a static result-builder declaration;
- they are `async` and receive a context, so they can query (slug
  uniqueness);
- there is no `throw :abort`. A throwing callback aborts the save with
  its error.

## Acceptance Criteria
- [ ] Callbacks run in Rails' order: before-validation, validate,
      before-save, before-create, write, after-create. Pin this with a
      test that records the sequence on a single save.
- [ ] A callback's mutation is persisted. For example, the slug set in
      `BeforeValidation` is both validated and written.
- [ ] A throwing before-callback aborts the write: nothing is written,
      and the error propagates unchanged.
- [ ] An after-callback that throws after the write is handled the way
      ADR 01 says (propagate or log). The document stays written, and a
      test pins this.
- [ ] Update runs `BeforeSave` but not `BeforeCreate` or `AfterCreate`.
- [ ] Prose's slug rule works end to end:
  - blank slug plus a title gives the parameterized title;
  - a collision gives `-1`, then `-2`;
  - a user-supplied colliding slug is *not* changed and fails
    uniqueness instead;
  - an existing slug is not regenerated when the title changes.

## Tests
Mongo integration, covering callback order, abort, and the slug rule
against real collisions. Unit tests cover the pure parts.

## Out of scope
- `after_commit`: there are no transactions.
- Enqueueing jobs from callbacks (M3).
- Around callbacks.
- Skipping callbacks (`update_column`), unless ADR 01 includes it.
