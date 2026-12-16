# Issue #475: Port: comment replies, `notify_on_reply` and the reply mail, with a working, moderated unsubscribe

All Swift in this plan lands in **prose-swift**, not in Cumulus. Work in
the worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-475`
(branch `issue-475-comment-replies`, from `origin/master` `deb6eb8`). It
builds against the main cumulus checkout
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, `master` `e898a5e`),
which is read-only here. The Rails source is
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` at `c176ff7`. Paths
below are relative to the prose-swift worktree unless they start with
`cumulus:`.

Everything in this plan was read from the two repositories; nothing was
built or run while planning. Where a step depends on something compiling
that no existing file already does, it says so.

## Understanding

Port Prose's dormant reply feature onto the M4 comments code, with three
defects fixed by owner decision 2 (2026-12-15):

1. `Comment` gains `notifyOnReply`; the comment form gets Prose's "Notify
   me of replies" checkbox.
2. `CommentsController.create` reads `parent_comment_id`. No view sets it
   (Prose has no reply control and none is added), so only a hand-made
   request sends one.
3. When an **approved** reply exists, the parent's author is mailed once:
   at create if the reply is approved (every reply written on the site is),
   otherwise when the admin approves it.
4. The mail's unsubscribe link opens a confirmation page (GET, changes
   nothing); the page's form POSTs with `_method=delete` and turns
   `notifyOnReply` off on the parent.

What Prose actually does, read from the source:

- `comments_controller.rb:66-68` permits `body`, `parent_comment_id`,
  `notify_on_reply` under `comment[...]`. prose-swift's form is flat
  (`name="body"`, `req.form` refuses nested keys), so the fields are
  `parent_comment_id` and `notify_on_reply`.
- `comment.rb:43-47`: the only rule is that the parent is top level, error
  on `parent_comment`, "can only reply to top-level comments". Already
  ported (`app/models/Comment.swift` `validations`).
- `comment/notifiable.rb` and `comment_reply_notification_job.rb`: the
  callback and the job both check `parent.notify_on_reply?`,
  `!parent.deleted?`, `parent.identity_id != identity_id`; the job also
  needs `parent.identity.subscriber&.confirmed_at?`, then
  `CommentMailer.reply_notification(comment).deliver_later`.
- `comment_mailer.rb` and its two views: to the subscriber's email;
  subject `New reply to your comment on <site name>`; heading `New reply on
  <site name>`; body `<name> replied to your comment on "<post title>":`
  where name is `identity.handle || identity.name`; the excerpt
  `truncate(strip_tags(rendered_body), length: 300)`; a CTA `View reply` to
  `post_url(slug, anchor: "comment_<id>")`; then `Don't want reply
  notifications? <a href=URL style="color: #71717a;">Unsubscribe</a>`. Text
  part: the same lines, the excerpt in double quotes, `View reply: <url>`,
  `Don't want reply notifications? Unsubscribe here: <url>`.
- `mailer/_footer.html.erb`: the footer shows an `Unsubscribe` link
  whenever `@unsubscribe_url` is set and `Email preferences` only when
  `@email_preferences_url` is. The reply mailer sets the first only, so
  **the reply mail's footer carries a second Unsubscribe link, to the
  comment-notification URL, and no preferences link**.
- `comment_notifications_controller.rb`: verify, `update!(notify_on_reply:
  false)`, redirect to the post with `You will no longer receive reply
  notifications for this comment.`; an invalid signature redirects home
  with `Invalid or expired notification link.`

Interpretations this plan is written against. Each is flagged for the
reviewer:

