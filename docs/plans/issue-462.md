# Issue #462: Port: API tokens — the `ApiToken` model and its admin page, with the raw token shown once and never stored or put in a cookie

Planned 2026-12-16 against cumulus `master` e898a5e, prose-swift
`origin/master` deb6eb8 (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-462`, branch
`issue-462-api-tokens`) and prose-rails c176ff7.

## Understanding

Port Prose's `ApiToken` model and its admin page (index, create, revoke)
into **prose-swift**. Nothing is written in cumulus except the ledger tick.
The raw token is shown once, in the 200 Turbo Stream answer to the create
POST (ADR 0070 decision 11, ADR 0063), and is never stored, never in a
cookie or the flash, never logged.

Where the code goes: all Swift, templates and JavaScript land in the
prose-swift worktree above. It consumes Cumulus through
`path: "../cumulus"`, which is the main cumulus checkout on `master`.

**One acceptance criterion is blocked by a framework gap** (details under
"Framework gap (blocker)" below): "That response carries `Cache-Control:
no-store`". A write action must return `FormOutcome`, and
`FormOutcome.stream` gives the action no way to add a response header.
prose-swift's rule is that gaps are filed in cumulus and never worked
around, so this plan does not plan a workaround. Every other criterion can
be built and tested today; the plan is ordered so that only one assertion
waits on the gap.

Source read (plan against this, not the issue's summary):

- `prose-rails/app/models/api_token.rb`
  - `belongs_to :user`; `validates :name, presence: true`;
    `validates :token_digest, presence: true, uniqueness: true`;
    `validates :token_prefix, presence: true`.
  - `scope :active` is `revoked_at: nil`.
  - `generate_for(user, name:)`: raw is `"prose_" + SecureRandom.hex(32)`
    (70 characters), digest `SHA256.hexdigest(raw)`, prefix
    `raw.first(12)` (`prose_` plus 6 hex). Returns `[record, raw]`.
  - `find_by_raw_token`: nil unless `raw.present?` (so nil, `""` and
    whitespace-only are all nil with no query), then
    `active.find_by(token_digest:)`.
  - `revoke!` sets `revoked_at` to now. `revoked?`. `touch_usage!(ip_address:)`
    sets `last_used_at` and `last_used_ip`.
- `app/models/user/api_tokenable.rb`: `has_many :api_tokens, dependent:
  :destroy` and `generate_api_token!(name:)`, a one-line forward to
  `ApiToken.generate_for`.
- `app/controllers/admin/api_tokens_controller.rb`
  - index: admin gets every token, newest first, with owner; anyone else
    gets `current_user.api_tokens`, newest first.
  - create: `params[:name]` is a **top-level** field (not nested under a
    model key). Redirect with notice "API token created." and
    `flash[:raw_token]`.
  - destroy: admin finds any token, a writer only their own (a miss is
    `RecordNotFound`, 404); `revoke!`; redirect with notice
    "API token revoked.". Revoking an already revoked token is allowed and
    moves `revoked_at` (the button is hidden on revoked rows, so only a
    hand-made request does it).
- `app/views/admin/api_tokens/index.html.erb`: the page header, the reveal
  box, the create form, then a mobile card list (`lg:hidden`) **and** a
  desktop table (`hidden lg:block`) of the same tokens, or the empty state.
  Each token therefore has two Revoke forms on the page.
- Strings (`config/locales/en.yml:565-582`, `:39-51`, `:1106-1108`):
  title "API Tokens"; "Your new API token (copy it now — it won't be shown
  again):"; "Copy"; "Create New Token"; "Token Name"; placeholder
  "e.g., Claude Desktop"; "Generate Token"; column heads "Name", "Prefix",
  "Owner", "Last Used", "Created", "Status"; "Revoke"; confirm "Revoke this
  token? Any applications using it will lose access."; empty state "No API
  tokens yet. Create one to connect Claude Desktop or other MCP clients.";
  badges "Active" / "Revoked"; "Never"; "ago". English only (M5 owner
  decision), so the strings are written into the templates.
- Helpers: `status_badge(label, color_class:, size: :sm)` is
  `<span class="inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium …">`;
  `admin_th_classes` is `px-6 py-3 text-left text-xs font-medium uppercase
  tracking-wider text-gray-500`; last used is
  `time_ago_in_words(t) + " ago"` or "Never"; created is
  `l(date, format: :short)`, `"%b %-d, %Y"`.
- Sidebar (`layouts/_admin_sidebar_content.html.erb:60-70`): a "System"
  heading with Profile, Settings, Navigation, Passkeys, **API Tokens**
  (icon `key`, shown to every role), Webhooks, Exports. prose-swift's
  sidebar has no System section yet.
- `test/models/api_token_test.rb` exists; there is no Rails controller test
  for the admin page.

Decisions this plan makes, and flags:

1. **The reveal mechanism is ADR 0070 decision 11**, as the issue's
   "Changes from the accepted M5 ADRs" section says. Option (b) (a
   server-side reveal record) was rejected there and is not planned.
2. **A blank name is a model validation, not an `isEmpty` guard.** ADR
   0070's sketch tests `form.name.isEmpty`; Prose's rule is `presence`,
   which also refuses whitespace-only. `ApiToken.validations` carries
   `.presence(\.name)`, and the action catches `ValidationFailed<ApiToken>`
   and answers `.invalid(…)` (422) with "Name can't be blank". A missing
   `name` field decodes as `""` and gets the same answer.
3. **`ApiToken.generate(for:name:on:)` and `ApiToken.authenticate(raw:on:)`
   are the two entry points.** `authenticate` needs the database, so it
   takes `on db:`; the issue's `authenticate(raw:)` spelling omits it.
   Prose's `User#generate_api_token!` forwarder is not ported: the action
   calls `ApiToken.generate(for: Current.user.value, …)` directly, as the
   ADR sketch does.
4. **The create answer streams three replacements**, not the sketch's two:
   the reveal box, the token list, and the create form (so the name field
   is cleared; otherwise a second click makes a second token with the same
   name). All three targets are on the index page.
5. **Sidebar edit.** The caller asked for a one-line nav edit. Prose puts
   the link under a "System" heading that prose-swift does not have yet, so
   the smallest faithful edit is one contiguous insertion: the System block
   with the single API Tokens link, placed after the Audience block and
   before `</nav>`. It touches no existing line. If another M5 port has
   already added the System block when this branch rebases, the edit
   becomes the one link line inside it.
6. **`has_many … dependent: :destroy`** has nothing to attach to:
   prose-swift has no user deletion. Not ported; a comment on the model
   says so.

## Milestone

M5 (PRD §5), track E. The Prose need: the REST API (#463) and the MCP
endpoint (#464) authenticate with these tokens, and prose-swift has no
token model or page. Ledger: `docs/issues/m5/README.md`, Wave 1,
`- [ ] #462 (35-port-api-tokens-admin)`.

## ADR Coverage

No new app-developer-facing API in this issue as planned; it is app code
on accepted ADRs:

- **ADR 0070** decision 11 (showing a raw secret once through the Turbo
  Stream answer, `data-turbo-temporary`) and decision 5 (the token model
  and digest lookup are app code).
- **ADR 0063** (`FormOutcome.stream(_:orRedirect:notice:alert:)`,
  `TurboStream.replace`, `TestBrowser.turboStreamHeaders`,
  `RenderedTurboStreams`).
- **ADR 0029** decision 2 (the flash cookie is signed, not encrypted, so it
  must not carry the token) and its timing row (lookup by indexed digest,
  no comparison in Swift).
- **ADR 0027** decision 4 (`.invalid` is the 422), **ADR 0026**
  (validations, `create`), **ADR 0010** (routes, filters).

### Framework gap (blocker)

**`Cache-Control: no-store` on the stream answer cannot be set from app
code.** Verified on cumulus master e898a5e:

- `Resources(create:)` requires `-> FormOutcome`
  (`Sources/CumulusCore/Routing/Resources.swift:63`).
- `FormOutcome.streamResponse` builds the 200 itself and sets only
  `Content-Type` (`Sources/CumulusCore/FormOutcome.swift`, last method).
  `FormOutcome` has no header parameter and no way to reach the response.
- `BeforeFilter` cannot see or change a response
  (`Routing/BeforeFilter.swift`); ADR 0010 rejected filters-as-middleware
  with "a middleware can rewrite the response. That is `after`/`around`
  territory, and nothing in M1 pulls it."
- `PostRoute` (any return type) boots only inside `formToken: .skip`, which
  this form must not use.
- ADR 0070 decision 11 says "No framework change", but it never mentions
  `no-store`; the criterion comes from the issue body (draft 35) and the
  ADR does not contradict it, so it stands.

The one app-side route left is a global Vapor middleware in
`configure.swift` that matches the path string and rewrites the response.
That is a workaround (a second, stringly route table outside the routes
DSL), so it is **not planned**.

What to do: file a cumulus issue (`kind:gap`, `area:core`, M5, pulled by
#462, and by #469's signing secret) titled along the lines of "Core: a
write action's Turbo Stream answer cannot carry `Cache-Control: no-store`".
Two shapes for whoever designs it, not decided here:

- every `.stream` 200 answers `Cache-Control: no-store` (it answers a
  non-GET and is never reusable). No new API; a behaviour change recorded
  as a pointer note on ADR 0063. Probably no `needs-adr`.
- a per-outcome or per-group way to add response headers. New
  app-developer API, so `needs-adr` and `/design-api`.

Until that issue lands, the `no-store` assertion in the leak test cannot
pass. The owner may instead waive the criterion (a `fetch` answer to a POST
is not stored by HTTP caches, so the header is defence in depth); that is
the owner's call and must be recorded on #462, not assumed.

Not gaps (checked):

- **SHA-256**: `SHA256` comes with `import Vapor` (swift-crypto re-export);
  prose-swift already uses it in `app/models/Subscriber+Authentication.swift:21`.
  Vapor's `Sequence<UInt8>.hex` gives lowercase hex.
- **CSPRNG**: `SystemRandomNumberGenerator` (what
  `CumulusCore.SecureToken.urlSafe` uses). `SecureToken` has no hex
  spelling, and the issue names `SystemRandomNumberGenerator` directly, so
  32 random bytes and `.hex` in the model is app code, not a gap.
- **Log capture in tests**: `Application.logger` is settable and the
  in-memory tester builds each `Request` with `app.logger`
  (`VaporTestUtils/TestingApplication.swift:135,162`). Cumulus's
  `LogRecorder`/`CapturingLogHandler` live in `Tests/CumulusCoreTests` and
  cannot be imported, and prose-swift has no log-capturing test yet, so the
  port adds a small swift-log `LogHandler` to its own test support. That is
  ordinary test code.

## Files to Touch

All paths are in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-462`
unless marked cumulus.

New files:

- `app/models/ApiToken.swift` — `@Model("api_tokens") struct ApiToken`:
  `id`, `userID: ObjectID`, `name`, `tokenDigest`, `tokenPrefix`,
  `lastUsedAt: Date?`, `lastUsedIP: String?`, `revokedAt: Date?`,
  `createdAt`, `updatedAt`; `indexes` (`Index(\.tokenDigest, unique: true)`,
  `Index(\.userID)`); `validations` (Prose's three presences and
  `.unique(\.tokenDigest)`); `static let prefix = "prose_"`; `active`
  query; `digest(_:)`; `generate(for:name:on:)`; `authenticate(raw:on:)`;
  `revoke(now:on:)`; `isRevoked`; `touchUsage(ip:now:on:)`;
  `Create` form struct (`name: String?`); `visible(to:)` query (all for an
  admin, `userID == user.id` otherwise, newest first).
- `app/controllers/admin/ApiTokensController.swift` —
  `Admin.ApiTokensController` with `index`, `create`, `destroy`, and the
  `AdminApiTokenRow` value (token, owner name, as `AdminCommentRow` does
  for comments).
- `app/config/admin_api_tokens_routes.swift` — `extension Routes { static
  let adminApiTokens = Resources(in: admin, index:, create:, destroy:) }`.
  Its own file, per the concurrency constraint.
- `app/views/admin/api_tokens/index.html` — the page: header, the empty
  `token_reveal` placeholder, `<AdminApiTokenForm>`, `<AdminApiTokenList>`.
- `app/views/components/admin/api_token_form.html` — root
  `id="api_token_form"`: the create form (top-level `name` field,
  `required`, `context.csrfTokenField`) with its error list.
- `app/views/components/admin/api_token_list.html` — root
  `id="api_token_list"`: mobile cards and desktop table, or the empty
  state; props `rows`, `showOwner: Bool`, `now: Date`.
- `app/views/components/admin/token_revealed.html` — root
  `id="token_reveal"` with `data-turbo-temporary` and
  `data-controller="clipboard"`: the green box, the token in `<code>`, and
  the Copy button reading the token from a `data-clipboard-text-value`
  attribute.
- `app/javascript/controllers/clipboard_controller.js` — Stimulus
  controller: `static values = { text: String }`, `copy()` writes it to the
  clipboard. `index.js` eager-loads it; `importmap.swift` already pins the
  directory.
- `Tests/AppTests/ApiTokenModelTests.swift` — model suite.
- `Tests/AppTests/AdminApiTokensTests.swift` — request suite, with its own
  writer/sign-in helpers (private to the file).
- `Tests/AppTests/Support/ApiTokensTestDatabase.swift` — the suites'
  database `prose_swift_api_tokens_test`, with the in-process `db prepare`.
- `Tests/AppTests/Support/RecordingLog.swift` — a `LogHandler` that records
  every message and its metadata at `.trace`.

Edits to shared files (each kept minimal):

- `app/config/configure.swift` — append `ApiToken.self` to
  `app.cumulus.models` (one token at the end of the list).
- `app/config/routes.swift` — one line, `adminApiTokens`, at the end of the
  inner `Group(before: RequireAuthentication(), LoadAdminLayout())`.
- `app/views/components/admin_sidebar.html` — one inserted block (System
  heading and the API Tokens link); see Understanding, decision 5.
- `app/helpers/AdminIcon.swift` — `case key`, Rails `ICONS["key"]`
  (`app/helpers/admin_helper.rb:13`).
- `Tests/AppTests/SeedsTests.swift` — both `seeded:` strings gain
  `, api_tokens 0` at the end (the line lists every registered model).
- `bin/demo-m1` — `EXPECTED` gains `, api_tokens 0`.
- `README.md` — the quoted `seeded:` line near line 209 gains the same.
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-sidebar pin gains the
  System block and `sidebarLinksOnlyWhatIsPorted` gains
  `"/admin/api_tokens"`.
- `Tests/AppTests/ModelDeclarationTests.swift` — one `#expect` on
  `ApiToken.indexes` (or put it in `ApiTokenModelTests` to avoid the shared
  file; preferred).

cumulus (second PR):

- `docs/issues/m5/README.md` — tick `- [ ] #462 (35-port-api-tokens-admin)`
  and add a box for the gap issue filed in step 1.

## Order of Operations

0. **Sync.** `git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus pull
   --ff-only` on `master` (the path dependency). In the prose-swift
   worktree, `git fetch && git rebase origin/master`. Run `bin/check` once
   before changing anything, with MongoDB up, and note any failure that is
   already there (`TaxonomyControllerTests.swift:94` is a known
   intermittent one).
1. **File the gap** in `nwwatson/cumulus` as described under ADR Coverage.
   Record its number; step 9 and the PR bodies cite it. Do not wait on it
   for steps 2-8.
2. **Model.** Write `ApiToken.swift`.
   - `generate`: 32 bytes from `SystemRandomNumberGenerator`, `.hex`,
     prefixed with `prose_`; build the record with `digest(raw)` and
     `String(raw.prefix(12))`; `create(on:)` (validations run, so a blank
     name throws `ValidationFailed<ApiToken>` and nothing is written);
     return `(token, raw: raw)`.
   - `authenticate(raw:on:)`: trim; blank returns nil with no query;
     otherwise `active.where(\.tokenDigest == digest(raw)).first(on:)`.
     Never load candidates and compare in Swift.
   - `active` is `where(\.revokedAt == nil)`; an unset optional is absent
     from the document and `{revokedAt: null}` matches absent fields (the
     same spelling as `Subscriber.swift:94`).
   - `revoke` and `touchUsage` write only their own fields and `updatedAt`
     with `updateAll(.set …)`, as `Comment.moderate` does, so a concurrent
     `touchUsage` from the API (#463) and a revoke do not overwrite each
     other.
   - Register the model in `configure.swift`; update the four `seeded:`
     pins. Verify: `swift build`, `SeedsTests` pass.
3. **Model tests** (`ApiTokenModelTests`, `ApiTokensTestDatabase`). Verify
   they pass against Mongo.
4. **Routes and controller.** Add the routes file and the one line in
   `routes.swift`. Check `swift run App routes` prints exactly
   `GET /admin/api_tokens`, `POST /admin/api_tokens`,
   `DELETE /admin/api_tokens/:id` (plus the hidden `_method` twin). If
   `Resources` derives a different path segment from the controller's name,
   pass the name explicitly the way the neighbouring admin routes do.
   - `index`: `ApiToken.visible(to: Current.user.value)`; for an admin,
     load owners with two `$in` queries (users by `userID`, identities by
     `identityID`) and name each row by `identity?.name ?? user.email`
     (Rails `user.display_name`); a writer loads no owners.
   - `create`: as ADR 0070's sketch with decisions 2 and 4 above:
     `.invalid(render(AdminApiTokensIndex(… errors: failed.errors.fullMessages)))`
     on `ValidationFailed<ApiToken>`, else
     `.stream(.replace("token_reveal", …), .replace("api_token_list", …),
     .replace("api_token_form", …), orRedirect: Routes.adminApiTokens.path(),
     alert: "The token was created but could not be shown. Revoke it and
     create another.")`. `raw` is passed to `AdminTokenRevealed` and nowhere
     else: not to `req.flash`, not to a logger, not to an error.
   - `destroy`: admin `ApiToken.find(\.id, id, on:)`, otherwise
     `ApiToken.where(\.userID == user.id).find(\.id, id, on:)` (a miss
     throws the 404); `revoke`; `.redirect(to: …, notice: "API token
     revoked.")`.
5. **Templates and components.** Port the ERB class for class.
   - The index always renders `<div id="token_reveal"></div>` (empty), so
     the stream has a target and a reload shows nothing.
   - `AdminTokenRevealed`: the root keeps `id="token_reveal"` (a `replace`
     swaps the whole element, so the next create still finds the target)
     and carries `data-turbo-temporary`. No inline `onclick`.
   - Each token has two Revoke forms (card and table row); give them
     distinct ids, `revoke_api_token_<hex>_card` and
     `revoke_api_token_<hex>`, each `method="post"` with
     `_method=delete`, `context.csrfTokenField` and
     `data-turbo-confirm` on the button, as
     `app/views/admin/comments/index.html:58-61` writes its delete form.
   - Component props cannot be a `RoutePath` (pass `.description` if a path
     must cross a component boundary; a path used on a plain tag inside the
     component is fine).
   - Add `AdminIcon.key` and the sidebar block; update `AdminLayoutTests`.
6. **Stimulus controller.** `clipboard_controller.js`, small: prefer
   `navigator.clipboard.writeText`, and reuse nothing from
   `share_controller.js` (do not refactor it). Hand check for the PR body:
   run `cumulus dev` (command in prose-swift's `CLAUDE.md`), create a
   token, click Copy, paste; press Back and forward and confirm the box is
   gone; reload and confirm it is gone. If no browser is available, the PR
   body says so in those words and lists the three checks as not done.
7. **Request tests** (`AdminApiTokensTests`), everything in Test Strategy
   except the `no-store` assertion.
8. **Gate.** `swift format` the new files, then `bin/check` with MongoDB
   up. The change adds a lowercase `.js` file and new Swift basenames only;
   no Linux container probe is needed unless a file name differs by case
   from an existing one (check with `git ls-files | sort -f | uniq -di`).
9. **The blocked assertion.** When the gap issue from step 1 has merged to
   cumulus `master` (pull the main checkout again), add
   `#expect(response.headers[.cacheControl] == ["no-store"])` to the leak
   test, plus whatever app-side spelling that design requires, and rerun
   `bin/check`. If the owner waives the criterion instead, quote the
   waiver in the PR body and leave the assertion out.
10. **prose-swift PR.** Branch `issue-462-api-tokens` → `master`. The body
    states the `bin/check` result, the hand check from step 6, the reveal
    options weighed (ADR 0070 decision 11's rejected list, by reference),
    the divergences (422 for a blank name; three streams; no
    `generate_api_token!` forwarder), and the gap issue's number and state.
    It does **not** say the `no-store` criterion is met unless step 9 ran.
11. **cumulus PR.** A branch off `master` that ticks #462 in
    `docs/issues/m5/README.md`, adds the gap issue's box, links the
    prose-swift PR, and says `Closes #462`. Run cumulus's `bin/check` and
    state the result (docs-only change). **Open it only when every
    criterion is met or waived**; with the gap open and no waiver, the
    prose-swift PR can merge but #462 stays open and unticked, and the
    cumulus PR waits.

## Test Strategy

Swift Testing, real MongoDB, skipping cleanly with
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`, `.serialized`, one database for these
suites: `prose_swift_api_tokens_test` through
`SiteTestDatabase.withApp(database:dropping:)` dropping `User`, `Session`,
`Identity`, `SiteSetting`, `ApiToken`, then `configureServices`, a
`SiteSetting` insert, and the in-process `App db prepare` exactly as
`AdminPostsTestDatabase` runs it (the unique index must exist for the
duplicate test). If the two suites share the database, put both in one
`.serialized` parent or give the model suite its own name
(`prose_swift_api_token_model_test`); suites run in parallel.

`ApiTokenModelTests`:

- `declaresFieldsAndIndexes`: `ApiToken.indexes`
  descriptions are `{ tokenDigest: 1 } unique` and `{ userID: 1 }`; after
  `db prepare`, inserting a second document with the same `tokenDigest`
  fails with a duplicate-key error (the index is real, not only declared).
- `generatedTokenFormat`: raw matches `^prose_[0-9a-f]{64}$`;
  `tokenDigest` equals an independently computed SHA-256 hex of the whole
  raw string (compute it in the test with `SHA256`, and also pin one fixed
  vector: the digest of a literal string against a literal hex value, so a
  wrong encoding cannot pass by agreeing with itself);
  `tokenPrefix == String(raw.prefix(12))`; two calls give different
  tokens.
- `rawTokenIsNotStored`: after `generate`, every stored `ApiToken`,
  JSON-encoded, does not contain the raw value or its 64 hex characters.
- `authenticate`: finds the active token; nil for `""`, whitespace, an
  unknown `prose_…` value, and a revoked token's raw value; a token of
  another user is found by its own raw value only.
- `blankNameIsRefused`: `generate` with `""` and `"  "` throws
  `ValidationFailed<ApiToken>` with "Name can't be blank" and the
  collection stays empty.
- `revokeKeepsTheRow`: `revokedAt` set, the document still exists,
  `active` no longer returns it.
- `touchUsageRecordsTimeAndIP`: both fields set; a `revoke` between load
  and `touchUsage` is not undone (the field-wise write).

`AdminApiTokensTests` (requests through the real routes with
`TestBrowser`; the file has private helpers to make a `.writer` user and to
sign a browser in as a given email, since `AdminBrowser.makeUser` and
`signIn` are fixed to one admin and are shared with other suites; do not
change them):

- `createStreamsTheTokenOnce` (the leak test). Replace `app.logger` with a
  `Logger` on `RecordingLog` at `.trace` before any request. POST
  `/admin/api_tokens` with `browser.turboStreamHeaders` and `name=CI`
  through `app.testing().test` directly (`AdminBrowser.Answer` drops most
  headers). Assert: 200; raw `Content-Type` header is the turbo-stream
  type; `RenderedTurboStreams` gives three `replace` streams targeting
  `token_reveal`, `api_token_list`, `api_token_form`; the reveal's HTML
  holds exactly one `prose_[0-9a-f]{64}` value in the `<code>` and the same
  value in the data attribute, has `data-turbo-temporary`, and contains no
  `onclick`. Take `raw` from it, then assert `raw` is absent from: every
  header name and value of that response (so `Set-Cookie` and `Location`
  are covered without naming them), every recorded log message and
  metadata value, every stored `ApiToken` JSON-encoded, and every stored
  `Session`. Assert no `flash` cookie was set by that response. The
  `Cache-Control: no-store` assertion joins here in step 9.
- `reloadDoesNotShowTheToken`: after the create above, GET
  `/admin/api_tokens`: the body has the prefix followed by `...`, no
  `prose_[0-9a-f]{64}` match, and an empty `token_reveal` element.
- `createWithoutTurboRedirectsWithoutTheToken`: the same POST with
  `browser.headers`: 303 to `/admin/api_tokens`; no `prose_[0-9a-f]{64}`
  in any header or the body; the `flash` cookie's decoded payload holds the
  alert text and no such match; one token exists; the next GET shows the
  alert and no full token.
- `blankNameIs422`: `name=` and `name=%20%20`, with stream headers and
  without: 422, the page shows "Name can't be blank", the count stays 0,
  no stream content type.
- `adminSeesEveryTokenWithOwners`: an admin and a writer each have a
  token; the admin's page lists both names, the "Owner" column head and
  both owners' display names, newest first.
- `writerSeesOnlyTheirOwn`: the writer's page lists only theirs and has no
  "Owner" head and neither display name in the list.
- `rowsShowStatusAndRevoke`: an active row has the "Active" badge and both
  Revoke forms (`RenderedForm` by id, `_method == "delete"`, the confirm
  text); a revoked row has "Revoked" and no form; "Never" for an unused
  token and "… ago" for a used one.
- `writerCannotRevokeAnothers`: DELETE (POST with `_method=delete`) on the
  admin's token as the writer is 404 and `revokedAt` stays nil.
- `adminRevokesAny` and `ownerRevokesOwn`: 303 with the notice,
  `revokedAt` set, the document still there.
- `writesRequireTheFormToken`: create and revoke sent with
  `AdminBrowser.cookiesOnly(browser)` (no `X-CSRF-Token`, no field) are
  refused with the form-token 422 and change nothing.
- `signedOutIsRedirected`: GET and POST without a session never reach the
  action (the group's `RequireAuthentication`).

Existing tests that change, none of them a regression: the two `seeded:`
strings in `SeedsTests` and `bin/demo-m1`'s `EXPECTED` (a new registered
model adds `api_tokens 0`), and `AdminLayoutTests`' sidebar pins (a new
link). No golden files: no template-compiler behaviour changes. Generators
are untouched, so no generate-then-build run. A view test that renders the
index or the list outside a request goes through `AdminScope.run`, because
reading an unset `Current` value ends the whole test process.

Manual, stated in the PR body: the Copy button and the Back/reload checks
from step 6.

## Non-Goals

- **No `Cache-Control` workaround**: no path-matching Vapor middleware, no
  `PostRoute`, no `formToken: .skip`, no change to cumulus's `FormOutcome`
  inside this issue. The gap is its own cumulus issue.
- **No bearer authentication**: no `RequireAPIToken` filter, no `/api`
  routes, no `RateLimit` (all #463). `authenticate` and `touchUsage` are
  written and tested but called by nothing yet.
- No token scopes, expiry or hard delete. No un-revoke.
- No server-side reveal record, no encrypted flash, no encrypted field for
  the token (ADR 0070 decision 11 rejected the first two; the digest is the
  stored form).
- No `SecureToken.hex` added to cumulus, and no shared digest helper pulled
  out of `Subscriber+Authentication.swift`; a later issue can unify them.
- No other System links (Profile, Settings, Navigation, Passkeys, Webhooks,
  Exports) and no mobile sidebar (#251/#451).
- No changes to `AdminBrowser`, `AdminTestDatabase` or other shared test
  support beyond the two new files.
- No Spanish strings, no i18n layer.
- No user deletion and so no cascade to tokens.
- No seed tokens in `app/seeds/` (a seeded raw token would be a stored
  secret).
- No edits to ADR 0070 or ADR 0063 (accepted ADRs are not edited; the gap
  issue decides whether 0063 gets a pointer note).

## Risks

- **The gap decides when #462 can close.** If its design needs
  `/design-api`, the port's code can merge well before the issue closes.
  Keep the prose-swift PR honest about that.
- **Parallel sessions** (#483, #445, #454, #475, #476, #388) edit the same
  shared lines: the `app.cumulus.models` list, the `seeded:` strings in
  three files, the admin group in `routes.swift`, the sidebar and
  `AdminLayoutTests`. Expect rebase conflicts there; each is a one-token or
  one-line resolution (append, keep both). #476 retires the importer and
  may rewrite `SeedsTests`' drop lists and `ImportIntegrationTests`; rebase
  before the final `bin/check`.
- **The log test proves less than "no log line anywhere".** It sees what
  goes through `app.logger` and request loggers. MongoKitten's own logger
  is not captured; the raw value is never handed to the driver (only the
  digest is), which `rawTokenIsNotStored` covers. Say this in the PR.
- **`Set-Cookie` on the stream answer.** Filters still run on the POST and
  may set unrelated cookies; the test searches values for the raw token and
  for a `flash` cookie rather than pinning the cookie list.
- **Turbo behaviour is read, not run**: that a `replace` of `token_reveal`
  keeps the id, that `data-turbo-temporary` drops the box from the snapshot
  cache, and that the 422 page renders (it carries the layout's tracked
  assets, so Turbo should not reload). Only the hand check confirms them.
- **`Resources` path naming** for `ApiTokensController` (`api_tokens`) is
  assumed from the neighbouring admin routes; step 4 checks it.
- **`ObjectID` as a stored dictionary key** triggers cumulus#362's import
  diagnostic; the row value (`AdminApiTokenRow`) avoids passing
  `[ObjectID: X]` into a template.
- **Tailwind**: all class strings stay in `.html` files and are copied from
  the ERB; no v4 binary runs locally, so new classes are proven only by the
  Docker image build (`bin/demo-m1`), which is not part of `bin/check`.

## Complexity Assessment

medium — one small model, one three-action controller, one page and a
ten-line Stimulus controller on APIs that all exist and already have
callers in prose-swift; the weight is in the leak test and the shared-file
conflicts, and the one hard part (`no-store`) is a framework gap that is
out of this issue's hands. The `complexity:high` label predates ADR 0070
settling the reveal mechanism.

## Amendment 1 (2026-12-16): the reveal target must survive Turbo's cache

The review of nwwatson/prose-swift#38 found that `data-turbo-temporary` on the element with `id="token_reveal"` lets Turbo remove the stream's target before caching the page. After a Back navigation, the next create's `.replace("token_reveal", …)` finds nothing, so the token is created but never shown. The reviewer reproduced this with vendored Turbo 8.0.23. The owner approved fixing it in the same PR.

Changes:
- `app/views/components/admin/token_revealed.html`: the root is a plain `<div id="token_reveal">`. The inner box carries `data-turbo-temporary`, `data-controller="clipboard"` and `data-clipboard-text-value`. The stream still replaces `token_reveal`, and the index's empty `<div id="token_reveal"></div>` is unchanged.
- `Tests/AppTests/AdminApiTokensTests.swift`: assert that the `token_reveal` root in the streamed template does not carry `data-turbo-temporary`, and that the element carrying it is inside the root and holds the token and the Copy controller.
- Then a browser check against a locally served app: Copy then paste, Back then Forward, reload, and a second create after Back that must show its token. Record the results in the PR.

cumulus records the corrected markup as a dated amendment note at the end of ADR 0070 (in nwwatson/cumulus#493), with a note on #469.
