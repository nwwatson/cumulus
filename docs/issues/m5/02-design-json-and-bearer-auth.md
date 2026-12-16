---
title: "Design: JSON responses, JSON bodies and bearer-token auth"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5. Prose has a token-authenticated JSON API and several browser JSON
endpoints; Cumulus can answer JSON only as `FormOutcome`'s `json:` twin
(ADR 0063 decision 6), and `req.form` refuses any body that is not
URL-encoded with a 415 (ADR 0027 :204).

**The REST API** (`routes.rb:6-20`, draft 36):
- `Api::V1::BaseController < ActionController::API`: `rate_limit to: 60,
  within: 1.minute` declared before the token check, so unauthenticated
  calls are throttled too (`base_controller.rb:4-5`); errors are always
  JSON `{error:}` with 404, 422 or 400 (`:10-30`); `paginate` sets
  `X-Total-Count` and a `Link` header with absolute `next`/`prev` URLs
  (`:32-55`).
- `TokenAuthenticatable` (`concerns/api/token_authenticatable.rb:11-31`):
  `Authorization: Bearer …`, otherwise a 401 `{error:}`; finds the token by
  SHA-256 digest among unrevoked tokens; writes `last_used_at` and
  `last_used_ip` on every call; sets `Current.user`.
- `ApiToken` (`api_token.rb:12-28`): `prose_` plus 64 hex chars, stored as a
  digest plus a 12-character prefix, shown once.
- Actions read JSON or form params (`posts_controller.rb:95`), answer 201
  on create (`:41`), 204 on destroy (`:60`), and POST member actions
  `publish`, `schedule`, `unpublish`.

**MCP** (`mcp/sessions_controller.rb:4-14`, draft 37) uses the same tokens,
the same 60/min limit and 16 MiB bodies. The ActivityPub inbox has its own
limit, 300/min (`activity_pub/inboxes_controller.rb:5`).

**Browser JSON**, sent by `lib/request.js:8-19` as `application/json` with
`X-CSRF-Token`: the tag picker's create (`admin/tags_controller.rb:7-9`,
draft 17), navigation `reorder` (`sortable_controller.js:55-57`, draft 19),
paste embeds (`admin/x_posts_controller.rb:7`, draft 25), passkey options and
verify (`admin/passkey_authentication_controller.rb:11,31`, draft 38), the
reading list (`reading_list_items_controller.rb`, draft 45) and the handle
check (`handle_availabilities_controller.rb:11`, draft 44).

prose-swift has none of these. Its autosave posts `URLSearchParams` to stay
inside `req.form` (ADR 0063 decision 6).

## App-developer API
A sketch from the call sites above. `/design-api` settles it.
```swift
// app/config/api_routes.swift
Group(formToken: .skip, errors: .json, before: RateLimit(60, per: .minute), AuthenticateAPIToken()) {
    Namespace("api/v1") {
        Resources("posts", param: "slug",
                  index: APIPostsController.index, show: APIPostsController.show,
                  create: APIPostsController.create, update: APIPostsController.update,
                  destroy: APIPostsController.destroy) {
            Member("publish", post: APIPostsController.publish)
        }
    }
}

// app/filters/AuthenticateAPIToken.swift — app code
struct AuthenticateAPIToken: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let raw = req.headers.bearerAuthorization?.token,
              var token = try await APIToken.active(raw: raw, on: req.db)
        else { throw APIError.unauthorized("Invalid API token") }        // 401 {"error": …}
        try await token.touchUsage(ip: req.remoteAddress, on: req.db)
        Current.user.value = try await token.user(on: req.db)
    }
}

// APIPostsController.create
func create(_ req: Request) async throws -> JSONResponse<PostJSON> {
    let input = try req.json(APIPost.Input.self)                          // 400 on bad JSON, 415 on wrong type
    var post = Post(input, author: Current.user.value)
    try await post.create(on: req.db)                                     // ValidationFailed → 422 {"error": …}
    return .created(PostJSON(post, includeContent: true))
}
```

