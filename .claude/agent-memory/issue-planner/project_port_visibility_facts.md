---
name: port-visibility-facts
description: Facts for planning any prose-swift work that reads a post body or builds a reader (REST API #463, MCP #464, exports, memberships #459) — where the access rule lives, which test database can sign readers in, and form-field fallout
metadata:
  type: project
---

Learned planning #453 (2026-12-16, prose-swift `2d91dbf`).

- **`ResumeSubscriberSession` loads only `Subscriber.confirmed`** (confirmed and not unsubscribed) and deletes any other cookie, as Rails does. So "unconfirmed" and "unsubscribed" readers are anonymous at request level; Rails' `accessible_by?` itself checks only `confirmed?`.
- **The feed/sitemap/robots group runs no session filter.** Anything there is anonymous and must not read a `RequestLocal` that `ResumeIdentity` sets (unset read traps, killing the test process).
- **Only `CommentsTestDatabase.withApp(database:)` (and `SubscribersTestDatabase`) can sign in both staff and subscribers**: they drop users/sessions/subscribers and give a mail outbox. `PostsTestDatabase` drops only the six imported collections.
- **A required field added to `Post.Draft` breaks hand-built submissions**: `AdminPostsTests.formFieldNames` (the helper submits only listed names), two lists in `AdminPostsOwnershipTests`, and the whole-document pins in `AdminPostsViewTests`. Missing/invalid form field = `FormError` = 400.
- **The existing form round-trip tests cannot catch an `apply` that skips a field** (they apply the draft to the record it was rendered from).
- Issue bodies written before a sibling PR merges go stale within hours in M5: fetch prose-swift `origin/master` at the end of planning too, not only at the start (#454 merged mid-plan).

**Why:** each decided a file or a test in the #453 plan.

**How to apply:** cite for #459, #463, #464 and the export port. Related: [[port-auth-facts]], [[port-page-facts]], [[cumulus-form-decoding-facts]].
