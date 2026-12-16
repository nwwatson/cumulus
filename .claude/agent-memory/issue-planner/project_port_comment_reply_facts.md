---
name: cumulus-port-comment-reply-facts
description: Facts read while planning #475 (comment replies and reply mail port) that later port plans reuse — exact-list pin on registered job names, issue criteria saying "422" for stream forms contradict ADR 0063, Rails mailer footer rule, full-document save hazards on Comment, per-issue prose-swift worktrees and parallel sessions
metadata:
  type: project
---

Read 2026-12-16 (prose-swift deb6eb8, cumulus e898a5e, prose-rails c176ff7). Nothing was built; re-check before citing.

- **Port issues now get their own prose-swift worktree** (`../prose-swift-<n>`, branch `issue-<n>-…`), with several sessions editing prose-swift in parallel. Likely-conflict lines to name in every port plan: `app/config/routes.swift`, the `app.cumulus.queue.jobs` and `app.cumulus.models` array literals in `app/config/configure.swift`, and `Tests/AppTests/PublishScheduledPostsJobTests.swift` (~line 68), which pins the registered job names as an **exact list**: any new `Job` edits it.
- **An issue criterion saying "422 with the form error" for a Turbo-stream form is wrong as written**: ADR 0063 decisions 2–3 make `.stream(…, orRedirect:, alert:)` answer 200 stream / 303, and prose-swift tests pin 200. Plan against the existing answer and flag it. Related: [[feedback-reprobe-issue-claims]].
- **Rails `mailer/_footer.html.erb`** shows `Unsubscribe` whenever the mailer sets `@unsubscribe_url`, and `Email preferences` only with `@email_preferences_url`. prose-swift's `MailerLinks` has both as non-optional strings and three text templates print `links.emailPreferences`, so a mail with only an unsubscribe link needs that type changed.
- **`Comment.softDelete` and the owner's edit are full-document `save`s**: any field owned by an `updateAll` (a claim marker, a flag an unsubscribe link clears) must be in `readonlyFields` (ADR 0061/0062). A `.custom` validation that inspects a related document runs on `save` too; gate new relational rules on `write.operation == .create`.
- `Resource("x", show:, destroy:)` serves GET, DELETE and the `_method=delete` POST (unlisted POST row when `create` is nil). `req.form`: an unparseable `ObjectID` field is a 400 before the Draft exists, so a user-supplied id that should give a form error is decoded as `String?`.
- `Subscriber` has no index on `identityID` (Rails has one); the only lookups so far go the other way.
- A fresh prose-swift worktree lacks the git-ignored `app/assets/builds/tailwind.css`; `PagesControllerTests` fails there for that reason alone. See [[cumulus-port-auth-facts]].