- **"else 422 with the form error" is read as "the same answer an invalid
  body gets today".** That is `.stream(.replace("comment_form", …),
  orRedirect:, alert:)`: a 200 Turbo Stream replacing the form with the
  error, or a 303 with `Comment could not be saved.` for a non-stream
  request. A literal 422 contradicts cumulus ADR 0063 decision 2 ("It
  answers 200 … success or failure … 422 would buy nothing, and Prose
  answers 200") and decision 3 (`.invalid(stream:html:)` rejected), and
  `CommentsTests.createInvalid` pins 200 for the existing failure. A 422
  would need `.invalid(render(<whole post page>))`, which is neither
  Prose's answer nor the existing pattern. If the owner wants a literal
  422, that is a change to the issue, not to this plan's code shape.
- **"a confirmed, not unsubscribed subscriber"** is `Subscriber.confirmed`
  (`confirmedAt != nil`, `unsubscribedAt == nil`). Prose checks
  `confirmed_at?` only; the issue adds "not unsubscribed" and the port
  follows the issue.
- **The five refusals** are: parent without `notifyOnReply`; parent
  deleted; reply by the parent's own identity; the parent's identity has
  no confirmed subscriber (unconfirmed, or none at all, as for an admin's
  identity); that subscriber has unsubscribed.
- **The excerpt** follows `Identity.bioExcerpt`'s recorded divergence
  (`app/models/Identity+Profile.swift`): tags stripped, the five entities
  decoded, then `truncated(to: 300)` (297 characters plus `...`, as
  ActiveSupport's `truncate`), and the HTML template escapes it on output.
  Prose truncates the entity-encoded text and, when it truncates, escapes a
  second time; that wart is not ported. The text part prints the decoded
  excerpt as is (a `TextTemplate` does not escape).
- **The token on a comment that no longer exists** gets the same redirect
  home with the alert, as `UnsubscribesController` does for a deleted
  subscriber (cumulus#308 decision 1). Prose would 404.
- **Two guards beyond the issue's list**, both in the job: the reply must
  still be approved and not deleted when the job runs (an admin's reject or
  an owner's delete between enqueue and run). They cost one line each and
  stop a mail quoting `[deleted]`. Listed under Test Strategy; drop them if
  the reviewer calls them scope.

No framework gap was found. `Resource` with `show:` and `destroy:` serves
`GET`, `DELETE` and the `_method` POST (`cumulus:Sources/CumulusCore/Routing/Resource.swift`
`collect`: `if create == nil { add(.POST, [], nil, post) }`);
`SignedMessage`, `readonlyFields`, `updateAll`, `deliverLater`,
`performEnqueued`, `recording()` and `FileDelivery` all exist and are used
by prose-swift already.

## Milestone

M5, track E (cumulus `docs/issues/m5/README.md`, row `#475 (48)`, no
dependencies). The Prose need: M5's acceptance line is "Rails Prose can be
turned off", and owner decision 1 (2026-12-15) keeps every Prose feature,
this dormant one included. The four `TODO(M5)` markers in prose-swift name
it.

## ADR Coverage

No new framework API. The app-side code uses accepted ADRs only:

- ADR 0041 decision 1 (`SignedMessage`) for `CommentNotificationLink`, and
  decision 5 (a GET from a mail link starts the form token) for the
  confirmation page.
- ADR 0027 (`Resource`, `_method`, `FormOutcome`), ADR 0029 decision 7
  (the token is checked before `_method` is read).
- ADR 0040 (jobs, `queue.jobs` registration, no after-write hooks, so each
  writer calls the trigger), ADR 0042 (mail, `deliverLater`, file
  delivery).
- ADR 0061/0062 (`readonlyFields`) and ADR 0046 (`updateAll`) for the
  once-only claim.
- ADR 0063 for the stream answers.

## Files to Touch

New files (no other session owns them):

- `app/models/CommentNotificationLink.swift` — the `SignedMessage`
  (`purpose = "comment_notification"`, 30 days, `commentID`), plus
  `static func url(for:baseURL:secrets:now:)` and `path(for:secrets:now:)`,
  shaped like `UnsubscribeLink.url`.
- `app/models/Comment+Notifiable.swift` — the trigger
  `notifyParentAuthorIfApproved(now:on:queue:)`, the claim, the excerpt
  (`replyExcerpt`), and `Comment.stopReplyNotifications(_:now:on:)`.
- `app/jobs/CommentReplyNotificationJob.swift` — `struct
  CommentReplyNotificationJob: Job { var commentID: ObjectID }`.
- `app/mailers/CommentMailer.swift` — `replyNotification(...) throws ->
  Mail`.
- `app/views/comment_mailer/reply_notification.html` and
  `app/views/comment_mailer/reply_notification.text.txt` — the two parts
  (types `CommentMailerReplyNotification`, `CommentMailerReplyNotificationText`).
- `app/controllers/CommentNotificationsController.swift` — `show` and
  `destroy`.
- `app/views/comment_notifications/show.html` — the confirmation page
  (type `CommentNotificationsShow`).
- `Tests/AppTests/CommentRepliesTests.swift` — the create-with-parent,
  checkbox, trigger, job and mail tests.
- `Tests/AppTests/CommentNotificationsTests.swift` — the link, the page,
  the POST, the refusals, the form token.

Existing files in this issue's own area:

- `app/models/Comment.swift` — add `notifyOnReply: Bool = false` and
  `replyNotifiedAt: Date?`; declare `readonlyFields`; extend the custom
  validation (create only); pass `notifyOnReply` through the convenience
  `init`; rewrite the "Not ported yet" doc paragraph.
- `app/controllers/CommentsController.swift` — `Draft` gains the two
  fields; `create` resolves the parent, sets `notifyOnReply`, calls the
  trigger; the doc comment's reply paragraph (lines 22-24) is rewritten.
  The `TODO(M5)` on line 20 (gating on memberships) is another issue's and
  stays.
