# Issue #471: Port: reader handles — handle rules, PATCH /handle and the availability check

## Amendment 2026-12-17

The owner's instruction: use `req.back`. What changed in this plan:

- **Gap G1 is resolved.** It was filed as cumulus #548 and fixed by ADR 0089
  (`req.back(or:)`, PR #555, merge `f6ea85d`). The HTML fallback of
  `PATCH /handle` is now `orRedirect: req.back(or: Routes.root.path())`,
  Prose's `redirect_back fallback_location: root_path`. Criterion 3 is met
  in full; nothing is carried by a gap.
- **Removed:** the "file gap G1" step, the "stop and wait for the owner"
  condition, the doc comment naming the gap, the test pinning that a
  same-origin `Referer` is *not* followed, and the G1 ledger box (#548
  already has its ticked box in `docs/issues/m5/README.md`).
- **Added:** tests of the redirect back (same-origin `Referer` plus `Host`
  followed, with the notice and with the alert; no `Referer` and an
  other-host `Referer` go to `/`). A test must send `Host` itself: the
  in-memory tester sends none, and without it `back(or:)` gives the
  fallback.
- **New step 0 (prerequisites):** the shared `../cumulus` checkout must
  hold `f6ea85d` (it did not when this was written: it was at `6b657ae`),
  and the prose-swift worktree must be fast-forwarded to prose-swift
  `origin/master` (`6cb459b`, 12 commits ahead of the worktree's `42164bb`).
- **Stale notes fixed:** prose-swift now type-checks on Linux Swift 6.2
  (cumulus #543, prose-swift#58, is on prose-swift `origin/master`); the
  ledger line for #471 moved to line 496.

Everything else (the rules, both endpoints, the views, the script, the
seven interpretations) is unchanged.

## Where the work happens

- **Code:** the prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-471` (branch
  `issue-471-reader-handles`, cut from prose-swift `42164bb`, with no
  commits of its own yet; step 0 fast-forwards it to `origin/master`
  `6cb459b`). Every path below that starts with `app/` or `Tests/` is in
  that worktree.
- **Framework:** prose-swift builds against the shared checkout
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus` (`../cumulus`). Read
  it; never modify, move, pull or rebuild it. **It must contain cumulus
  `f6ea85d`** (the merge of #555, which adds `req.back(or:)`); the
  coordinator moves it there. Step 0 checks this. It also holds #439
  (`JSONResponse`, `TestBrowser.jsonHeaders`).
- **Cumulus worktree**
  (`/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/issue-471-reader-handles-6f6d55`):
  this plan file and the ledger edit in `docs/issues/m5/README.md`. No
  framework source changes.
- **Rails source:** `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
  (at `c176ff7`), read-only.
- **Mongo:** prose-swift tests run against a real MongoDB. This session's
  private one is `mongodb://localhost:27047` (container `mongo-471`): export
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27047/prose_swift_test` for
  every test and gate run.
- **Gate:** run it as
  `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 471 bin/check`
  from the prose-swift worktree (the wrapper limits the machine to two
  heavy runs at once). Use the same wrapper for any `swift test` run.
- **Linux:** no Linux run is asked for here. (prose-swift `origin/master`
  type-checks on Swift 6.2 again since prose-swift#58, cumulus #543.) Keep
  new code clear of the pattern that broke it: long chained expressions
  the 6.2 type-checker cannot finish; type them in steps.

## Understanding

Three things are ported from Prose:

1. **Handle rules on `Identity`** (`app/models/identity/handleable.rb`):
   trimmed and lowercased before validation; letters, digits and
   underscores; 3 to 30 characters; unique; nil allowed.
2. **`PATCH /handle`** (`handles_controller.rb`, `routes.rb:49`), behind
   `require_identity`: a Turbo Stream replacing `handle_form` with the
   display (`@handle`) or with the form, or a redirect with a flash.
3. **`GET /handle_availability?handle=`**
   (`handle_availabilities_controller.rb`, `routes.rb:50`), no sign-in: JSON
   `{"available": …}`, with `handle_check_controller.js` as its client.

No page renders the handle form, in Prose or here. The endpoints are ported
because owner decision 1 (2026-12-15) keeps every feature.

### Framework gap G1 (`redirect_back`): resolved

**Resolved 2026-12-17 by #548 / ADR 0089 (PR #555, merge `f6ea85d`).**

History: Prose's HTML fallback is `redirect_back fallback_location:
root_path, notice: …` (`handles_controller.rb:8,13`; the only
`redirect_back` in Prose). When this plan was first written Cumulus could
not say that: `FormOutcome` redirects take a `RoutePath`, `RoutePath.init`
is internal, and the app must not read `Referer` itself. The first version
of this plan redirected to the root and carried the "back" half of
criterion 3 under the gap. That workaround is withdrawn.

What the framework now gives
(`../cumulus/Sources/CumulusCore/Routing/Request+Back.swift`, ADR 0089):

```swift
extension Request {
    public func back(or fallback: RoutePath) -> RoutePath
}
```

It returns the `Referer`'s path (plus `?query`, never the host or the
fragment) when all of these hold, else `fallback`:

1. exactly one `Referer` header, parsing strictly (RFC 3986) as an absolute
   `http` or `https` URL;
2. its host equals the host of the request's single `Host` header, without
   case and ignoring any port; **no `Host` header means the fallback**;
3. its path starts with `/` and its second character is neither `/` nor `\`.

Two differences from Rails, both accepted by ADR 0089 and not to be worked
around: the `Location` is a path only (Rails sends the whole `Referer`), and
the status is 303 (Rails' `redirect_back` defaults to 302).

### Interpretations this plan is written against

Each is flagged for review; none needs new framework API.

1. **Uniqueness is the plain rule plus the existing index, not ADR 0056's
   collation.** The issue's sketch says "ADR 0056's case-insensitive check"
   and calls itself indicative. ADR 0056 ("#307's email is a different
   case") says normalising stays the tool when the stored case does not
   matter, and Prose lowercases the handle (`normalizes :handle`), exactly
   as it does the email. So `.unique(\.handle)` on the lowercased value,
   with the existing `Index(\.handle, unique: true, sparse: true)`, makes
   `Ab_1` and `ab_1` one handle. Using `.unique(\.handle, caseSensitive:
   false)` instead would need the index changed to `caseInsensitive: true`
   (a `db prepare` conflict that needs `--force` on every existing
   database), and the availability lookup, an exact-match `Query` with no
   collation API (ADR 0056 decision 3), could no longer use that index. The
   index declaration and its pin in `ModelDeclarationTests` do not change.
2. **A blank handle is stored as nil**, as the acceptance criteria and draft
   22 (#449) say. This diverges from Prose, where `""` survives
   normalisation and then fails the format and length rules. Reason: ADR
   0030 decision 3 lets `.length` and `.format` pass a blank, and two `""`
   handles would collide under the sparse unique index.
3. **A `PATCH /handle` that clears the handle answers the form, not the
   display.** Prose would render the display as a bare `@`. The redirect
   answer is unchanged ("Handle updated.").
4. **The form shows the error.** Prose's `_form` partial has no error
   markup, but criterion 3 says "the form with the error". The first full
   message (for example "Handle is too short (minimum is 3 characters)") is
   printed in the existing `#handle_availability` status span with the
   classes the Stimulus controller gives "Taken" (`text-sm text-red-600`).
   No new markup or CSS.
5. **The availability check answers JSON for every `Accept`.** Prose also
   answers a Turbo Stream replacing `handle_availability`. Nothing requests
   it: the Stimulus controller asks for JSON, the criteria name only JSON,
   and ADR 0070 decision 9's table fixes this endpoint's answer as
   `JSONResponse.ok({available})`. The stream answer is not ported. (Cumulus
   has no "stream or JSON" answer for a `GET`; that is not filed as a gap
   because nothing needs it.)
6. **"Sets no cookie" and "read-only"** are met for an anonymous asker, a
   signed-in subscriber and a signed-in admin. The endpoint finds the asker
   with the two filters every public page uses (`ResumeSubscriberSession`,
   `ResumeIdentity`). Those filters clear a *stale* credential: a
   `subscriber_id` cookie naming no confirmed subscriber is deleted, and an
   expired session is deleted with its cookie. That cleanup still happens
   here, as on every public page; a test documents it. Reading a valid
   signed cookie writes nothing: `SignedCookiesMiddleware` emits
   `Set-Cookie` only for a pending set or delete, or a flash that was set or
   shown (`Sources/CumulusCore/Security/SignedCookiesMiddleware.swift`), and
   a `JSONResponse` shows no flash. **So reading an optional identity
   without a `Set-Cookie` is not a framework gap.** The route must stay
   outside `StartFormToken`, which would set the `form_token` cookie.
7. **Trimming** uses `.whitespacesAndNewlines`, as `Subscriber.normalize`
   does. Ruby's `strip` removes only ASCII whitespace and NUL, so a handle
   wrapped in a no-break space is trimmed here and refused there.

## Milestone

M5 (the full Prose port), track E. The Prose need: `Identity.handle` is
stored with no rules, and draft 22 (#449, admin profile) needs the same
rules; `HandlesController` and `HandleAvailabilitiesController` are Prose
features kept by owner decision 1.

## ADR Coverage

No new framework API is introduced by this issue. Everything used is
covered by an accepted ADR:

- Validation rules and `beforeValidation`: ADR 0026, ADR 0030 (blank
  handling, `.unique` skipping nil, computed regex).
- Uniqueness by normalising: ADR 0056's own guidance (interpretation 1).
- `Resource`, form decoding, `FormOutcome`: ADR 0027; Turbo Stream answers:
  ADR 0063.
- Signed cookies, flash, form token, `StartFormToken` placement: ADR 0029,
  ADR 0032, ADR 0041 decisions 3 and 5.
- The JSON answer: ADR 0070 decisions 1 and 9 (which names #471), ADR 0081;
  `TestBrowser.jsonHeaders`: ADR 0070 decision 12.

- The redirect back: **ADR 0089** (`req.back(or:)`, accepted 2026-12-17,
  built by #548). Its sample code is this issue's `update` action.

## Files to Touch

prose-swift worktree (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-471`):

- `app/models/Identity+Handle.swift` — new. The handle rules in one place:
  `handleFormat` (a computed `Regex`, ADR 0030 decision 2), `handleLength`
  (`3...30`), `normalizeHandle(_:)` (trim, lowercase, blank to nil),
  `handleRules` (the `ValidationRule` list) and
  `isHandleAvailable(_:asker:on:)`. A separate file so #449, which adds
  rules for the other profile fields, conflicts on one line of
  `Identity.swift` only.
- `app/models/Identity.swift` — add `static var validations` returning
  `handleRules` and `mutating func beforeValidation(_:)` that normalises
  `handle`, both in the struct body as `Subscriber` has them; update the
  type's doc comment to say the handle is stored trimmed and lowercased.
- `app/controllers/HandlesController.swift` — new. `update`.
- `app/controllers/HandleAvailabilitiesController.swift` — new. `show`, and
  its `Encodable & Sendable` body type with one `available: Bool` field.
- `app/views/components/handle_form.html` — new (type `HandleForm`). Port of
  `handles/_form.html.erb`.
- `app/views/components/handle_display.html` — new (type `HandleDisplay`).
  Port of `handles/_display.html.erb`.
- `app/javascript/controllers/handle_check_controller.js` — new, a
  byte-for-byte copy of the Rails file. `lib/timers.js`, which it imports,
  is already here and identical to Prose's; `pinAll` picks the new file up,
  so `app/config/importmap.swift` only gets `handle_check_controller.js`
  added to the comment that lists `lib/timers` importers.
- `app/config/routes.swift` — two `static let`s, `handle` added to the
  `RequireIdentity` group, and a new group for `handleAvailability`.
- `app/models/Page+Write.swift` — comment only: drop `handle` and
  `handle_availability` from the list of reserved slugs "whose routes the
  port does not have yet". The set itself is unchanged.
- `Tests/AppTests/IdentityHandleTests.swift` — new. Model rules.
- `Tests/AppTests/HandlesTests.swift` — new. Both endpoints, the routes
  table, the script.

Cumulus worktree:

- `docs/plans/issue-471.md` — this plan.
- `docs/issues/m5/README.md` — tick `#471 (44-port-reader-handles)` (line
  496) with the prose-swift PR number. No other box: #548 is already
  ticked at line 468.

Not touched, and why: `Tests/AppTests/ModelDeclarationTests.swift` (the
index does not change); `app/assets/tailwind/components/_handle-display.css`
(already ported); every test that stores an identity with a short,
hyphenated or blank handle (`AuthorsControllerTests`, `ScopeTests`,
`PostVisibilityTests`, `SchemaTests`, `ComponentTests`) uses `insert(on:)`
or no database, and `insert` runs no hooks and no rules.

## Order of Operations

0. **Prerequisites. Stop if either fails; do not fix them yourself.**
   - The shared cumulus checkout holds `req.back(or:)`:
     `git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus merge-base --is-ancestor f6ea85d HEAD`
     must exit 0. (It exited 1 on 2026-12-17: the checkout was at `6b657ae`,
     22 commits behind cumulus `origin/master`.) If it exits non-zero, stop
     and tell the coordinator; never pull, switch or rebuild that checkout.
   - Bring the prose-swift worktree up to date. It has no commits of its
     own, so: `git -C /Users/nwwatson/Projects/full-stack-vapor/prose-swift-471 fetch origin`
     then `git -C … merge --ff-only origin/master`. If the fast-forward is
     refused (someone committed there), rebase onto `origin/master` instead.
     The 12 commits it brings (#450 featured image, prose-swift#58) touch
     none of the files this plan edits, but the newer cumulus checkout is
     what that master was built against, so build on it.
1. *(Removed 2026-12-17: gap G1 was filed as #548 and is fixed.)*
2. **Rules.** Write `Identity+Handle.swift`:
   - `handleFormat`: `/[a-zA-Z0-9_]+/` (Prose's `\A[a-zA-Z0-9_]+\z`; the
     rule and the check both use `wholeMatch`).
   - `normalizeHandle(_ raw: String?) -> String?`: nil for nil; otherwise
     trimmed with `.whitespacesAndNewlines` and lowercased; nil when the
     result is empty.
   - `handleRules`, in Prose's error order (uniqueness, format, length):
     `.unique(\.handle)`, `.format(\.handle, handleFormat, message: "can
     only contain letters, numbers, and underscores")`, `.length(\.handle,
     min: 3)`, `.length(\.handle, max: 30)`. The default messages are
     Prose's: "has already been taken", "is too short (minimum is 3
     characters)", "is too long (maximum is 30 characters)".
   - `isHandleAvailable(_ raw: String?, asker: Identity?, on:)`: normalise;
     false for nil, for a length outside `handleLength`, or for no whole
     match of `handleFormat` (owner decision 2: fix); otherwise whether no
     identity other than the asker holds it:
     `Identity.where(\.handle == handle, \.id != asker.id).exists(on:)`, or
     without the id condition for no asker. The lookup is exact; stored
     handles are lowercase.
   Then add `validations` and `beforeValidation` to `Identity`. Verify with
   `IdentityHandleTests`.
3. **Views.** Write the two components.
   - `handle_display.html`: `@template(identity: Identity)`,
     `<div id="handle_form" class="handle-display">` holding
     `<span class="handle-display__text">@{ identity.handle ?? "" }</span>`.
     A literal `@` before an interpolation compiles (probed with the
     template compiler in `../cumulus/.build/debug`).
   - `handle_form.html`: `@template(handle: String?, error: String?)`. The
     markup is what Rails' `form_with url: handle_path, method: :patch`
     renders, attribute order included: the wrapper
     `<div id="handle_form" data-controller="handle-check">`; a
     `method="post"` form with `action={ Routes.handle.path() }` and the
     partial's classes; `<input type="hidden" name="_method" value="patch"
     autocomplete="off">`; `{ context.csrfTokenField }`; the text input
     (`value`, `placeholder="Choose a handle"`,
     `data-handle-check-target="input"`,
     `data-action="input->handle-check#check"`, the partial's classes,
     `type="text" name="handle" id="handle"`); the status span
     `<span id="handle_availability" data-handle-check-target="status">`,
     which carries `class="text-sm text-red-600"` and the message when
     `error` is set; and the submit (`name="commit" value="Save"`, the
     partial's classes). The English strings are `handles.form.choose_handle`
     and `shared.save` from `config/locales/en.yml`.
4. **`HandlesController.update`**, returning `FormOutcome`. Take a `var`
   copy of `Current.identity.value` (throw `Abort(.unauthorized)` when nil,
   as `LovesController` does; `RequireIdentity` has already refused). Decode
   a `Decodable & Sendable` input with one `handle: String?` field through
   `req.form` (a missing field is nil, which clears the handle, as Rails'
   `params[:handle]` does). Assign and `save(on: req.db)`.
   - `ValidationFailed<Identity>`: `.stream(.replace("handle_form",
     HandleForm(handle: <the refused value, as normalised>, error: <first
     full message>)), orRedirect: req.back(or: Routes.root.path()), alert:
     "Handle could not be updated.")`.
   - Success with a handle: `.stream(.replace("handle_form",
     HandleDisplay(identity:)), orRedirect: req.back(or:
     Routes.root.path()), notice: "Handle updated.")`.
   - Success with nil: `.replace("handle_form", HandleForm(handle: nil,
     error: nil))`, the same `orRedirect` and notice. Compute
     `let back = req.back(or: Routes.root.path())` once and use it in all
     three answers. Write the two success answers as
     separate `return`s: `.replace` takes `some Template`, so a ternary over
     two component types does not compile.
   The doc comment names the Rails analogue (`redirect_back
   fallback_location: root_path`, here `req.back(or:)`, cumulus ADR 0089)
   and interpretations 3 and 4. The app reads no `Referer` or `Host` header
   itself.
5. **`HandleAvailabilitiesController.show`**, returning
   `JSONResponse<Availability>`: read `req.query[String.self, at:
   "handle"]`, call `Identity.isHandleAvailable` with
   `Current.identity.value`, return `.ok(Availability(available:))`. The doc
   comment says it reveals only whether a handle is taken, what the author
   and comment pages already show, and names interpretations 5 and 6.
6. **Routes.** In `app/config/routes.swift`:
   - `static let handle = Resource("handle", update: HandlesController.update)`
     with a doc comment (`resource :handle, only: [:update]`), listed in the
     existing `Group(before: RequireIdentity())` beside `comments` and
     `love`. It inherits the form-token check.
   - `static let handleAvailability = Resource("handle_availability", show:
     HandleAvailabilitiesController.show)`, listed in a new top-level
     `Group(before: ResumeSubscriberSession(), ResumeIdentity())`, with a
     comment: JSON, no `StartFormToken`, so it sets no cookie; no
     `LoadSiteContext`, because nothing it answers reads the site.
   Both literals beat the `:slug` catch-all (ADR 0010 §3), and both are
   already in `Page.reservedSlugs`.
7. **Script.** Copy `handle_check_controller.js` from prose-rails
   unchanged; update the two comments (`importmap.swift`, `Page+Write.swift`).
8. **Request tests** (`HandlesTests`), then
   `swift format --in-place --recursive app Tests`.
9. **Gate:** `run-gated.sh 471 bin/check` in the prose-swift worktree with
   `CUMULUS_TEST_MONGO_URL` set; all suites must run, not skip. State the
   result in the PR body.
10. **Ledger** in the cumulus worktree: tick #471 with the prose-swift PR
    number (line 496). Commit messages say the work serves M5.

## Test Strategy

Swift Testing, real MongoDB, each suite `.serialized` and `.enabled` on
`TestDatabase.isReachable()` as `LovesTests` is. No mocked driver. Each
Mongo suite gets its own database through
`CommentsTestDatabase.withApp(database:)`, which runs the real `db prepare`
(so the unique sparse index exists) and gives a recording outbox for
subscriber sign-in: `prose_swift_identity_handle_test` and
`prose_swift_handles_test`. Requests go through `TestBrowser` with the
`AdminBrowser` and `SubscriberBrowser` helpers; a `PATCH` is a POST with
`_method=patch`, as the form sends it.

**`IdentityHandleTests`** ("Identity handle"):

- `normalizeHandle`, pure: `"  MyHandle  "` gives `"myhandle"`; `""`,
  `"   "` and nil give nil.
- Creating and saving an identity with `"  Ab_1 "` stores `ab_1` (read back
  from the database); saving with `""` or spaces stores nil.
- Refusals, each checked on `errors[\.handle]` with Prose's text: `ab` (too
  short), 31 characters (too long), `bad handle!` and `a-b` (format); `a!`
  gives the format message and the too-short message in that order. 3 and
  30 characters pass.
- `Ab_1` is refused with "has already been taken" when another identity
  holds `ab_1`; saving the holder itself again passes.
- Two identities with no handle are both created, and two created with `""`
  are both stored (as nil).
- No new race or index test: the index declaration is unchanged and
  already pinned by `ModelDeclarationTests`, and mapping a duplicate-key
  refusal to the field error is cumulus's behaviour, tested there.
- `isHandleAvailable`: false for `ab`, `bad!`, a 31-character value, blank
  and nil; false for `Ab_1` with another holder; true for the holder asking
  about its own; true for a free handle.

**`HandlesTests`** ("Handles"):

- `PATCH /handle`, signed-in subscriber, Turbo headers
  (`browser.turboStreamHeaders`): 200, a `<turbo-stream action="replace"
  target="handle_form">` holding the display with `@ab_1` for input
  `" Ab_1 "`; the stored handle is `ab_1`.
- The same for a signed-in admin (`AdminBrowser.signIn`, then a public page
  for the token): the admin's own identity is changed.
- Refused, Turbo: `ab` answers 200 with the form, the input's value `ab`,
  and "Handle is too short (minimum is 3 characters)" in the
  `handle_availability` span; a handle another identity holds answers the
  form with "Handle has already been taken". Nothing is stored. The streamed
  form carries the `_method` and token fields, and posting it again works.
- Cleared, Turbo: a blank handle answers the form and stores nil.
- Without Turbo (`browser.headers`), the redirect back. The in-memory
  tester sends no `Host` header, and `back(or:)` gives the fallback without
  one, so these cases add both headers themselves. Write one private helper
  in the test file, as cumulus's `RequestBackTests` does:
  `backHeaders(_ headers: HTTPHeaders, referer: String, host: String =
  "example.test")`, which calls `replaceOrAdd(name: .host, …)` and
  `replaceOrAdd(name: .referer, …)`. `TestBrowser` has no such helper and
  needs none.
  - Success, `Referer: https://example.test/?from=handle`, `Host:
    example.test`: 303, `Location` exactly `/?from=handle` (a path, not the
    URL); absorbing the answer and then getting that location shows "Handle
    updated."; the handle is stored.
  - Failure (`ab`), same headers: 303 to `/?from=handle`; the next page
    shows "Handle could not be updated."; nothing is stored.
  - A deeper page: `Referer: https://example.test/posts/hello?x=1` gives
    `Location: /posts/hello?x=1` (the location only; the page need not
    exist).
  - `Host` with a port (`example.test:8080`) and the same `Referer` host
    still follows it.
  - No `Referer` (with `Host` sent): 303 to `/`, for success and failure.
  - Another host (`Referer: https://evil.example/posts/hello`, `Host:
    example.test`): 303 to `/`, and the flash still shows on `/`.
  - The Turbo answer is unaffected: the same `Referer` and `Host` on
    `browser.turboStreamHeaders` still answer 200 with the stream.
  The parsing edge cases (`//evil.example`, `/\evil`, `javascript:`,
  repeated headers) are cumulus's and are tested there; do not repeat them.
- Anonymous with a valid form token: 303 to `/`, "Please sign in to
  continue.", nothing stored (as `LovesTests.anonymousRefused`).
- No form token (`AdminBrowser.cookiesOnly`): 422, nothing stored, for a
  signed-in reader.
- `GET /handle_availability`, sent with `browser.jsonHeaders`; the body is
  compared as the exact string `{"available":true}` or
  `{"available":false}` and the content type is JSON:
  - `?handle=Ab_1` is false when another identity holds `ab_1`;
  - true when only the asker holds it, for a subscriber and for an admin;
  - false for the same handle asked anonymously;
  - true for a free handle, anonymous;
  - false for `ab`, for `bad!` (percent-encoded), for a 31-character value,
    for an empty value and with no `handle` parameter.
- Cookies: `answer.setCookies.isEmpty` for an anonymous request with no
  cookies, for a browser that already holds a `form_token`, for a signed-in
  subscriber and for a signed-in admin; and the admin's session and the
  subscriber are still stored afterwards. One further case documents
  interpretation 6: a browser whose subscriber has since unsubscribed gets
  the `subscriber_id` deletion (`SubscriberBrowser.deletesSubscriberCookie`),
  as on any public page.
- Read-only: the identity count and the asker's `updatedAt` are unchanged
  after a check.
- Routes table: `/handle` lists `PATCH` and `PUT`, both `checksFormToken`;
  `/handle_availability` lists `GET` only (the idiom of
  `CommentNotificationsTests.routes`).
- The script: the rendered importmap (on a page that prints it; check the
  public layout first, else an admin page) holds
  `"controllers/handle_check_controller":`, as `AdminPostsTagsTests` checks
  the tag picker's; and `app/javascript/controllers/handle_check_controller.js`
  requests `/handle_availability?handle=` and reads `data.available`. The
  verbatim copy is checked by `diff` against prose-rails and stated in the
  PR body, since tests cannot read a sibling checkout.

No golden files: no template-compiler behaviour changes. No generator
change. **No existing test or fixture should need to change.** If one
fails, it is a full `create` or `save` of an identity whose handle breaks
the new rules; a survey found none (every `identity.create` in `app/` and
`Tests/` has a nil handle). Fix such a test by giving it a valid handle,
and say so in the PR body.

## Non-Goals

- **Reading `Referer` or `Host` in app code**, or sending the whole
  `Referer` URL or a 302 to match Rails byte for byte. `req.back(or:)` is
  the whole of it (ADR 0089 decisions 3 and 4).
- Making `back(or:)` consult `Current.baseURL` or `APP_URL` for a proxy
  that rewrites `Host`. ADR 0089 defers that; behind such a proxy the
  reader lands on `/`, which is safe.
- A `TestBrowser` helper for `Host`/`Referer` in cumulus. The few lines
  live in the test file.
- **Any change under `../cumulus/Sources`**, or pulling the shared checkout.
- A page that shows the handle form, or rendering `HandleForm` or
  `HandleDisplay` on any existing page (Prose has none).
- The admin profile form and the rules for `name`, `website_url`,
  `twitter_handle` and `github_handle` (#449). Do not add
  `.presence(\.name)` here.
- Changing the index to `caseInsensitive: true` or using
  `.unique(_:caseSensitive: false)` (interpretation 1).
- The Turbo Stream answer of the availability check (interpretation 5).
- A `RateLimit` on the availability check. Prose has none, and it writes to
  Mongo on every request, which the read-only criterion rules out.
- Reserved or offensive-word lists.
- A read-only variant of `Session.resume` or of the resume filters
  (interpretation 6). If the owner wants no stale-cookie cleanup on this
  route, that is a follow-up issue.
- Backfilling or normalising handles already stored. Seeds are lowercase
  and valid.
- Editing the Stimulus controller, including to send `X-CSRF-Token` or to
  use `lib/request`.
- Linux build work of any kind (cumulus #543 is closed).

## Risks

- **The shared cumulus checkout must hold `f6ea85d`.** Without it
  `req.back` does not exist and the app does not compile. Step 0 checks;
  the coordinator, not the implementer, moves the checkout.
- **A redirect-back test that forgets `Host` passes for the wrong reason
  or fails confusingly**: every answer is `/`. Each "followed" case must
  assert a `Location` other than `/`.
- **Strict `Referer` parsing**: a raw `[`, `]`, `|`, `^` or `\` in the
  referring URL means the fallback. No Prose link has one; noted only.
- **Merge conflict with #449** (worktree `prose-swift-449`, not started),
  which adds `validations` and probably `beforeValidation` to `Identity`.
  Keeping the handle rules in `Identity+Handle.swift` and exposing
  `handleRules` and `normalizeHandle` reduces it to the two members in
  `Identity.swift`; whoever merges second concatenates.
- **`routes.swift` is edited by every parallel port session.** Add lines;
  do not reflow the file.
- **`save(on:)` replaces the whole document** from the copy `ResumeIdentity`
  loaded at the start of the request. A profile edit landing in between is
  overwritten. Prose's `update(handle:)` writes one column. The window is
  one request and no reader can reach the form; noted, not fixed.
- **From now on every `create` or `save` of an `Identity` runs the handle
  rules.** A stored handle that breaks them (only possible through
  `insert`) makes any later full save of that identity fail with a handle
  error. Seeds and the app's own writers are clean.
- **Tailwind classes** in the form (`flex-1`, `ring-ink-blue`,
  `text-green-600`, `text-red-600`) cannot be checked locally (no Tailwind
  v4 binary; the CSS is built in the image), and no page shows the form.
  They are Prose's classes, unchanged.
- **The shared cumulus checkout moves under you.** If another session
  pulls it during the build, `Package.resolved` or the build cache may move;
  rerun the gate rather than debugging a cumulus compile error.

## Complexity Assessment

low to medium — the code is small and uses only shipped API (one model
extension, two short controllers, two components, one copied script), which
matches the `complexity:low` label; the test surface (two sign-in kinds,
stream and redirect answers, the redirect back with its `Host` header,
cookie checks) is what pushes it toward medium.
