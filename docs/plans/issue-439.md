# Issue #439: Core: JSON responses, JSON bodies, bearer-token auth and rate limiting (per the ADR from draft 02)

Planned against `origin/master` 9969ab1 (2026-12-16). ADR 0070 is the
design; where it and the issue body disagree, the ADR wins (the issue's own
"Changes from the accepted M5 ADRs" section says so).

## Understanding

Build ADR 0070 decisions 1-4, 6, 8, 10 and 12 in the framework, plus the
fixture, the conventions skill and the auth generator's one-line move to
`req.clientIP`. Nothing here is a port: bearer auth, the token model and the
digest lookup are **app code** (decision 5), so the "bearer" criteria are
met by a token filter written in the fixture app the way prose-swift will
write it, and tested there.

What ships:

1. `JSONResponse<Body>` and `WriteResponse` (decisions 1, 2). The six
   write-action builders take `-> any WriteResponse` instead of
   `-> FormOutcome`.
2. `req.json(_:)`, `JSONBodyError`, `Patch<Value>` and its
   `KeyedDecodingContainer` overload (decision 3).
3. `Group(errors: .json)`, `ErrorFormat`, `JSONErrorBody`, the wrapper and
   the `package` error-message protocol (decision 4).
4. `TrustedProxies`, `app.cumulus.trustedProxies`, `req.clientIP`
   (decision 6, second half), in CumulusCore.
5. `RateLimit(n, per:, name:)` in CumulusData on `cumulus_rate_limits`,
   with a `package` TTL option on `Index` (decision 6).
6. `.acceptingBody(upTo:)`, bodies collected after the filters, bootable
   only under `formToken: .skip` (decision 10).
7. `TestBrowser.jsonHeaders` (decisions 8, 12).
8. One bearer-protected JSON group in CumulusFixtures, limit 3.
9. `Sources/cumulus/AuthTemplate/app/models/Session.swift:40` reads
   `req.clientIP`.

### Issue criteria mapped to ADR 0070

| Issue criterion | How it is met |
|---|---|
| JSON answer, typed value, explicit status, `application/json; charset=utf-8`, Prose's key and date formats (`jsonAnswerMatchesProseFormat`) | `JSONResponse` with Vapor's global JSON encoder. Keys are the body's `CodingKeys`, so the test's body type spells `byte_size`, `content_type` and a `Date` as `published_at` (`api/v1/assets_controller.rb:15`, `Time#iso8601`). |
| `req.json(T.self)`: 415, 400 malformed, 400 naming a missing key (`jsonBodyErrors`) | `JSONBodyError`, fixed messages. |
| Partial update tells absent from `null` (`absentKeyLeavesFieldUntouched`) | `Patch<Value>`; the test's body type lives in the fixture module, so it is also the cross-module check. |
| Every thrown error in a JSON-error group is `{"error": …}` whatever `Accept` says; 500 generic (`apiErrorsAreJSON`) | `Group(errors: .json)` wrapper, the decision 4 table. |
| Bearer auth accepts only the header; 401 messages; no `?access_token=`; session cookie alone is 401 (`bearerAuthCases`) | **App code.** The fixture's `RequireAPIToken` filter reads `req.headers.bearerAuthorization`; the tests are in `CumulusFixturesTests`. No framework type. |
| "Skipping the form token only on a bearer group" | **Replaced** (decision 5): "no filter under `.skip` authenticates from a cookie", pinned per app group by `sessionCookieAloneIs401` on the fixture. Not enforceable by the framework. |
| Digest lookup; token and header never logged (`bearerTokenNeverLogged`) | Digest lookup is the fixture filter's (app code). The framework half: the JSON wrapper logs method and path only. |
| Identity available through a `RequestLocal` | Already true: the fixture filter sets `Current.apiTokenName`. No framework change. |
| `RateLimit(n, per:)` | Spelled `RateLimit(n, per:, name:)` with a `Duration`; `.minute` in the issue sketch does not exist. |
| Client IP from `X-Forwarded-For` only behind a trusted proxy | `TrustedProxies` and `req.clientIP`. |
| `TestBrowser` can send JSON with a bearer token and decode an answer | `TestBrowser.jsonHeaders` only; the bearer header is Vapor's `headers.bearerAuthorization` setter and decoding is `res.content.decode` (decision 12). |
| `///` docs with Rails analogues; skill gains "JSON APIs" | As written. |

