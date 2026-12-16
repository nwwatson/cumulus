# Review: issue #388 (prose-swift PR #37, cumulus PR #491)

Public pages answer with the default settings on a fresh database.

What the reviewer ran:
- **Diff base:** prose-swift `origin/master...HEAD` (`deb6eb8...5c264c6`), 6 files, +103/-11. `origin/master` has not moved since the branch was cut, and GitHub reports the PR mergeable.
- **Targeted suites, all passed** on the private MongoDB (port 27030, through the gate throttle): `swift test --filter 'FreshDatabaseTests|SeedsTests|ScopeTests|FeedsControllerTests|AuthTests'`, 56 tests in 6 suites. The "Fresh database" suite ran (3 tests, 8 parameterized cases); it was not skipped.
- **Not run:** the full `bin/check` (the author reports 541 tests passing with none skipped; nothing gave a reason to repeat it), source mutants, and a production-environment container. The tests were graded by reading them.

## Acceptance Criteria
- [x] **A fresh production database answers `GET /` with 200 (defaults), or the documented choice is recorded in the deploy docs.** Met by the first half, and the behaviour is also recorded in the deploy docs.
  - Code: `app/filters/LoadSiteContext.swift:17-18` reads `SiteSetting.first(on:) ?? SiteSetting.unsavedDefault(now: Date())`. It does not call `current(on:)`, so nothing is written.
  - Both route groups that use `LoadSiteContext` (`app/config/routes.swift`: the HTML pages and feed/sitemap/robots) get the fallback. No other public request path calls `SiteSetting.single(on:)`; the one remaining caller is `app/jobs/SendPostNotificationsJob.swift:23`, which needs a published post and so an admin, by which time `LoadAdminSite` has stored the document.
  - `POST /subscriptions` reads `Current.site.value.emailBranding()` (`app/controllers/SubscriptionsController.swift:24`), so it also works from the defaults.
  - Docs: `README.md:292-296` (Deploy section) states the 200, the default name and description, that nothing is written, and when the document is stored.
  - Caveat, not a gap: the proof is in the `.testing` environment without `db prepare`. The request path has no environment branch (`app/config/configure.swift` branches only on password cost, mail delivery and the base URL), so this is accepted. The first container observation will be #477 or the M3 demo script, which records the status of `/` before setup.
- [x] **A test covers the empty-database public request.** `Tests/AppTests/FreshDatabaseTests.swift:35-49`: real MongoDB, a database no other suite names (`prose_swift_fresh_test`; grep finds it only in this file), the real `configureServices` boot, and `SiteSetting.count == 0` asserted before and after.
  - It fails if the fix is reverted: the same request was pinned at 500 by `SeedsTests` on master (`Tests/AppTests/SeedsTests.swift:448`, now `.ok`).
  - It fails if the filter writes: the count assertions at lines 47 and 64 catch `SiteSetting.current(on:)`.
  - The opposite fault (always serving the defaults) is caught by existing suites that store a document and read its values back, for example the robots `Disallow: /` test in `FeedsControllerTests`, which passed.

## Blocking
None.

## Non-blocking
1. **Merge order between the two PRs.** cumulus PR #491 says `Closes #388` and ticks the ledger (`docs/issues/m5/README.md:491`), but the fix is in prose-swift PR #37. Merge #37 first; otherwise #388 closes and #477 is unblocked with the 500 still on prose-swift `master`.
2. **Comment conflict with #476 is expected, and one line will go stale.** `app/models/SiteSetting.swift:28-32` and `:40-44` are edited next to the `App import` wording that #476 rewrites. Whoever merges second should also check `SiteSettingMissing`'s message (`app/models/SiteSetting.swift:68-72`): after this PR only the post notification job can raise it, so "run `App db seed` … or `App import`" is advice for a job log, not for a visitor. This PR is right to leave it to #476.

## Nits
- `Tests/AppTests/FreshDatabaseTests.swift:52` is named "every public GET answers on an empty database" but lists eight paths. `/subscriber_session`, `/unsubscribe` and `/email-preferences` sit behind the same filter and are not in it. Either add them with their expected statuses or name the test for what it lists.
- `Tests/AppTests/FreshDatabaseTests.swift:68-74`: the 404 case does not repeat the `SiteSetting.count == 0` check the other two cases make.

## Cumulus PR #491
The ledger line (`docs/issues/m5/README.md:491`) is ticked with the prose-swift PR reference in the form other lines use, and the M3 ledger's carried line is left unticked, as the plan says. The plan file records the SeedsTests amendment. No cumulus source changes. Nothing to fix beyond the merge order above.
