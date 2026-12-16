---
title: "Port: REST API v1 — posts (with publish, schedule, unpublish), categories, tags, site and assets, with bearer tokens, pagination headers, a 60/min rate limit and JSON errors"
labels: [complexity:high, area:port, kind:feature]
depends_on: [12-core-json-and-bearer-auth, 35-port-api-tokens-admin, 10-core-attachments-and-storage, 57-port-writers-edit-only-their-own-posts]
---
## Milestone & why now
M5, track E, kept (owner decision 1, 2026-12-15). prose-swift has no
JSON API; `Post+Notifiable.swift:12` marks the API's publish path
`TODO(M5)`.

Prose's behaviour (`routes.rb:6-20`, `app/controllers/api/v1/`):
- **Base** (`base_controller.rb`): `rate_limit to: 60, within: 1.minute`
  per client IP, declared before the token check so unauthenticated
  requests count too (`:4-5`); over the limit Rails answers a bare 429.
  Token check (`concerns/api/token_authenticatable.rb`): `Authorization:
  Bearer <token>`, else 401 `{"error":"Missing or invalid Authorization header"}`;
  unknown or revoked, 401 `{"error":"Invalid API token"}`; success calls
  `touch_usage!` with the IP and sets `Current.user`. Errors are JSON
  `{"error": …}`: 404 not found, 422 invalid (full messages as one
  sentence), 400 missing parameter (`:10-30`).
- **Pagination** (`:32-55`): `per_page` default 20, at most 50, below 1
  becomes 20; `page` at least 1. `X-Total-Count`, and a `Link` header
  with absolute `next` and `prev` URLs that keep the other query
  parameters.
- **Posts** (`posts_controller.rb`), the post found by numeric id or
  slug (`services/mcp/content_lookup.rb:7-10`):
  - index: filters `status`, `category` and `tag` (name or slug; unknown
    gives an empty list), `search`; newest first; `{"posts":[…]}` in
    `Mcp::PostSerializer`'s shape (`post_serializer.rb:4-19`).
  - show: the same plus `content_html` and `content_plain`.
  - create: a draft owned by the token's user; `content` is Markdown,
    rendered with raw HTML allowed (`markdown_converter.rb`,
    `markdown_renderer.rb:8`); unknown category is 422
    `Category not found: …`, blank clears it; `tags` found or created;
    201 (`:32-42`).
  - update: only the keys sent; always saves (`:44-56`). destroy: 204.
  - publish, schedule (`published_at` ISO 8601; bad value 422
    `Invalid datetime for published_at`; missing 400), unpublish
    (`:63-82`, `concerns/publishable.rb:18-28`).
- **Categories** index, **tags** index and create (find or create by the
  stripped name, 201), **site** (name, description, categories and tags
  with counts, post counts by status), **assets** create (multipart
  `file`, or base64 `data` + `filename`; neither is 422; 201 with `url`,
  `filename`, `content_type`, `byte_size`).

**Owner decision 2, checked against the code.** The ledger lists the API
under paywall leaks and missing role checks. Every token belongs to a
`User`, and staff bypass the paywall (`membership_access.rb:8`), so the
API shows paid bodies only to people who can already read them. And the
web admin also lets a writer edit or delete any post
(`admin/posts_controller.rb:63-64`). So the API is not weaker than the
admin today; the fix is to make both use one rule. The owner decided to
fix Prose's defects (owner decision 2, 2026-12-15), so the API applies
exactly the admin's post rule, in shared code: whatever the admin allows
a writer, the API allows, and no more. The owner set that rule on
2026-12-15: **writers edit only their own posts**. It is built once in draft
57 as `Post.editable(by:)`.

## App-developer API
App code, on draft 12's JSON and bearer API:
```swift
Group(formToken: .skip, filters: [RateLimit(60, per: .minute), RequireApiToken()]) {
    // ApiV1.PostsController: index, show, create, update, destroy, publish, schedule, unpublish
}

func create(_ req: Request) async throws -> JSONOutcome {      // names from draft 12's ADR
    let input = try req.json(ApiV1.PostInput.self)
    var post = Post.newDraft(authorID: Current.apiUser.identityID)
    try await post.apply(input, renderingMarkdownWith: .trusted, on: req.db)  // then Post.sanitizer
    return .created(PostJSON(post, includeContent: true))
}
```

## Rails analogue / deliberate divergence
`ActionController::API`, `rate_limit`, `rescue_from`. Divergences:
- Posts are found by ObjectID hex or slug (no numeric ids in Mongo).
- Markdown goes through cmark-gfm (already in prose-swift) and then the
  post sanitizer, the one path to a stored body (`Post+Sanitizer.swift:9-11`);
  Prose stores the unsafe render and relies on Action Text at display.
- Publishing through the API enqueues the new-post mail exactly as the
  admin does.

## Acceptance Criteria
- [ ] Every route in `routes.rb:6-20` exists with Prose's verbs and
      status codes. One test per action, including JSON shapes.
- [ ] No token, a non-Bearer header, an unknown token and a revoked token
      each get 401 with Prose's JSON. A valid admin session cookie
      without a bearer token also gets 401 (cookies are never
      credentials here, so no CSRF surface). Tests.
- [ ] A successful request updates `lastUsedAt` and `lastUsedIP`. Test.
- [ ] The 61st request in a minute from one IP gets 429, with or without
      a token; the limit uses draft 12's limiter (if 12 ships none,
      stop and file the gap). Test with an injected clock.
- [ ] 404, 422 and 400 answer `{"error": …}` as JSON, never an HTML
      error page. Test per status.
- [ ] Pagination: defaults, the 50 cap, `per_page=0`, `page=0`,
      `X-Total-Count`, and `Link` next/prev absolute on the public
      origin (ADR 0050) keeping other parameters. Tests.
- [ ] Post filters behave as Prose's, including unknown category or tag
      giving `[]`. Tests.
- [ ] Markdown content with `<script>`, `onerror=` and `javascript:` is
      stored sanitized by the post preset. Test.
- [ ] Publish sets `publishedAt` only if empty, enqueues
      `SendPostNotificationsJob` once (`notifySubscribersIfNewlyPublished`),
      and a second publish enqueues nothing. Schedule rejects bad and
      past times with 422. Unpublish clears `publishedAt`. Tests.
- [ ] A writer's token is held to exactly the post rule the admin uses:
      every post lookup goes through draft 57's `Post.editable(by:)`, not
      a copy. A writer's token on another writer's post answers 404 for
      show-for-edit, update, delete, publish, schedule and unpublish.
      Tests for both roles.
- [ ] Assets accept multipart and base64; a body with neither is 422;
      invalid base64 is 422; the size limit is draft 10's, and a larger
      body is 413. Tests.
- [ ] Tag create with a blank name is 422, as in Prose (the record is
      invalid). Test.

## Tests
prose-swift `AppTests` against a real Mongo, through `TestBrowser`'s
JSON support from draft 12.

## Out of scope
- API versions beyond v1, OpenAPI docs, CORS (Prose has none).
- Pages, newsletters or subscribers in the API.
- Paywall checks in the API: every caller is staff (see above).
