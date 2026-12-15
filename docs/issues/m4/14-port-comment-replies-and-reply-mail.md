---
title: "Port: comment replies, the reply-notification mail, and its unsubscribe link"
labels: [complexity:high, area:port, kind:feature]
depends_on: [11-port-comments]
---
## Milestone & why now
M4. PRD §5 lists "comment-reply notification mail".

**Survey finding (owner's call):** Prose has no public way to reply.
`parent_comment_id` is permitted (`comments_controller.rb:67`), but no
view or JS ever sends it. The only source of replies is the ActivityPub
inbox (`inbox_processor.rb:77-83`), and ActivityPub is proposed for M5.
So in Prose today, the reply mail fires only for fediverse replies.

There are two honest options:
- **(a) Recommended. Add a "Reply" link** that opens the comment form
  with `parentCommentID` set (one level, as the model already enforces),
  and port the mail. This is a deliberate fix of a Prose gap, like M2's
  `publishedAt` fix (#218 decision 2). File it upstream in prose-rails as
  well. The acceptance line ("threaded … comment-reply mail") is then
  demonstrable.
- **(b) Move replies and the reply mail to M5** with ActivityPub, and
  render the existing one-level threading only. Delete this draft before
  filing, and `file` mode adds a line to epic #22.

**A second Prose defect to fix, not copy:** the mail's unsubscribe link
is a plain `<a href>` (`config/locales/en.yml:970`), so clicking it is a
GET. The only route is `DELETE /comment_notification`
(`routes.rb:53`), whose test uses `delete`. The link therefore cannot
work from a mail client. The port follows #308's pattern instead: a
GET shows a confirmation page with a form, and a POST does the change,
both carrying the signed token.

Prose's mail flow (`comment/notifiable.rb`,
`comment_reply_notification_job.rb`, `comment_mailer.rb`):
- **Triggered after a reply is created**, unless one of these holds:
  - the parent has `notify_on_reply` off;
  - the parent is deleted;
  - the replier is the parent's own author.
- **The job re-checks those guards** and also requires the parent
  author's subscriber to be confirmed.
- **The mailer** sends to that subscriber, with HTML and text parts.
- **The token** is
  `message_verifier("comment_notification").generate(comment.id, expires_in: 30.days)`.
  The `notify_on_reply` checkbox is on the comment form (`_form.html.erb:33`).

Everything the framework needs exists: mailers and `deliverLater`
(ADR 0042), and signed purpose-scoped expiring tokens (ADR 0041, #301).

## App-developer API
App code:
```swift
// CommentsController.create, after a reply is saved (ADR 0040 §8: the explicit call)
if reply.shouldNotifyParent(parent) {
    try await req.queue.enqueue(CommentReplyNotificationJob(commentID: reply.id))
}
// CommentMailer.replyNotification(comment:) -> Mail, with a signed unsubscribe URL
```

## Rails analogue / deliberate divergence
`after_create_commit` becomes an explicit enqueue. The divergences are
the GET-then-POST unsubscribe in place of a DELETE route nothing can
reach, and (if (a) is chosen) the public Reply link.

## Acceptance Criteria
- [ ] The owner's choice between (a) and (b) is recorded in the ledger
      before this issue is filed.
- [ ] (a) Each top-level comment has a Reply control. A reply posts with
      `parentCommentID` and renders under its parent through the stream
      answer. A reply to a reply is refused with the model's error.
      Tests.
- [ ] The comment form has `notifyOnReply` (on by default, as in
      Prose), stored on the comment.
- [ ] A reply enqueues `CommentReplyNotificationJob` only when every
      guard passes. Each guard has a test that nothing is enqueued.
- [ ] The job re-checks the guards and the confirmed subscriber, then
      delivers one mail with HTML and text parts. Test it with the
      recording delivery (ADR 0042, `app.cumulus.mail.recording()`) and `performEnqueued`.
- [ ] The mail's unsubscribe URL is absolute (`app.cumulus.baseURL`) and
      carries a token with purpose `comment_notification` and a 30-day
      expiry.
- [ ] A GET with a valid token shows a confirmation page, and a POST
      sets `notifyOnReply = false` on that comment. An expired,
      tampered or wrong-purpose token is refused with the failure page.
      Tests for each.
- [ ] The Prose `DELETE` defect is filed upstream in prose-rails and
      linked from the PR. If (a) is chosen, the missing Reply UI is
      filed there too.

## Tests
prose-swift `AppTests` against a real Mongo, with the recording mail
delivery and the queue test helpers.

## Out of scope
- Fediverse replies and moderation of them (M5).
- Notifying the post author of new top-level comments. Prose does not.
