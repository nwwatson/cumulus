---
title: "Port: comment replies, `notify_on_reply` and the reply mail, with a working, moderated unsubscribe"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track E. Moved here from M4 by the M4 ledger's decision 1
(`docs/issues/m4/README.md:48`). prose-swift's markers:
- `app/controllers/CommentsController.swift:22-24`: `parent_comment_id`
  and `notify_on_reply` are not read;
- `app/views/components/comment_form.html:29`: the "Notify me of
  replies" checkbox;
- `app/models/Comment.swift:17-19`: `notify_on_reply` and the reply mail;
- `app/models/Post+Destroy.swift:33-36`: the reply port must take
  `postID` from the parent.

Prose's behaviour:
- **Params** (`comments_controller.rb:66-68`): create permits `body`,
  `parent_comment_id` and `notify_on_reply`. The form shows the checkbox
  (`comments/_form.html.erb:32-35`) but has **no reply control**: no
  view or script sets `parent_comment_id`.
- **Rules** (`comment.rb:7-12,43-47`): a reply's parent must be top
  level. Nothing checks that the parent is on the same post.
- **Trigger** (`comment/notifiable.rb`): after create, if the parent has
  `notify_on_reply`, is not deleted, and is by another identity,
  `CommentReplyNotificationJob` runs, which also requires the parent's
  identity to have a **confirmed** subscriber
  (`comment_reply_notification_job.rb:4-13`).
- **Mail** (`comment_mailer.rb`, `comment_mailer/reply_notification.*`):
  to the parent's subscriber; subject "New reply to your comment on
  <site>"; the replier's handle or name, the post title, the reply's
  rendered body stripped of tags and cut to 300 characters, a "View
  reply" link to `#comment_<id>`, Prose's email branding, and an
  unsubscribe link with a 30-day `comment_notification` token.
- **Unsubscribe** (`comment_notifications_controller.rb`,
  `routes.rb:53`): `resource :comment_notification, only: [:destroy]`.
  The mail's link is a plain GET (`en.yml:970`), so **it 404s**. A valid
  token sets the parent's `notify_on_reply` to false.

**What the survey found: the mail never fires in Prose.** Fediverse
replies attach only to a parent with an `activitypub_uri`
(`inbox_processor.rb:104-113`), whose identity is a fediverse actor's
with no subscriber (`fediverse_actor.rb:54-62`), so the job returns at
the confirmed-subscriber check. A local reply needs a hand-crafted
`comment[parent_comment_id]`. The M4 ledger's "it only fires for
fediverse replies" is therefore wrong, and this draft does not depend on
ActivityPub (46). Owner decision 1 should say whether to port the
dormant feature as below, or drop it until a reply control exists. A
reply button would be new UI, not Prose's, and is not proposed here.

**Prose defects (owner decision 2, which now leans to fixing):**
- The trigger is `after_create_commit`, so a pending (unapproved) reply
  would be mailed before moderation. The port mails only an approved
  reply: at create when approved, else when the admin approves it.
- The broken GET link. The port follows prose-swift's unsubscribe
  pattern (`app/config/routes.swift:37-42`): GET shows a confirmation
  page, POST turns notifications off, so a mail scanner's prefetch
  changes nothing.
- A reply to a parent on another post. The port refuses it and takes
  `postID` from the parent (the `Post+Destroy` marker).

## App-developer API
App code:
```swift
struct CommentNotificationLink: SignedMessage {      // ADR 0041
    static let purpose = "comment_notification"
    static let lifetime: Duration = .seconds(30 * 24 * 60 * 60)
    let commentID: ObjectID
}
static let commentNotification = Resource("comment_notification",
    show: CommentNotificationsController.show, destroy: CommentNotificationsController.destroy)
```

## Rails analogue / deliberate divergence
`message_verifier("comment_notification")` becomes a `SignedMessage`;
the job and mailer port directly onto CumulusQueue and CumulusMail. The
divergences are the three fixes above.

## Acceptance Criteria
- [ ] `Comment` gains `notifyOnReply` (default false). The form's
      checkbox sets it. Test.
- [ ] Create accepts `parent_comment_id`: the parent must exist on the
      same post, be top level and not deleted, else 422 with the form
      error; the reply's `postID` is the parent's. Tests.
- [ ] A reply mails the parent's author once when the parent has
      `notifyOnReply`, is not deleted, is by another identity, and that
      identity has a confirmed, not unsubscribed subscriber. A test for
      each of the five refusals.
- [ ] An unapproved reply sends nothing; approving it in the admin sends
      the mail once; approving again does not. Tests (owner decision 2:
      fix).
- [ ] The mail has Prose's subject, body, the 300-character plain-text
      excerpt (Markdown rendered, tags stripped, escaped), a "View reply"
      URL with `#comment_<hex id>`, the branding of the other mails, and
      the unsubscribe URL. HTML and text parts. Test with the file
      delivery.
- [ ] `GET /comment_notification?token=` with a valid token shows a
      confirmation page and changes nothing; `POST` with the token sets
      the parent's `notifyOnReply` to false (the form sends `_method=delete` to `destroy`) and redirects to the post
      with Prose's notice. Tests (owner decision 2: fix).
- [ ] An expired (31-day), tampered or other-purpose token (an
      unsubscribe token included) redirects home with Prose's "Invalid or
      expired notification link." and changes nothing. Tests.
- [ ] The POST is protected by the form token from the confirmation
      page. Test.
- [ ] The `TODO(M5)` markers listed above are removed.

## Tests
prose-swift `AppTests` against a real Mongo, with the file mail delivery
and `performEnqueued`.

## Out of scope
- A reply button or form on the post page (Prose has none).
- `List-Unsubscribe` headers on this mail (Prose sends none).
- Fediverse replies (46); notifications for anything but replies.