The ADR must decide:
1. **How an action answers JSON.** A typed `JSONResponse<T>` (status plus
   `Encodable & Sendable` body, `application/json; charset=utf-8`), or
   plain Vapor `Content`. Statuses Prose uses: 200, 201, 204, 401, 404,
   422, 400, 429.
2. **Write actions outside `FormOutcome`.** ADR 0027 decision 4 makes
   `create`/`update`/`destroy` return `FormOutcome`, and `PostRoute` serves
   only POST and only under `.skip` (ADR 0044, 0048). The API needs PATCH,
   DELETE and 201/204 answers. Decide whether a `.skip` group lifts the
   `FormOutcome` rule for `Resources`, or JSON routes get their own builder,
   so that a browser form still cannot answer a 200 page.
3. **Reading a JSON body.** `req.json(T.self)` with ADR 0027's error shape
   (400 for bad JSON or a missing field, 415 for another content type);
   whether one `Draft` type can decode from both a form and JSON (Rails'
   `params` reads both).
4. **Errors.** ADR 0039 answers HTML unless `Accept` ranks JSON first.
   An API client sending `*/*` must still get `{"error": "…"}`. Decide a
   group-level switch or a typed error, and the exact body (Prose's
   `{error: string}`, not Vapor's `{error: true, reason:}`).
5. **The bearer filter: framework or app.** `BeforeFilter`'s own doc
   example already reads `req.headers.bearerAuthorization`. Decide
   whether Cumulus adds anything beyond that, or the filter, token model
   and digest lookup are app code ("more magic than it's worth" is a valid
   verdict). Token comparison is by digest lookup, as for the magic link
   (ADR 0041 decision 2), so there is no secret compared in Swift.
6. **Rate limiting.** Prose's three call sites (API 60/min, MCP 60/min,
   inbox 300/min), keyed by remote IP, stored in Solid Cache. Decide the
   store (a TTL-indexed Mongo collection, given ADR 0068 built no cache
   store), the key (behind a TLS proxy the client IP comes from
   `X-Forwarded-For`, which must be trusted only from the proxy), and the
   429 answer. Or record that rate limiting is its own draft.
7. **Pagination headers.** Whether `X-Total-Count` and `Link` are a
   framework helper over `Query` (`limit`, `skip`, `count`) or app code.
   `Link` URLs are absolute (`app.cumulus.baseURL`, ADR 0050).
8. **Browser JSON and the form token.** `request.js` sends `X-CSRF-Token`,
   which `FormToken` already accepts. Decide whether browser JSON endpoints
   stay inside the form-token check (they should) and how a test sends one.
9. **Body size.** MCP needs 16 MiB; the cap is 1 MiB. Shared with draft 01
   question 4.
10. **Testing.** `TestBrowser` helpers for a bearer request and a JSON
    body, and reading a JSON answer back typed.

## Rails analogue / deliberate divergence
`ActionController::API`, `render json:`, `params` from a JSON body,
`authenticate_with_http_token`, `rate_limit`. Divergences to weigh: the
body is decoded into a typed struct, not a params hash, so an unpermitted
field is not read at all; the JSON shape is a typed `Encodable`, not a
hash built per action.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–10.
- [ ] The ADR shows prose-swift's API posts `create`, `update`, `destroy`
      and `publish`, the token filter, the tag picker's JSON create and
      the reading list's JSON create as they would be written.
- [ ] The ADR states the threats and the test for each: a revoked or
      unknown token is a 401 with no write; a missing header is a 401; the
      token is never logged; throttled requests are counted before the
      token check; a spoofed `X-Forwarded-For` from outside the proxy is
      not trusted; a browser JSON request without the form token is 422.
- [ ] The ADR says which of drafts 17, 19, 25, 38, 44 and 45 need draft
      12, and which can keep `URLSearchParams` as autosave does.
- [ ] The ADR names the tests draft 12 must add.

## Tests
None. This is a design issue; draft 12 carries the tests.

## Out of scope
- The API's own endpoints and the token admin (drafts 35, 36).
- MCP's JSON-RPC transport (draft 37).
- Role checks on API writes: draft 36 applies the admin's post rule
  (owner decision 2, 2026-12-15).
- OAuth, API versioning beyond the `v1` path, CORS (Prose has none).