- `app/views/components/comment_form.html` — the checkbox replaces the
  marker on line 29; new prop `notifyOnReply: Bool`.
- `app/views/posts/show.html` — line 92 only: `<CommentForm … notifyOnReply={ false } />`.
  **Shared file** (#454 page views may edit the post page or its
  controller); the edit is one attribute on one line.
- `app/controllers/admin/AdminCommentsController.swift` — `update` calls
  the trigger after `moderate`. The `TODO(M5)` on line 12 (ActivityPub)
  stays.
- `app/models/Post+Destroy.swift` — the comment at lines 33-36 loses its
  `TODO(M5)` and says the validation now guarantees a reply's `postID`.
- `app/views/components/mailer/footer.html` and
  `app/mailers/PostNotificationMailer.swift` (`MailerLinks`) — the footer
  shows `Unsubscribe` alone when there is no preferences link. See step 6
  for the exact shape; it changes one stored property to optional and the
  three text templates that print it.
- `app/views/post_notification_mailer/new_post.text.txt`,
  `app/views/digest_mailer/digest.text.txt`,
  `app/views/newsletter_mailer/campaign.text.txt` — only if step 6's first
  option is taken (each prints `links.emailPreferences`).
- `Tests/AppTests/Support/CommentsTestDatabase.swift` — `comment(...)`
  gains `notifyOnReply: Bool = false`.
- `Tests/AppTests/CommentModelTests.swift` — the validation test grows the
  new rules.
- `Tests/AppTests/AdminCommentsTests.swift` — the approve-mails-once
  tests.

Shared files where a merge conflict is likely (keep each edit to the lines
named):

- `app/config/routes.swift` — one `static let commentNotification` after
  `emailPreferences` (line ~49) and one line `commentNotification` after
  `emailPreferences` in `body` (line ~76). #445, #462, #454 and #483 may
  add routes to the same file; add nothing else and reflow nothing.
- `app/config/configure.swift` — line 42 only: append
  `CommentReplyNotificationJob.self` to `app.cumulus.queue.jobs`. #454 and
  #462 may append to the same array literal.
- `Tests/AppTests/PublishScheduledPostsJobTests.swift` — line ~68 pins
  `app.cumulus.queue.jobs.map { $0.name }` as an exact list; append the new
  job's name. Same conflict as the line above.

