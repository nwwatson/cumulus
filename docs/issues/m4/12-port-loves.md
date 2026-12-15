---
title: "Port: loves — love and unlove a post over Turbo Streams, with an atomic counter"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [03-routes-nested-singular-and-member-under-nested, 04-odm-counter-increment, 06-core-turbo-stream-responses, 11-port-comments]
---
## Milestone & why now
M4: the "love flow works without full page loads" half of the acceptance
line. prose-swift renders the count read-only
(`app/views/components/love_count.html`, always the disabled span with
`id="love_button_{hex}"`).

Prose's behaviour (`love.rb`, `loves_controller.rb`, `loves/_button.html.erb`):
- **Love:** post and identity, unique per `(post, identity)`.
  `counter_cache` keeps `posts.loves_count`.
- **create:** `find_or_create_by(identity:)`. **destroy:**
  `find_by&.destroy`.
- **Who:** `require_identity` and `LivePostScoped`, as for comments.
- **Answers:**
  - Turbo Stream: replaces `love_button_<post id>` with the button
    partial;
  - HTML: redirects.
- **The button has three states:**
  - loved: a DELETE form;
  - not loved: a POST form;
  - signed out: a disabled span.
  - It queries `post.loves.exists?(identity:)` per render.

## App-developer API
App code:
```swift
static let love = NestedResource(LovesController.self, under: posts,
    create: LovesController.create, destroy: LovesController.destroy)   // draft 03

// create
if try await Love.insertIfAbsent(postID: post.id, identityID: identity.id, on: req.db) {
    try await Post.where(\.id == post.id).updateAll(.increment(\.lovesCount, by: 1), on: req.db) // draft 04
}
```

## Rails analogue / deliberate divergence
`counter_cache: true` becomes an explicit `.increment` after a confirmed
insert or delete. `lovesCount` is in `Post.readonlyFields` (ADR 0061), so
admin saves cannot undo it.

## Acceptance Criteria
- [ ] The `Love` model has a unique index on `(postID, identityID)`.
- [ ] Loving twice (including two concurrent requests) stores one love
      and increments the counter once. The duplicate-key error is
      treated as "already loved". Test.
- [ ] Unloving a post that was not loved changes nothing and does not
      decrement. Test.
- [ ] `lovesCount` is in `Post.readonlyFields`. An admin save of a post
      loaded before a love keeps the new count. Test (the end-to-end
      version of draft 04's test).
- [ ] The stream answer replaces `love_button_<id>` with the correct
      state and count. The HTML fallback redirects to the post. Tests.
- [ ] A signed-out visitor sees the disabled span. A signed-out POST
      redirects as Prose does. Test.
- [ ] The form-token check applies. Test.
- [ ] Manual check, recorded in the PR: love and unlove in a browser do
      not reload the page.

## Tests
prose-swift `AppTests` against a real Mongo.

## Out of scope
- Love notifications or analytics.
- Recounting drifted counters.