### Mismatches between the issue body and the source

- The issue's sketch (`BearerAuthenticator`, `Namespace(…, filters:, formToken:, errors:)`, `RateLimit(60, per: .minute)`, `.unprocessable(errors:)`) does not compile and is not built. `Namespace` takes no filters; the group is `Group(before:formToken:errors:)`.
- `Forms/Request+Form.swift:51` is now `:74-78` after #436; `ErrorPages.swift:101-104` is still right.
- The issue is `area:core`, `kind:feature`, so no Prose file must be read to plan it; ADR 0070 "What Prose actually does" is the survey. One fact re-checked: `api/v1/assets_controller.rb:15` renders `content_type` and `byte_size`.

### ADR 0076

ADR 0076 (date-bucketed and distinct counts, #480) contributes **nothing**
to this issue. It adds two aggregation terminals to `Query`; nothing here
counts by day or month, and the rate limiter's window index is
`floor(now / period)` computed in Swift, not `$dateTrunc`. The ledger rows
that read "#439 (ADR 0070/0076)" (drafts 17, 19, 25) carry 0076 from a
batch edit; do not cite 0076 in code or docs for this work. The only rule
the two share is ADR 0013 §12, which 0076 restates: no driver type in
public API. `RateLimit`'s public surface is `Int`, `Duration`, `String`.

## Milestone

M5 (PRD §5, "the long tail"), wave 2 of `docs/issues/m5/README.md`. The
Prose needs that pull it: the REST API (#463, `api/v1/base_controller.rb`),
MCP (#464), the ActivityPub inbox's 300 a minute (#473), and the browser
JSON endpoints of #444, #446, #452, #465, #471 and #472. All are blocked by
this issue in the ledger.

## ADR Coverage

**ADR 0070 (accepted 2026-12-15) covers every app-facing type.** Do not
edit it; ADR 0079 and 0069 are also untouched.

ADR 0070 names six things without spelling them. Each needs the owner's
yes at the plan gate, and is then recorded in a new short ADR, **0081
"JSON API spellings" (extends 0070)**, on the ADR 0079 precedent. 0081 was
free on every local and remote ref on 2026-12-16; re-check before writing
(`git for-each-ref` + `git ls-tree … docs/adr/`, `gh pr list --state open`).
If the owner rejects any proposal, the pipeline stops for that item only;
steps 1-9 below do not depend on gaps 1-4.

| # | Gap | Proposal |
|---|---|---|
| 1 | The `RouteEntry` field for `acceptingBody`. 0070 says "shares its limit field"; 0079 decision 2 (later) says "#439 decides". | A separate `public let bodyLimit: Int?`, printed `body: 16mb` after `formToken: .skip`. Sharing `uploadLimit` would print `uploads: 16mb` on a route that refuses multipart. |
| 2 | The `RouteEntry` field and `cumulus routes` mark for `errors: .json`. | `public let errorFormat: ErrorFormat?`, printed `errors: .json` (as the source spells it, the ADR 0033 decision 7 rule), after `formToken: .skip` and before `body:`/`uploads:`. |
| 3 | The boot refusals around `acceptingBody`. 0070 says "refused with a `RouteError`". | Two cases: `RouteError.bodyChecksFormToken(path:file:line:)` (outside `.skip`) and `RouteError.bodyAndUploads(path:file:line:)` (both modifiers on one value). |
| 4 | `_method` on an `acceptingBody` route. `MethodOverride` reads the body before the filters; the body is not collected yet. | `_method` is never read there: a `Resources`/`Resource` with `acceptingBody` binds `create` to POST directly and registers no hidden `_method` POST. Such routes serve API clients, which send real PATCH and DELETE. |
| 5 | `TrustedProxiesError`'s cases. | `public enum TrustedProxiesError: Error, Equatable, Sendable, CustomStringConvertible { case invalid(entry: String) }`. |
| 6 | A thrown error with status below 400 (a thrown redirect) inside an `errors: .json` group. | Rethrown untouched, as ADR 0039 leaves it. |

`acceptingBody` goes on the four values ADR 0079 decision 3 names
(`Resources`, `Resource`, `PostRoute`, `Member`), on POST, PATCH and PUT
only.

One note the implementer proposes in the PR body, not as an ADR edit: ADR
0070 decision 6 says the TTL option is `package` and that
`cumulus_rate_limits` is "registered with `registerFrameworkModel` as
`cumulus_jobs` is". There is no `configure` call for a rate limit, so this
plan registers it when a table containing a `RateLimit` is passed to
`routes(_:)` (step 7). That is internal (`package`), needs no ADR, and goes
in 0081's Consequences as one line.

## Files to Touch

New, CumulusCore:
- `Sources/CumulusCore/JSON/JSONResponse.swift` — `WriteResponse`, `JSONResponse<Body>`, `.ok`, `.created`, `.status(_:_:)`, `.noContent`; `extension FormOutcome: WriteResponse`.
- `Sources/CumulusCore/JSON/Request+JSON.swift` — `req.json(_:)`, `JSONBodyError`, internal `hasJSONBody`.
- `Sources/CumulusCore/JSON/Patch.swift` — `Patch<Value>`, `apply(to:)`, the public `KeyedDecodingContainer.decode(_: Patch<V>.Type, forKey:)`.
- `Sources/CumulusCore/JSON/JSONErrors.swift` — `ErrorFormat`, `JSONErrorBody`, `package protocol JSONErrorDescribing` (status, message), `JSONErrors.wrapping(_:)`.
- `Sources/CumulusCore/ClientIP/TrustedProxies.swift` — `TrustedProxies`, `TrustedProxiesError`, `app.cumulus.trustedProxies`, the pure resolver.
- `Sources/CumulusCore/ClientIP/Request+ClientIP.swift` — `req.clientIP`.
- `Sources/CumulusCore/Routing/DeferredBody.swift` — the collect-after-filters step and its limit checks.

Changed, CumulusCore:
- `Routing/Resources.swift`, `Resource.swift`, `NestedResources.swift`, `NestedResource.swift`, `Member.swift`, `NestedMember.swift` — write parameters become `-> any WriteResponse`; docs. `Resources`, `Resource`, `Member` also gain `acceptingBody(upTo:)`.
- `Routing/PostRoute.swift` — `acceptingBody(upTo:)`.
- `Routing/Group.swift` — `errors: ErrorFormat? = nil`; marks collected routes; docs.
- `Routing/RouteDefinition.swift` — `PendingRoute.errorFormat`, `PendingRoute.bodyLimit`.
- `Routing/RouteEntry.swift` — `errorFormat`, `bodyLimit`, both hashed.
- `Routing/RouteError.swift` — the two cases of gap 3 and their descriptions.
- `Routing/Cumulus+Routes.swift` — validation for gap 3; `.stream` registration for a `bodyLimit` route; JSON wrapper outermost; `RouteHandler`'s filter runners take an optional deferred limit; the boot hook of step 7; doc comment.
- `Routing/RouteTableCommand.swift` — the two marks; help text.
- `Routing/BeforeFilter.swift` — `package protocol RouteBootHook` (step 7), and a doc line that a filter on an `acceptingBody` route sees no body.
- `Forms/Request+Form.swift` — only if `hasJSONBody` is placed beside `hasURLEncodedForm` (same hand comparison); otherwise untouched.
- `Cumulus.swift` — add `app.cumulus.trustedProxies` to the namespace's doc list.

CumulusData:
- `Sources/CumulusData/RateLimit.swift` (new) — the filter, the `package` `now:` initializer, the `package` reset helper for tests.
- `Sources/CumulusData/RateLimitWindow.swift` (new) — `package @Model("cumulus_rate_limits")`, declares the TTL index only.
- `Index.swift` — `package` TTL option; `specification` carries it; `description`.
- `IndexPlan.swift` — `IndexSpecification.expireAfterSeconds`, `LiveIndex.expireAfterSeconds`, `matches`, the declared `definition`.
- `IndexPreparer.swift` — send `expireAfterSeconds` on create (never on a proof index); read it from `listIndexes`.
- `ModelNotFound.swift`, `ValidationFailed.swift` — conform to `JSONErrorDescribing`.

CumulusTesting, fixture, CLI:
- `Sources/CumulusTesting/TestBrowser.swift` — `jsonHeaders`; type doc example.
- `Sources/CumulusFixtures/Models/ApiToken.swift`, `Filters/RequireAPIToken.swift`, `Controllers/ApiNotesController.swift` (new); `Routes.swift`, `Current.swift`, `CumulusFixtures.swift` (register `ApiToken`), `README.md` (inventory).
- `Sources/cumulus/AuthTemplate/app/models/Session.swift:40` — `req.clientIP`.

Tests:
- New in `Tests/CumulusCoreTests/`: `JSONResponseTests.swift`, `JSONBodyTests.swift`, `PatchTests.swift`, `JSONErrorGroupTests.swift`, `ClientIPTests.swift`, `AcceptingBodyTests.swift`.
- Changed: `RouteTableCommandTests.swift` (the `RouteEntry(` at :106 and new marks), `RouteErrorTests.swift`, `TestBrowserTests.swift`.
- New in `Tests/CumulusDataTests/`: `RateLimitIntegrationTests.swift`, `CompileFail/routes-write-action-accepts-json.swift` (positive), and cases in `IndexTests.swift`, `IndexPlanTests.swift`, `LiveIndexTests.swift`, `IndexIntegrationTests.swift`.
- Changed: `Tests/CumulusDataTests/CompileFailTests.swift:169,180` (see Test Strategy).
- New in `Tests/CumulusFixturesTests/`: `ApiNotesRequestTests.swift`. Changed: `FixtureAppTests.swift` (route table pin, :86-120).

Docs:
- `docs/adr/0081-json-api-spellings.md` (new), `docs/adr/README.md` (index line).
- `.claude/skills/cumulus-conventions/SKILL.md` — "### JSON APIs (ADR 0070)" under "Controllers and routing"; the `Index` paragraph is not changed (the TTL option is `package`).
- `docs/issues/m5/README.md:455` — the tick (below).
- `docs/plans/issue-439.md` — this file.

## Order of Operations

Step 0. Rebase on `origin/master`. Re-check that 0081 is free. Read ADR 0070
whole; it is the specification for every message string and table below.

1. **`JSONResponse` and `WriteResponse`.** `WriteResponse:
   AsyncResponseEncodable, Sendable`, doc says app code never conforms.
   `JSONResponse` stores `status`, `headers` and an optional body; encodes
   with `response.content.encode(body, as: .json)` as
   `FormOutcome.encoder` does (`FormOutcome.swift:123-131`); `noContent` is
   204 with no body and no `Content-Type`. Verify that a static
   `status(_:_:)` beside the instance `status` property compiles; ADR 0070
   says the shape was probed on 6.4.4 only.
   *Verify:* `JSONResponseTests` pass.
2. **Widen the six builders** to `-> any WriteResponse`. Do not touch any
   `some` parameter (the Swift 6.2.4 hang, #194: converting `-> some P` to
   `-> any P`). If `Optional.map { RouteHandler.bind($0, to:) }` no longer
   converts, add `bind` overloads taking `any WriteResponse` rather than
   changing the existing ones.
   *Verify:* the whole test tree still compiles; the two compile-fail pins
   updated (Test Strategy); `writeActionsAcceptJSONResponse`.
3. **`req.json`, `JSONBodyError`, `Patch`.** Content type by the hand
   comparison `hasURLEncodedForm` uses. Decode with
   `ContentConfiguration.global.requireDecoder(for: .json)`. Map
   `DecodingError`: `keyNotFound` → `.missing(key:)` with
   `context.codingPath + [key]`; `valueNotFound`/`typeMismatch`/
   `dataCorrupted` with a non-empty path → `.invalid(key:)`; an empty path,
   an empty body or anything else → `.unreadable`. A path element with an
   `intValue` prints the number. Never pass on the underlying description.
   `Patch.init(from:)` decodes `Value`; the keyed overload answers
   `.unchanged` when `!contains(key)`.
   *Verify:* `JSONBodyTests`, `PatchTests`.
4. **`Group(errors:)` and the wrapper.** `Group.collect` sets
   `errorFormat` on the routes it collected, like `formToken` (no way
   back). In `routes(_:)` wrap the closure passed to `application.on`
   **outermost**: outside `FormToken.guarding`, `UploadBody.reading` and
   the deferred body, so their thrown 413/400 are JSON too. The form-token
   422 is a returned response and is not changed. The wrapper: catch;
   below 400 rethrow (gap 6); map by the decision 4 table
   (`JSONErrorDescribing` first, then `JSONBodyError`/`FormError`, then
   `DecodingError`, then `AbortError`, else 500 "Internal server error" in
   every environment); keep the error's headers; log the error with method
   and `req.url.path` only, never a header or the query string.
   `ValidationFailed` joins `fullMessages` as Rails' `to_sentence` ("A",
   "A and B", "A, B, and C"); `ModelNotFound<Post>` is "Post not found".
   *Verify:* `JSONErrorGroupTests`.
5. **`TrustedProxies` and `req.clientIP`.** A pure function
   `(peer: String?, forwardedFor: [String], trusted:) -> String?` holds the
   decision 6 rule; `req.clientIP` calls it with
   `remoteAddress?.ipAddress` and every `X-Forwarded-For` line. Validate
   addresses through NIO's `SocketAddress(ipAddress:port:)` as the ADR
   says; get bytes for the CIDR mask with `inet_pton` into a `[UInt8]`, not
   by reading `in6_addr`'s fields, whose names differ between Darwin and
   Glibc. Normalise `::ffff:a.b.c.d` before matching.
   *Verify:* `ClientIPTests`.
6. **TTL on `Index`.** `package static func expiring(_ key:
   PartialKeyPath<M>, afterSeconds: Int) -> Index<M>` (name is internal;
   keep it `package`). `IndexSpecification.expireAfterSeconds: Int?` is
   sent on create and printed as ` expires after 0s`. `LiveIndex` gains the
   decoded value but **keeps `"expireAfterSeconds"` in `options`**, so every
   existing `with expireAfterSeconds` pin stays; `matches` ignores that one
   option name when the declared value equals the live value.
   *Verify:* index unit tests; `rateLimitTTLIndexPrepared`.
7. **`RateLimit`.** `init(_:per:name:)` preconditions a positive limit and
   period and a non-empty name. `before`: key
   `"<name>:<clientIP ?? "unknown">:<window index>"`; one
   `findOneAndUpsert(where: ["_id": key], replacement: ["$inc": ["count":
   1], "$setOnInsert": ["expiresAt": windowEnd]], returnValue: .modified)`;
   read `count` from `reply.value`; over the limit throw
   `Abort(.tooManyRequests, headers: ["Retry-After": …])` (whole seconds,
   rounded up, at least 1). Annotate every nested literal `as Document`, as
   `JobStore.claim` does (`CumulusQueue/JobStore.swift:73-84`): Swift 6.2
   types some of these literals differently from 6.4. Retry once on a
   duplicate key (code 11000) whatever the server does. Registration:
   `RouteBootHook` (a `package` protocol in CumulusCore with
   `func registered(on: Application)`); `routes(_:)` calls it for each
   distinct filter after validation; `RateLimit` conforms and calls
   `registerFrameworkModel(RateLimitWindow.self)`. `RateLimitWindow`
   declares `id: ObjectID` only because `Model` requires it; stored `_id`s
   are strings and the type is never decoded. Say so in its doc comment.
   *Verify:* `RateLimitIntegrationTests`.
8. **`acceptingBody(upTo:)`.** The modifier sets `bodyLimit` on POST, PATCH
   and PUT routes. `RouteValidation` throws the gap 3 cases.
   `routes(_:)` registers such a route with `body: .stream`. The filter
   runners in `RouteHandler` take `deferredBody: Int?`: after the filter
   loop, inside the same `RequestScope`, a `Content-Length` over the limit
   is a 413; otherwise `req.body.collect(max: limit + 1)`; then a collected
   buffer over the limit is a 413 too (`collect` returns an
   already-collected body unchecked, and the in-memory tester always hands
   one). `Resources`/`Resource` skip `MethodOverride` when `bodyLimit` is
   set (gap 4).
   *Verify:* `AcceptingBodyTests`.
9. **`RouteEntry`, `cumulus routes`.** Fields and marks of gaps 1 and 2.
10. **`TestBrowser.jsonHeaders`.**
11. **Fixture.** `ApiToken` (`name`, `tokenDigest` unique, `revokedAt`),
    `digest(_:)` with `SHA256` through `import Vapor`; `RequireAPIToken`
    exactly as ADR 0070's sample, setting `Current.apiTokenName`;
    `ApiNotesController` with `create` (201), `update` (a `NotePatch` of
    `Patch` fields) on `Note`; routes
    `Group(before: RateLimit(3, per: .seconds(60), name: "fixture_api"),
    RequireAPIToken(), formToken: .skip, errors: .json)` under
    `Namespace("api")`. README inventory names the subsystem and #439.
12. **Generator.** `Session.swift:40` → `ipAddress: req.clientIP`. Run
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
13. **Docs.** ADR 0081 and its README line; the skill's "JSON APIs"
    section (when to use `JSONResponse` vs the `json:` twin, `req.json` vs
    `req.form`, `Patch`, `errors: .json`, bearer auth as app code and the
    no-cookie rule under `.skip`, `RateLimit` before the auth filter,
    `trustedProxies`, `acceptingBody`).
14. **Linux.** In a `swift:6.2-noble` container on its own filesystem,
    with a timeout: build the whole test tree (the #194 hang shows as a
    `swift-frontend` that never ends) and run `PatchTests`,
    `JSONBodyTests`, `ClientIPTests` and the fixture's
    `absentKeyLeavesFieldUntouched`. State the result in the PR body.
15. **Gate and ledger.** `bin/check` through
    `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> …`
    with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_439`.
    Then the ledger, in the same PR:
    - `docs/issues/m5/README.md:455` becomes
      `- [x] #439 (12-core-json-and-bearer-auth) — ADR 0070 built; spellings in ADR 0081`.
      A single-line edit; other PRs edit this file, expect a rebase.
    - Add a box under it for the prose-swift follow-up (file the issue
      first): `Session.init` at `prose-swift/app/models/Session.swift:40`
      moves to `req.clientIP`. It cannot land before this PR merges.
    - #477's `TRUSTED_PROXIES` check is already #477's; no box.

## Test Strategy

Swift Testing throughout. Names are ADR 0070's.

**`JSONResponseTests`** (CumulusCore, no Mongo): `jsonAnswerMatchesProseFormat`
(200, 201, 404, 422 each with `application/json; charset=utf-8`; body keys
`byte_size`, `content_type`; a `Date` as `2026-12-16T10:30:00Z`, no
fraction; a mutated header survives), `noContentHasNoBody` (204, empty, no
`Content-Type`).

**`JSONBodyTests`**: `jsonBodyErrors`, parameterised: 415 for
URL-encoded, no content type, `*/*` and `application/*`; `charset` and
upper case accepted; 400 malformed; 400 empty; missing key named with its
JSON name (`published_at`) and a nested path (`credential.response.signature`);
`null` for a non-optional is `invalid`; a bad enum value's text is not in
the answer; unknown keys ignored; `\r\n` kept.

**`PatchTests`**: the three probes of decision 3 (`{}`, a value, `null`)
for `Patch<String>` and `Patch<String?>`; `apply(to:)`.

**`JSONErrorGroupTests`**: `apiErrorsAreJSON`, each row of the decision 4
table with `Accept` absent, `*/*` and `text/html`, the 500 in development
showing nothing of the error, `Retry-After` kept, the param-parse 404 and
a filter's throw included; `jsonErrorsOnlyInsideTheGroup` (the same throw
outside the group is the HTML page; an unmatched URL stays HTML);
`browserJSONNeedsFormToken` (a token-checked JSON route without the token
is the fixed 422 page); `bearerTokenNeverLogged` with `CapturingLogHandler`
(`AssetsTests.swift:34`) on a success, a 401 and a 500. `ModelNotFound`
and `ValidationFailed` rows need CumulusData, so those two rows live in
`CumulusFixturesTests`.

**`ClientIPTests`**: `clientIPIgnoresForwardedForByDefault`,
`clientIPTrustsOnlyConfiguredProxies`, `rightmostUntrustedHopWins`,
`ipv4MappedIPv6Normalised` on the pure function; an unparsable entry stops
the walk; a bad `TrustedProxies` list throws. One
`.running(port: 0)` test for `req.clientIP` itself: the in-memory tester
has no peer.

**`AcceptingBodyTests`**: `acceptingBodyNeedsSkip`, the both-modifiers
refusal, and `acceptingBodyCollectsAfterFilters` on
`.running(port: 0)` (one running tester per test): a 401 answered with the
body unread and the next request on a new connection working (named
check); an authorised body over 1 MiB and under the limit decodes; limit
plus one byte is 413; exactly the limit passes (the `>= max` named check).
The in-memory tester enforces no limit, so a limit test there is vacuous.

**`RateLimitIntegrationTests`** (CumulusData, real Mongo, skips when
absent): `rateLimitWindow` (request n+1 is 429; a clock moved past the
window starts from zero, through the `package` `now:` initializer),
`rateLimitRetryAfter`, `rateLimitSharedAcrossProcesses` (two `Application`s
on one database), `rateLimitConcurrentFirstHits` (many concurrent first
requests: no error, exact count; this also settles the duplicate-key named
check), `rateLimitTTLIndexPrepared` (in-process `db prepare` lists
`expiresAt_1` with `expireAfterSeconds: 0`, and a second run reports
nothing to do), `spoofedForwardedForIgnored` (two different headers, one
bucket). The first passing run is the `findOneAndUpsert` named check: the
stored document must have `count` and `expiresAt`, not a literal `$inc`
key. Each test uses its own UUID `name`, so suites sharing the database
never collide and nothing drops the collection.

**`ApiNotesRequestTests`** (fixture, Mongo, `.serialized`): the suite
clears `fixture_api:` windows before each test because the limit is 3.
`bearerAuthCases` (missing, `Basic`, malformed, unknown, revoked,
`?access_token=`, with Prose's two messages), `sessionCookieAloneIs401`,
`revokedTokenWritesNothing`, `rateLimitCountsBeforeAuth` (four requests
with no token: 401, 401, 401, 429), `absentKeyLeavesFieldUntouched`
(cross-module `Patch`), a created note answering 201 and decoding, and the
`ModelNotFound`/`ValidationFailed` rows.

**Compile-fail** (`Tests/CumulusDataTests/CompileFail`): a positive fixture
that a `create` returning `JSONResponse` compiles
(`writeActionsAcceptJSONResponse`).

**Existing tests that change, and why that is not a regression:**
- `CompileFailTests.swift:169,180` pin `"async throws -> FormOutcome'"`.
  The expected type is now `any WriteResponse`, so the second needle
  becomes the new spelling. The rule they pin (a page does not compile) is
  unchanged; read the exact wording from swiftc on 6.4 and 6.2.
- `FixtureAppTests.theRouteTableIsTheFixturesNineRoutes` gains the API
  rows and the two new columns.
- `RouteTableCommandTests.swift:106` builds a `RouteEntry` and must pass
  the new fields.
- No existing index pin changes (step 6 is designed for that). No golden
  changes: no template-compiler behaviour is touched.

`TestBrowserTests` gains `jsonHeaders` (cookies, `X-CSRF-Token`, `Accept`).
Generator: `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

## Non-Goals

- No `BearerAuthenticator`, no `req.auth`, no token model or generator in
  the framework. The fixture's filter is not promoted.
- No `req.params` that reads form or JSON by content type.
- No pagination helper, no CORS, no `WWW-Authenticate`.
- No public TTL on `Index`, no session TTL, no cache store.
- No `acceptingBody` on `NestedResources`, `NestedResource`,
  `NestedMember` or `Group`.
- No change to ADR 0039's `Accept` rule, to `FormOutcome`'s `json:` twin,
  or to `PostRoute`'s `.skip`-only rule.
- No change to how a live TTL index prints (`with expireAfterSeconds`).
- No sliding window, no per-token limit, no in-process counter.
- No prose-swift edit in this PR, and none of #444/#446/#452/#463/#464.
- Do not switch any `some AsyncResponseEncodable` parameter to `any`.

## Risks

- **Swift 6.2.4.** The existential conversion hang (#194) is one edit away
  in step 2; the `Patch` overload and literal typing are unproven on
  Linux. Step 14 is not optional, and CI will not catch it.
- **The `Patch` overload is picked by the synthesized `init(from:)` only
  if the app file imports CumulusCore.** A type declared in a file without
  that import silently treats an absent key as an error. Document it.
- **`collect(max:)` does not check an already-collected body**, and a small
  body arrives collected even on a `.stream` route. Step 8's second check
  covers it; without it the in-memory tests pass and prove nothing.
- **Shared test database.** `cumulus_rate_limits` is written by two test
  targets in one process. Unique names per test and a prefix-scoped clear
  are the rule; never drop the collection.
- **`RateLimitWindow`'s `id: ObjectID` does not match the stored string
  `_id`.** Harmless while nothing decodes it; a future reader must not
  query through the model.
- **A new index for apps that declare a `RateLimit`.** Their `db prepare`
  output gains one line; prose-swift pins of that output move when #463
  lands, not here.
- **Public names.** `PublicTypeNameTests` probes `Patch`, `RateLimit`,
  `JSONResponse`, `ErrorFormat` against Foundation, Vapor and MongoKitten
  automatically. A clash stops the build and needs the owner (the names
  are ADR 0070's).
- **`Retry-After` and the wrapper keep headers**; a filter that throws an
  `Abort` with a `Set-Cookie` header would have it sent on a JSON error.
  None does today.
- **Size.** About 13 new source files across four targets and roughly 60
  tests. The steps are ordered so each compiles and passes alone; commit
  per step.

## Complexity Assessment

high — four targets, a public signature change on six route builders with
a known Linux compiler hazard, a Mongo-backed filter with a concurrency
check, a streamed-body path that the in-memory tester cannot prove, and
six ADR spellings awaiting the owner.
