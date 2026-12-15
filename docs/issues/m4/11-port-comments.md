---
title: "Port: comments — post, edit within 15 minutes, soft delete, Markdown, all over Turbo Streams"
labels: [complexity:high, area:port, kind:feature]
depends_on: [03-routes-nested-singular-and-member-under-nested, 05-view-comment-sanitizer-preset, 06-core-turbo-stream-responses]
---
## Milestone & why now
M4: the "comment flow works without full page loads" half of the
acceptance line. prose-swift's post page has an empty `#comments` div and
a `<!-- TODO(M4) -->` comment form (`app/views/posts/show.html:74-90`).

Prose's behaviour:
- **Model** (`app/models/comment.rb`, `comment/editable.rb`): post,
  identity, optional `parent_comment`, body (required, at most 5000
  characters), `approved` (default **true**; only fediverse replies
  start false), `edited_at`, `deleted_at`.
- **Edit and delete:**
  - the owner may edit within 15 minutes (`EDIT_WINDOW`);
  - the owner may delete; deleting is soft: `deleted_at` is set and the
    body becomes "[deleted]".
- **Who:** `require_identity`. `current_identity` is the admin's
  identity, or else the signed-in subscriber's
  (`identity_authentication.rb:10-12`). Anonymous visitors are
  redirected. The post must be live (`live_post_scoped.rb:11`).
  prose-swift fenced `Current.identity` to M4
  (`Current+Subscriber.swift:13`, ADR 0041); this issue adds it.
- **Streams:**
  - create appends `comment_N` to `comments`, or replaces `comment_form`
    with errors;
  - update replaces `comment_N`, or replaces `edit_comment_N` with
    errors;
  - destroy replaces `comment_N` with the deleted state;
  - each has an HTML fallback redirecting to `#comment_N`.
- **Rendering:**
  - the page shows `post.threaded_comments`: approved top-level comments,
    each followed by its approved replies (one level);
  - `_comment` shows the edited badge, a "via fediverse" badge and the
    deleted state;
  - the edit form is toggled by `comment_edit_controller.js`;
  - the body is written with `markdown_preview_controller.js`
    (Write/Preview tabs) and `autogrow`.
- **Markdown:** `MarkdownRenderer.to_html(body)` (commonmarker), then
  the comment sanitizer (draft 05). **Dependency choice for the port:**
  add `swiftlang/swift-markdown` to prose-swift's `Package.swift` (an
  app dependency; Cumulus's graph is unchanged). Record the choice in
  the port's PR. The preview tab is client-side only: no request is
  made (`markdown_preview_controller.js:18`). The controller ports
  verbatim.
- No rate limiting or spam checks exist in Prose. None are added.

## App-developer API
App code. The routes come from draft 03, and the outcomes from draft 06:
```swift
static let comments = NestedResources(CommentsController.self, under: posts, param: "id",
    create: CommentsController.create, update: CommentsController.update,
    destroy: CommentsController.destroy)
```

## Rails analogue / deliberate divergence
This is a straight port. The divergences are swift-markdown in place of
commonmarker, and `Current.identity` as a `RequestLocal` set by a filter.

## Acceptance Criteria
- [ ] `Comment` model with indexes for `(postID, approved, createdAt)`
      and `parentCommentID`. Validations: body is present and at most
      5000 characters; a reply's parent must be top level.
- [ ] `Current.identity` is set on every public request: the admin
      user's identity, else the confirmed subscriber's, else `nil`.
      Tests for each case.
- [ ] A signed-in subscriber posts a comment on a live post. The stream
      answer appends `comment_<id>`. The HTML fallback redirects to the
      anchor. Tests for both.
- [ ] A blank or 5001-character body answers 422 with the form and the
      error, as a stream and as HTML.
- [ ] An anonymous visitor, or a post that is not live, is refused (a
      redirect or a 404, as Prose does). Tests.
- [ ] The owner can edit within 15 minutes. After 15 minutes, or as
      another identity, the edit is refused. Tests with an injected clock.
- [ ] Delete is soft and owner-only. The row renders the deleted state.
      Test.
- [ ] Markdown renders through the comment preset. A `<script>` or a
      `javascript:` link in a comment body is not present in the page.
      Test.
- [ ] Every comment write checks the form token (ADR 0041). Test.
- [ ] The post page renders approved top-level comments oldest first,
      each with its approved replies. Unapproved comments do not render.
      Test.
- [ ] Seeds include comments, a reply, an edited comment and a deleted
      comment.
- [ ] Manual check, recorded in the PR: in a browser, posting, editing
      and deleting do not reload the page.

## Tests
prose-swift `AppTests` against a real Mongo through `TestBrowser`.

## Out of scope
- Replies from the public UI, the `notify_on_reply` checkbox and the
  reply-notification mail. These move to M5 with ActivityPub (the M4
  ledger, owner's decision 1). Existing one-level threading still
  renders.
- Moderation (draft 13).
- ActivityPub / fediverse replies (M5 proposal, M3 ledger).
- Importing Rails comments (M5 import).
- Comment webhooks (`comment.created`, M5 with outbound webhooks).
