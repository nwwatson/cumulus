---
title: "Core: JSON responses, JSON bodies, bearer-token auth and rate limiting (per the ADR from draft 02)"
labels: [complexity:high, area:core, kind:feature]
depends_on: [02-design-json-and-bearer-auth]
---
## Milestone & why now
M5. This implements the ADR from draft 02. Prose's REST API and MCP
endpoint are JSON behind bearer tokens:
- `Api::TokenAuthenticatable` reads `Authorization: Bearer …`. A
  missing token answers 401 `{"error": "Missing or invalid Authorization header"}`,
  and an unknown or revoked one 401 `{"error": "Invalid API token"}`
  (`concerns/api/token_authenticatable.rb:11-31`).
- Tokens are `prose_` plus 32 random hex bytes, stored as a SHA-256
  digest with a 12-character prefix (`api_token.rb:2,12-28`).
- Errors are `{"error": message}` with 404, 422 or 400
  (`api/v1/base_controller.rb:16-30`).
- `rate_limit to: 60, within: 1.minute` runs before the token check
  (`api/v1/base_controller.rb:4-5`, `mcp/sessions_controller.rb:4`). The
  ActivityPub inbox allows 300 a minute (`activity_pub/inboxes_controller.rb:5`).
- Updates are partial: a key that is absent is left alone
  (`api/v1/posts_controller.rb:44-53`, `post_params.key?`).

Cumulus has JSON only as `FormOutcome`'s `json:` twins
(`FormOutcome.swift:65-118`, ADR 0063 decision 6):
- `req.form` refuses JSON with a 415 (`Forms/Request+Form.swift:51`);
- error pages pick HTML whenever `Accept` is empty
  (`ErrorPages/ErrorPages.swift:101-104`), so an API client gets an HTML
  404;
- there is no bearer filter and no rate limiter;
- there is no cache store to count in (ADR 0068).

`BeforeFilter` (`Routing/BeforeFilter.swift:13-15` already sketches a
bearer check) and `RequestLocal` are the hooks.

First port consumer: draft 35 (tokens admin: generating, digesting and
showing the token once), then draft 36 (REST API). Drafts 37, 38, 45 and
25 also take JSON.

## App-developer API
As the ADR from draft 02 settles it. The shape below is illustrative:
```swift
struct APITokenAuth: BearerAuthenticator {
    func authenticate(_ token: String, _ req: Request) async throws -> User? {
        try await APIToken.active.where(\.tokenDigest == APIToken.digest(token)).first(on: req.db)?.user(on: req.db)
    }
}

Namespace("api/v1", filters: [RateLimit(60, per: .minute), APITokenAuth()],
          formToken: .skip, errors: .json) {
    Resources(index: APIPostsController.index, show: APIPostsController.show,
              create: APIPostsController.create, update: APIPostsController.update)
}

func update(_ req: Request, _ id: ObjectID) async throws -> JSONResponse<PostJSON> {
    let body = try req.json(APIPostPatch.self)   // absent keys stay absent
    …
    return .ok(PostJSON(post))                   // .created, .unprocessable(errors:) …
}
```

## Rails analogue / deliberate divergence
`render json:`, `params` from a JSON body, `before_action` with
`authenticate_with_http_token`, and Rails 8's `rate_limit`. The
divergences:
- the body is a typed `Decodable`, not `params.permit`;
- the JSON answer is a typed value with its status, not a hash;
- `rate_limit` counts in MongoDB, because Cumulus has no cache store.

## Acceptance Criteria
- [ ] A JSON answer encodes a typed value with an explicit status (200,
      201, 204, 404, 422) and `Content-Type: application/json; charset=utf-8`.
      The key and date formats match Prose's (`byte_size`,
      `content_type`, ISO 8601). Test `jsonAnswerMatchesProseFormat`.
- [ ] `req.json(T.self)` reads `application/json` only (415 otherwise).
      Malformed JSON is a 400. A missing required key is a 400 that
      names the key. Test `jsonBodyErrors`.
- [ ] A partial-update body tells an absent key from `null`. Test
      `absentKeyLeavesFieldUntouched`.
- [ ] Inside a JSON-error group, every thrown error (`Abort`,
      `FormError`, `ModelNotFound`, `ValidationFailed`) answers
      `{"error": …}` with its status, whatever `Accept` says. A 500
      answers a generic message with no internals. Test `apiErrorsAreJSON`.
- [ ] Bearer auth accepts only `Authorization: Bearer <token>`:
      - a missing or malformed header, an unknown token and a revoked
        token are each a 401 with Prose's exact messages;
      - a `?access_token=` query parameter is never read;
      - a signed session cookie alone gets a 401 on an API route, so a
        cross-site form cannot ride an admin session into the API.
      Test `bearerAuthCases`.
- [ ] Skipping the form token is allowed only on a group that requires
      bearer auth. The ADR states how this is enforced, and a test pins
      it.
- [ ] The token is looked up by its SHA-256 digest, never compared raw.
      The raw token and the `Authorization` header never appear in logs
      or error pages. Test `bearerTokenNeverLogged` captures the logs.
- [ ] The authenticated identity is available to the action and its
      filters through a `RequestLocal`.
- [ ] `RateLimit(n, per:)` counts per client IP in MongoDB, in a fixed
      window, with a TTL index removing old windows:
      - it runs before auth, so unauthenticated requests count;
      - request n+1 in a window is a 429;
      - the next window starts again from zero;
      - two `Application`s on one database share the count.
      Mongo integration tests `rateLimitWindow` and
      `rateLimitSharedAcrossProcesses`.
- [ ] The client IP comes from `X-Forwarded-For` only when the peer is
      a configured trusted proxy (draft 51 puts a TLS proxy in front).
      By default a spoofed header is ignored. Test `spoofedForwardedForIgnored`.
- [ ] `TestBrowser` can send JSON with a bearer token and decode a
      JSON answer. The fixture app has one bearer-protected JSON route,
      exercised end to end.
- [ ] Every public type has `///` docs naming its Rails analogue. The
      cumulus-conventions skill gains a "JSON APIs" section.

## Tests
Request tests through `TestBrowser`, Mongo integration for the rate
limiter (a real mongod; skips cleanly when absent), and unit tests for
encoding.

## Out of scope
- The `ApiToken` model, the tokens admin and "shown once" (draft 35).
  `touch_usage!` (last used at and IP) is app code too.
- Pagination headers (`X-Total-Count`, `Link`). They are app code in
  draft 36 unless a second consumer appears.
- MCP's protocol and its 16 MB limit (draft 37).
- Rate limiting anywhere beyond Prose's three call sites (ledger fence).
- OAuth, scopes and token expiry. Prose has none of them.