Not touched: `app/models/Subscriber.swift` (see Risks on the missing
`identityID` index), `app/seeds/DevComments.swift` (the new fields have
defaults; its `Comment(` call compiles unchanged), `Package.swift`,
anything under `app/importer` (#476 is retiring it).

Cumulus, done separately at delivery and not by the prose-swift PR:

- `cumulus:docs/issues/m5/README.md` — tick `- [ ] #475
  (48-port-comment-replies-and-reply-mail)` (line 444) in the cumulus PR
  that closes the issue.

## Order of Operations

0. In the prose-swift worktree: `git fetch && git rebase origin/master`
   (five other sessions are merging). Confirm
   `/Users/nwwatson/Projects/full-stack-vapor/cumulus` is on `master`.
   `bin/check` needs `app/assets/builds/tailwind.css`, which is
   git-ignored; a fresh worktree lacks it and `PagesControllerTests` fails
   for that reason alone. Copy it from the main prose-swift checkout or
   note the unrelated failure.

1. **Model fields** (`app/models/Comment.swift`).
   - After `approved`: `var notifyOnReply: Bool = false` ("Whether the
     author is mailed when someone replies. Rails: `notify_on_reply`,
     default false.") and, after `deletedAt`,
     `var replyNotifiedAt: Date?` ("When this reply's notification was
     decided; claimed once by `notifyParentAuthorIfApproved`. Not in
     Prose.").
   - `static var readonlyFields: [PartialKeyPath<Comment>] {
     [\.notifyOnReply, \.replyNotifiedAt] }`. Spell the type exactly so
     (ADR 0062 decision 2). `create` writes both; `save` never does. Why
     both: `softDelete` and the owner's edit are full-document `save`s of a
     copy read earlier, and would otherwise put back a claim, or turn
     notifications back on after an unsubscribe.
   - The convenience `init` gains `notifyOnReply: Bool = false` and passes
     it and `replyNotifiedAt: nil` to the memberwise init. Existing
     memberwise callers (`CommentsTestDatabase.comment`, `DevComments`)
     omit the new fields and should compile through their defaults;
     confirm with the first build.
   - Verify: `swift build --build-tests`; `ModelDeclarationTests`,
     `SchemaTests`, `SeedsTests` still pass (none pins Comment's field
     list; checked by grep).

2. **Parent rules** (the `.custom` rule in `Comment.validations`). Keep the
   existing top-level check on every write. Add, **only when
   `write.operation == .create`** (a `save` is the owner's edit or soft
   delete of an existing reply, which must still work after its parent is
   deleted):
   - parent not found: `errors.add(\.parentCommentID, "must exist")`
     (Rails' `belongs_to` wording; full message `Parent comment must
     exist`);
   - `parent.postID != comment.postID`: `"must be on the same post"`;
   - `parent.isDeleted`: `"has been deleted"`.
   These three strings are the port's (Prose has no such rule). Read the
   full-message prefix from the existing test for the top-level rule
   rather than assuming it. Check the top-level rule first and return
   after the first error so one fault gives one message.
   - Verify: the `CommentModelTests.validations` cases in Test Strategy.

3. **Create reads the fields** (`app/controllers/CommentsController.swift`).
   - `Draft`: `var body: String?`, `var parentCommentID: String?`
     (`CodingKeys` `parent_comment_id`), `var notifyOnReply: Bool`
     (`notify_on_reply`). The parent id is a `String?`, not `ObjectID?`: a
     malformed id must give the form error, and an `ObjectID` field that
     does not parse is a 400 thrown before the Draft exists. An absent
     `Bool` decodes false and `update` ignores both new fields.
   - In `create`: blank or absent parent id → no parent. Otherwise
     `ObjectID(parentCommentID)` (use whichever failable hex initializer
     the app already uses; grep `ObjectID(` in `app/`); unparseable →
     use a fresh `ObjectID()` so the model's "must exist" rule answers.
     Then `Comment(postID: post.id, identityID:, body:, parentCommentID:,
     notifyOnReply:)`. The route's post stays the `postID`; the validation
     makes it equal the parent's, which is the `Post+Destroy` invariant.
   - On `ValidationFailed`, re-render `CommentForm(post:, body:, errors:,
     notifyOnReply: draft.notifyOnReply)` so the box keeps its state, as
     Prose's re-render does.
   - After a successful `create`: `try await
     comment.notifyParentAuthorIfApproved(on: req.db, queue: req.queue)`.
     The answer is unchanged: `.append("comments", CommentRow(...))`, as
     Prose appends a reply to the list's end.
   - Replace the doc paragraph at lines 22-24 with what the action now
     does (no reply control on the page; a reply needs a hand-made
     request).

4. **The checkbox** (`app/views/components/comment_form.html`). Template
   header becomes `@template(post: Post, body: String, errors: [String],
   notifyOnReply: Bool)`. Line 29 becomes, before the submit, Prose's
   markup:
   ```html
   <label class="comment-form__notify-label">
     <input type="checkbox" name="notify_on_reply" value="1" @if notifyOnReply {checked }class="form-checkbox">
     <span>Notify me of replies</span>
   </label>
   ```
   The `@if … {checked }class=` spelling is the one
   `components/admin/mailing_list_fields.html:30` uses. No hidden `0`
   field: `req.form` reads an absent `Bool` as false. Both CSS classes
   exist (`_comment-form.css`, `_form-input.css`). Update
   `posts/show.html:92`.

5. **The link** (`app/models/CommentNotificationLink.swift`), exactly the
   issue's type, with `url(for comment:baseURL:secrets:now:)` returning
   `baseURL.absolute(Routes.commentNotification.path().query(["token":
   token]))`. Doc comment: the purpose is Prose's, never rename it; signed,
   not encrypted (the payload is a comment id, not a secret).

6. **The footer.** Prose's footer shows `Unsubscribe` alone for this mail.
   `MailerLinks.emailPreferences` is a non-optional `String` today. Pick
   one, preferring the first:
   - make it `String?`; add `init(unsubscribe: String)` leaving it nil;
     `components/mailer/footer.html` wraps the preferences anchor and its
     `&middot;` in `@if let preferences = links.emailPreferences { … }`;
     the three text templates print the `Email preferences:` line under the
     same `@if let`; `MailerLinks.placeholder` and the
     subscriber-based `init` are unchanged in effect. Existing mail tests
     (`PostNotificationsTests`, `DigestsTests`, `NewslettersTests`) must
     pass unchanged: that is the proof the list mails did not move.
   - or, if that touches more than the files listed, give the reply mail
     `links: nil` and no footer link. That drops Prose's second
     Unsubscribe link; say so in the PR body.
   Mind whitespace in the text templates: an `@if let` on its own line
   leaves the line structure the existing goldens/tests pin; compare the
   rendered text before and after.

7. **The mailer and its views.**
   - `CommentMailer` (`Sendable` struct with `branding`, `baseURL`,
     `secrets`, like `PostNotificationMailer`):
     `func replyNotification(_ reply: Comment, parent: Comment, post: Post,
     replierName: String, to subscriber: Subscriber, now: Date = .now)
     throws -> Mail`. Subject `"New reply to your comment on
     \(branding.siteName)"`. `replyURL =
     baseURL.absolute(Routes.posts.path(post.slug).anchor("comment_\(reply.id.hexString)"))`.
     `unsubscribeURL = CommentNotificationLink.url(for: parent, …)`.
     **Do not set `mail.listUnsubscribe`** (out of scope; Prose sends no
     such header on this mail).
   - `reply_notification.html`: `@layout(Layouts.Mailer(branding:
     branding, links: links))` with the unsubscribe-only links; the `h1`,
     the body paragraph, the excerpt box (`background-color: #f4f4f5;
     border-left: 3px solid <accent>`), `<MailerCtaButton url={ replyURL }
     label="View reply" color={ branding.accentColor } />`, and the last
     paragraph with the grey `Unsubscribe` anchor. Copy the inline styles
     from `prose-rails/app/views/comment_mailer/reply_notification.html.erb`
     using the `style={ "…\(branding.x)…" }` spelling of
     `post_notification_mailer/new_post.html`. A mail view must not read
     `Current.site` (it traps outside a request); everything comes from
     props.
   - `reply_notification.text.txt`: the five lines of the `.text.erb`,
     the excerpt between `"` characters.
   - `replierName` is `Identity.displayHandle` (already "handle, else
     name"); a missing identity gives `""`.
   - `Comment.replyExcerpt` (in `Comment+Notifiable.swift`): strip tags
     from `bodyHTML.value`, decode the five entities, `.truncated(to:
     300)`. The tag scanner and entity list are inside
     `Identity.bioExcerpt` today. Move that loop into one small shared
     function (for example `PlainText`-adjacent `enum StripTags { static
     func text(_ html: String) -> String }` in a new
     `app/helpers/StripTags.swift`) and have `bioExcerpt` call it, rather
     than copying fifteen lines; the author-page tests pin `bioExcerpt`'s
     behaviour. If another session has `Identity+Profile.swift` open
     (#483 might), copy instead and file the tidy-up.

8. **The trigger and the job.**
   - `Comment.notifyParentAuthorIfApproved(now: Date = Date(), on db:,
     queue: JobQueue) async throws -> Bool` (`@discardableResult`),
     modelled on `Post.notifySubscribersIfNewlyPublished`:
     1. `guard approved, let parentID = parentCommentID`;
     2. load the parent; `guard parent.notifyOnReply, !parent.isDeleted,
        parent.identityID != identityID` (Prose's callback checks);
     3. claim: `Comment.where(\.id == id, \.approved == true,
        \.replyNotifiedAt == nil).updateAll(.set(\.replyNotifiedAt, to:
        now), on: db)`; `guard claimed == 1`;
     4. `try await queue.enqueue(CommentReplyNotificationJob(commentID:
        id))`.
     **How "once" is guaranteed, and why this way.** `moderate` already
     returns early when `approved` is unchanged, which covers "approve
     twice" only for one request after another. It does not cover reject
     then approve again, or two admins approving at once. The conditional
     `updateAll` is one atomic server write, so exactly one caller sees
     `1`, and `readonlyFields` keeps an
     owner's `save` from clearing it. This is the pattern
     `subscribersNotifiedAt` established (ADR 0061), so there is nothing
     new to review. The marker lives on the reply, not the parent, because
     a parent is mailed once per reply. As with the post mail: if the
     enqueue throws after the claim, no mail goes out and none will; if a
     pre-check in (2) fails, nothing is claimed.
   - `CommentReplyNotificationJob.perform`: load the reply (guard it still
     exists, `approved`, `!isDeleted`), its parent; repeat check (2), as
     Prose's job does (the parent may have unsubscribed since); `guard let
     subscriber = try await Subscriber.confirmed.where(\.identityID ==
     parent.identityID).first(on: job.db)`; load the post (return if
     gone), the replier's `Identity`, `SiteSetting.single`; build the mail
     with `job.now`, `job.application.cumulus.baseURL` and `.secrets`;
     `deliverLater(on: job.queue)` (Prose's `deliver_later`). Every guard
     returns without throwing, so a refusal is not retried.
   - Register the job in `configure.swift` line 42 and update the pin in
     `PublishScheduledPostsJobTests.swift`.
   - Call sites: `CommentsController.create` (step 3) and
     `Admin.CommentsController.update`, after `moderate`:
     `if comment.approved { try await
     comment.notifyParentAuthorIfApproved(on: req.db, queue: req.queue) }`.
     ADR 0040 decision 8: there are no after-write hooks, so each writer
     calls it. Say in the trigger's doc comment that the ActivityPub inbox
     (cumulus #46's port) must call it too when it stores an approved
     reply.

9. **The unsubscribe.**
   - `Comment.stopReplyNotifications(_ id:, now:, on:)`:
     `Comment.where(\.id == id).updateAll(.set(\.notifyOnReply, to:
     false), .set(\.updatedAt, to: now), on: db)`. An `updateAll`, because
     the field is readonly to `save`.
   - `CommentNotificationsController` (doc: Rails analogue
     `CommentNotificationsController`, with `show` added because the mailed
     link is a GET, cumulus ADR 0041):
     - `static let invalidLink = "Invalid or expired notification link."`,
       `static let unsubscribed = "You will no longer receive reply
       notifications for this comment."`
     - `show(_ req:) async throws -> any AsyncResponseEncodable`: token
       from `req.query["token"]`; verify as `CommentNotificationLink`;
       find the comment; either failing → `.redirect(to:
       Routes.root.path(), alert: invalidLink)`; else
       `render(CommentNotificationsShow(token:, postTitle:))`. Writes
       nothing.
     - `destroy(_ req:) async throws -> FormOutcome`: token from
       `req.form(Form.self).token`; same verification and refusal;
       `stopReplyNotifications`; redirect to
       `Routes.posts.path(post.slug)` with the notice, or to root with the
       notice if the post is gone.
   - `comment_notifications/show.html`: `@layout(Layouts.Public(title:
     "Reply notifications"))`, the `.unsubscribe-page` classes of
     `unsubscribes/show.html`, a sentence naming the post, and
     ```html
     <form id="comment_notification_form" action={ Routes.commentNotification.path() } method="post" class="unsubscribe-page__action">
       { context.csrfTokenField }
       <input type="hidden" name="_method" value="delete">
       <input type="hidden" name="token" value={ token }>
       <button type="submit" class="btn btn--danger">Yes, stop notifying me</button>
     </form>
     ```
     plus a Cancel link home. The page is new UI (Prose has none); its
     wording is the port's.
   - `routes.swift`: `static let commentNotification =
     Resource("comment_notification", show:
     CommentNotificationsController.show, destroy:
     CommentNotificationsController.destroy)` with a doc comment (Rails
     `resource :comment_notification, only: [:destroy]`, `show` added), and
     `commentNotification` listed after `emailPreferences` in the main
     group. **Not** inside `Group(formToken: .skip)`: the criterion wants
     the POST protected, and `StartFormToken` on the GET gives a
     cookie-less mail-client visitor the token, as it does for
     `emailPreferences`.

10. **Markers and docs.** Remove the four markers the issue lists
    (`CommentsController.swift:22-24`, `comment_form.html:29`,
    `Comment.swift:17-19` — keep the sentence about `activitypub_uri` and
    the webhooks, which are still `TODO(M5)` —, `Post+Destroy.swift:33-36`).
    `grep -rn "notify_on_reply\|reply mail\|reply port" app` must show no
    `TODO`.

11. `bin/check` with MongoDB up. PR in prose-swift stating the result,
    the 422 interpretation, the excerpt divergence, the footer choice and
    the two extra job guards. The cumulus ledger tick follows in cumulus.

## Test Strategy

Swift Testing, real MongoDB, each suite
`.serialized` and `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)")
{ await TestDatabase.isReachable() }`, through
`CommentsTestDatabase.withApp(database:)` with **a database name of its
own per suite** (`prose_swift_comment_replies_test`,
`prose_swift_comment_notifications_test`), which already gives the
prepared indexes, a reset queue and a recording `Outbox`. Subscribers sign
in with `SubscriberBrowser.signIn`; requests go through
`AdminBrowser.get/post` with `TestBrowser` (which carries the form token);
jobs run with `app.cumulus.queue.performEnqueued()`. No driver is mocked.

`CommentRepliesTests` ("Comment replies"):

- the form renders the unchecked box; posting `notify_on_reply=1` stores
  `notifyOnReply == true`, omitting it stores false; an invalid body with
  the box ticked re-renders it `checked` (stream answer).
- a reply with a valid `parent_comment_id` is stored with the parent's id
  and the parent's `postID`, and the post page lists it under its parent.
- refusals, each as a stream (200, `replace` of `comment_form` carrying
  the message) and as a redirect (303, alert `Comment could not be
  saved.`), with no comment stored: unknown id; malformed id; a parent on
  another live post; a parent that is itself a reply; a deleted parent. A
  blank `parent_comment_id` makes a top-level comment.
- the trigger: a reply by B to A's notifying comment enqueues exactly one
  `CommentReplyNotificationJob` (`queue.enqueued(…)`) and, after
  `performEnqueued`, the outbox holds one mail to A's address; calling
  `notifyParentAuthorIfApproved` again enqueues nothing and
  `replyNotifiedAt` is unchanged.
- the five refusals, one test each, asserting an empty outbox after
  `performEnqueued`: parent without `notifyOnReply`; parent soft-deleted
  (store the reply with `CommentsTestDatabase.comment`, since create now
  refuses a deleted parent, and call the trigger directly); A replying to
  A; A's subscriber unconfirmed, and separately an admin's identity with no
  subscriber; A's subscriber unsubscribed (`Subscriber.unsubscribe`).
- the job's later checks: parent unsubscribes from notifications between
  enqueue and `performEnqueued` → no mail; reply rejected or soft-deleted
  in between → no mail.
- the owner's `softDelete` and edit of a copy loaded before the claim
  leave `replyNotifiedAt` set, and a `save` of a stale parent copy does not
  turn `notifyOnReply` back on (the `readonlyFields` proof).
- the mail: subject; recipient; HTML contains the heading, `<handle>
  replied to your comment on &quot;<title>&quot;:` (or the escaping the
  compiler actually writes — read it from the first run, then pin it),
  the excerpt, `View reply`, `…/posts/<slug>#comment_<hex>`, the branding
  colours and site name of the layout, and the unsubscribe URL twice (body
  and footer) with no `Email preferences` link; the text part has the five
  lines. Excerpt cases: Markdown `**bold** <b>x</b> & "q"` renders with no
  tags and one level of escaping; a 400-character body gives exactly 300
  characters ending `...`. `mail.listUnsubscribe == nil`.
- **the file delivery**, as `UnsubscribesTests.listUnsubscribeHeaderVerifies`
  does it: `FileDelivery.file(directory:)` into a temp directory, read the
  one `.eml`, expect the subject, both parts and the unsubscribe URL
  verbatim (`?token=` not rewritten), and no `List-Unsubscribe` header.
- the unsubscribe URL's token verifies as `CommentNotificationLink` for
  the parent's id.

`AdminCommentsTests` (existing suite, existing `withSignedIn`/`submit`
helpers):

- a pending reply to a notifying parent: storing it sends nothing even
  after `performEnqueued`; Approve from the list sends one mail;
  Reject then Approve again sends no second mail; a second Approve POST
  sends none.
- approving a pending top-level comment enqueues nothing.

`CommentNotificationsTests` ("Comment notifications"):

- GET with a valid token: 200, the form with `_method=delete`, the hidden
  token and `authenticity_token`; `notifyOnReply` still true.
- GET the page, then POST its form (token, `_method=delete`, form token):
  303 to `/posts/<slug>`, the next page shows Prose's notice,
  `notifyOnReply` is false; a second POST is harmless. Start this browser
  with no cookies, as a mail client would.
- refusals, for GET and POST alike, each 303 to `/` with `Invalid or
  expired notification link.` and the field unchanged: signed 31 days ago
  (`now:` on `sign`); signed exactly 30 days ago (refused) and one second
  later (accepted), as `UnsubscribesTests` does; one character altered;
  empty or missing; an `UnsubscribeLink` token; an `EmailPreferencesLink`
  token; a valid token for a deleted comment.
- the POST without the form token is a 422 and changes nothing; the route
  table shows `/comment_notification` with `GET` and a POST whose
  `checksFormToken` is true (`app.cumulus.routeTable`, as
  `routesShowTheOptOut` does).

`CommentModelTests.validations` grows the three create-only rules with
their messages and one case proving a `save` of an existing reply whose
parent was deleted still succeeds.

Existing tests that change, and why it is not a regression:
`PublishScheduledPostsJobTests` pins the registered job names exactly and
gains one name. Nothing else should change; in particular every existing
mail test must pass untouched after step 6.

## Non-Goals

- No reply button, reply form, or hidden `parent_comment_id` on the post
  page. Prose has none.
- No `List-Unsubscribe` / `List-Unsubscribe-Post` on the reply mail, and
  therefore no one-click POST route and no `formToken: .skip`.
- No fediverse replies, `activitypub_uri`, "via the fediverse" badge, or
  `comment.created` / `comment.approved` webhooks; their `TODO(M5)`
  markers stay.
- No notification for anything but an approved reply, and none to admins
  (an identity with only a `User` has no subscriber, as in Prose).
- No way to turn `notifyOnReply` back on, and no edit of it from the edit
  form (Prose's `update` permits `body` only).
- No `Referrer-Policy` / `no-store` headers on the confirmation page; it
  follows `UnsubscribesController.show`, not the magic-link page.
- No index on `Subscriber.identityID` and no other change to
  `Subscriber.swift` in this PR (see Risks).
- No literal 422 for a refused reply (see Understanding).
- No change to `Post.destroy`'s sweep beyond its comment, and no backfill:
  there is no production data (M5 ledger, settled 2026-12-15); documents
  without the new fields read as `false` / `nil`.
- No framework change. If a step turns out to need one, stop and file it
  in `nwwatson/cumulus`; do not work around it in the app.
- No gating of comments on post access (`CommentsController.swift:20`,
  memberships).

## Risks

- **Merge conflicts** in `routes.swift`, `configure.swift` line 42 and the
  job-name pin, from the five parallel sessions. Rebase just before the PR
  and again before merge; each edit is one or two lines.
- **`MailerLinks.emailPreferences` becoming optional** reaches three other
  mails' text templates. If the rendered text of any existing mail changes
  by even a blank line, existing tests will say so; take step 6's fallback
  rather than editing their expectations.
- **Unprobed compile points:** the memberwise init accepting calls that
  omit the two defaulted fields under `@Model`; `readonlyFields` on a
  `Bool` with a default; `Resource` with only `show` and `destroy` (read
  from the source, not yet used that way in prose-swift);
  `RoutePath.query` then nothing after it for the link (used by
  `UnsubscribeLink`). Build after steps 1, 5 and 9 before writing further.
- **`Subscriber.confirmed.where(\.identityID == …)` has no index** (Rails
  has one on `subscribers.identity_id`). It runs once per notifying reply
  inside a job, over a small collection, so a scan is acceptable now. If
  the reviewer wants the index, it is one line in `Subscriber.indexes`
  plus any schema pin; keep it a separate commit because other sessions
  may touch `Subscriber.swift`.
- **Swift 6.2 on Linux:** the new controller's actions are passed to
  `Resource` exactly as `SubscriberSessionsController`'s are, so the known
  existential-compile hang should not apply, but nothing here was built in
  a `swift:6.2-noble` container. Give `destroy` and `show` the same
  concrete return types the existing controllers use.
- **Escaping in pinned strings:** the compiler writes `"` in text as
  `&quot;` in some positions. Read the rendered mail once before pinning
  the `replied to your comment on "…"` line.
- **Claim before the subscriber check:** a reply to a parent whose author
  confirms their subscription later is never mailed. That is Prose's
  behaviour (the job runs once) and is intended.

## Complexity Assessment

medium — about ten new files and a dozen small edits, all on patterns
prose-swift already has (signed link with GET page and POST, claimed
once-only notification, mailer with two parts, job); no framework work,
with the footer change and the shared-file conflicts as the only places it
can spread.

## Amendment 1 — review fixes (prose-swift#40 review, approved by the owner 2026-12-16)

The review found nothing blocking; these three should-fix items are in scope. Nits stay out.

1. **Release the claim when the job drops a no-longer-approved reply.** Today approve → reject (before the job runs) → approve sends no mail ever: the first approve claims `replyNotifiedAt`, the job drops the mail because the reply is rejected, and the second approve finds the claim taken. Fix: when `CommentReplyNotificationJob` drops the mail *because the reply is not approved or is deleted*, it releases the claim with a conditional `updateAll` (`id == reply`, `approved == false`, set `replyNotifiedAt = nil`), so a later approve claims again and mails once. Only that drop reason releases; the parent-side refusals (notify off, parent deleted, own reply, no confirmed subscriber) keep the claim, since a re-approve would be refused the same way. Update the doc comments in `Comment+Notifiable.swift` (claim lifecycle) and the job. Document the residual race (a re-approve landing between the job's read and the release) in the doc comment rather than closing it. Test in `CommentRepliesTests` (or `AdminCommentsTests`): approve → reject → `performEnqueued` → approve → `performEnqueued` sends exactly one mail; plus a deleted reply's drop does not mail on a later approve (deleted replies cannot be re-approved into a mail).
2. **Re-run the gate on the merged master.** The branch now merges prose-swift master (#38, #39 and others; merge commit e988e39). Fix any exact-pin list that the merge makes wrong (write-route list, registered-job names) and run `bin/check`.
3. **Job-level tests for the parent-side re-checks.** Add tests where the trigger enqueues (all conditions true) and then, before `performEnqueued`, (a) the parent is soft-deleted, and (b) the parent's subscriber unsubscribes or is unconfirmed if not already covered — each sends nothing. Also a job-level test for "own reply" only if reachable (the parent's identity cannot change, so skip and say so if not).
