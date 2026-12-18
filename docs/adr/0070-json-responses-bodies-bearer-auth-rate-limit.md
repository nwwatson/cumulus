# 0070 — JSON APIs: `JSONResponse`, `req.json`, JSON error groups, bearer tokens as app code, a Mongo-backed `RateLimit`

**Status:** accepted · 2026-12-15 · amends 0027
decision 4 (what a write action may return) · extends 0039 (a JSON error
group) and 0029 decision 2 (showing a secret once)

Issue #429. Built by #439. M5 (PRD §5): Prose has a token-authenticated
REST API (draft 36, #463), an MCP endpoint on the same tokens (draft 37,
#464) and six browser endpoints that answer JSON (drafts 17, 19, 25, 38,
44, 45). Cumulus answers JSON only as `FormOutcome`'s `json:` twin (ADR
0063 decision 6), `req.form` refuses a JSON body with a 415
(`Forms/Request+Form.swift:50-53`), and an error answers HTML whenever
`Accept` does not rank JSON first (`ErrorPages/ErrorPages.swift:99-104`),
so `curl` gets an HTML 404.

## What Prose actually does

Surveyed in `prose-rails/app` on 2026-12-15.

**The REST API** (`config/routes.rb:6-20`):
- `Api::V1::BaseController < ActionController::API` declares
  `rate_limit to: 60, within: 1.minute` before the token concern, "so
  unauthenticated requests are throttled too"
  (`controllers/api/v1/base_controller.rb:4-7`). Rails 8.1's `rate_limit`
  keys the count `rate-limit:<controller_path>:<remote_ip>` and increments
  it in the cache store with `expires_in: within`; over the limit it raises
  `TooManyRequests`, a bare 429 (actionpack 8.1.3.1,
  `metal/rate_limiting.rb`). The scope is the controller path, so each API
  controller has its own 60 a minute. Production's store is Solid Cache
  (`config/environments/production.rb:48`).
- Errors are always `{error: message}`: `RecordNotFound` 404,
  `RecordInvalid` 422 with `full_messages.to_sentence`, `ParameterMissing`
  400 (`base_controller.rb:10-30`).
- `paginate`: `per_page` default 20, at most 50, below 1 becomes 20;
  `page` at least 1; `X-Total-Count`, and a `Link` header with absolute
  `next`/`prev` URLs keeping the other query parameters (`:32-55`).
- `Api::TokenAuthenticatable` (`concerns/api/token_authenticatable.rb`):
  no `Authorization: Bearer …` is 401 `{"error":"Missing or invalid
  Authorization header"}` (`:11-13,22-27`); an unknown or revoked token is
  401 `{"error":"Invalid API token"}` (`:15-16`); success calls
  `touch_usage!(ip_address: request.remote_ip)` and sets `Current.user`
  (`:18-19`).
- `ApiToken` (`models/api_token.rb`): `"prose_" + SecureRandom.hex(32)`,
  stored as `SHA256.hexdigest` plus the first 12 characters; the raw token
  is returned once (`:12-21`); lookup is by digest among unrevoked tokens
  (`:23-28`).
- `PostsController` (`controllers/api/v1/posts_controller.rb`): reads
  `params.permit(...)`, so a JSON or a form body (`:94-96`); create answers
  201 (`:41`); update writes only the keys sent, `post_params.key?`
  (`:44-56`); destroy is `head :no_content` (`:58-61`); member POSTs
  `publish`, `schedule` (`Time.iso8601`, else 422 "Invalid datetime for
  published_at", `:69-76`) and `unpublish`.

**MCP** (`controllers/mcp/sessions_controller.rb:2-14`): the same token
concern, its own `rate_limit to: 60, within: 1.minute`, 16 MiB bodies.
**The ActivityPub inbox** (`controllers/activity_pub/inboxes_controller.rb:3-5`):
`rate_limit to: 300, within: 1.minute`, bodies over 256 KiB refused.

**Browser JSON.** `lib/request.js:8-19` sends every `fetch` with
`X-CSRF-Token`; an object body becomes `application/json`;
`requestJSON` adds `Accept: application/json` and throws
`data.error` on a non-2xx answer (`:22-31`). The callers:

| Draft | Endpoint | Body sent | Answer |
|---|---|---|---|
| 17 (#444) | `POST /admin/tags` (`admin/tags_controller.rb:3-11`) | `{tag: {name}}` | 200 `{id, name, slug}`, 422 `{errors: […]}` |
| 19 (#446) | `PATCH /admin/navigation/reorder` (`navigation_items_controller.rb:44-50`) | `{location, ids: […]}`, sent with `request`, no `Accept` (`sortable_controller.js:55-58`) | 204, 422 empty |
| 25 (#452) | `POST /admin/x_posts`, `/admin/youtube_videos` | `{url}` (`paste_embed_controller.js:38`) | 200 `{sgid, html}`, 422 `{error}` |
| 38 (#465) | `POST /admin/passkey_authentication/options`, `…/verify` (`admin/passkey_authentication_controller.rb:7-34`) | none; nested `{credential: {id, rawId, response: {…}}}` (`passkey_controller.js:30-40`) | options JSON; 200 `{redirect_url}`, 422 `{error}` |
| 44 (#471) | `GET /handle_availability?handle=` (`handle_availabilities_controller.rb:2-12`) | query | `{available}` |
| 45 (#472) | `POST /reading-list/items`, `DELETE …/:post_id`, `POST /reading-list/import` (`reading_list_items_controller.rb`, `reading_list_imports_controller.rb`, `concerns/reading_list_json.rb`) | `{post_id}`, `{post_ids: […]}` (`lib/reading_list.js:84,127-128`) | 201/200 `{post_ids}`, 404/422 `{error}`, 401 `{error}` from a filter |

**Showing the token once.** `admin/api_tokens_controller.rb:11-15` puts the
raw token in `flash[:raw_token]`; the index prints it with a Copy button
(`views/admin/api_tokens/index.html.erb:8-18`). Rails' cookie store is
encrypted; Cumulus's flash is signed only, so its value is readable (ADR
0029 decision 2).

## The app developer's code

prose-swift as #462 and #463 would write it. Everything named here exists
today or is added by this ADR, except `Post.editable(by:)` (draft 57,
#483) and the app types the ports define.

### Routes (`app/config/api_routes.swift`)

```swift
import CumulusCore
import CumulusData

extension Routes {
    static let apiV1 = Namespace("api/v1")
    /// Rails `namespace :api do namespace :v1 do resources :posts, param: :slug`.
    static let apiPosts = Resources(
        in: apiV1, param: "slug",
        index: ApiV1.PostsController.index, create: ApiV1.PostsController.create,
        show: ApiV1.PostsController.show, update: ApiV1.PostsController.update,
        destroy: ApiV1.PostsController.destroy)
    static let publishApiPost = Member(of: apiPosts, post: "publish", ApiV1.PostsController.publish)
    static let scheduleApiPost = Member(of: apiPosts, post: "schedule", ApiV1.PostsController.schedule)
    static let unpublishApiPost = Member(of: apiPosts, post: "unpublish", ApiV1.PostsController.unpublish)
    static let apiCategories = Resources(in: apiV1, index: ApiV1.CategoriesController.index)
    static let apiTags = Resources(in: apiV1, index: ApiV1.TagsController.index, create: ApiV1.TagsController.create)

    /// Listed in `Routes.body`, outside every browser group: no session is
    /// resumed and no form token is started here.
    static var api: some RouteContent {
        // Rails: rate_limit before the token concern (base_controller.rb:4-7).
        Group(before: RateLimit(60, per: .seconds(60), name: "api"), RequireAPIToken(),
              formToken: .skip, errors: .json) {
            apiPosts
            publishApiPost
            scheduleApiPost
            unpublishApiPost
            apiCategories
            apiTags
        }
    }
}
```

### The token filter and model (app code, #462/#463)

```swift
import CumulusCore
import CumulusData
import Vapor

/// Rails `Api::TokenAuthenticatable#authenticate_api_token!`.
struct RequireAPIToken: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let raw = req.headers.bearerAuthorization?.token else {
            throw Abort(.unauthorized, reason: "Missing or invalid Authorization header")
        }
        guard let token = try await ApiToken.active.where(\.tokenDigest == ApiToken.digest(raw)).first(on: req.db),
            let user = try await User.where(\.id == token.userID).first(on: req.db)
        else { throw Abort(.unauthorized, reason: "Invalid API token") }
        // Rails touch_usage!: one write, not save (no stale overwrite of `name` or `revokedAt`).
        try await ApiToken.where(\.id == token.id)
            .updateAll(.set(\.lastUsedAt, to: Date()), .set(\.lastUsedIP, to: req.clientIP), on: req.db)
        Current.user.value = user
    }
}

extension ApiToken {
    static var active: Query<ApiToken> { ApiToken.where(\.revokedAt == nil) }

    /// `token`'s SHA-256 as lowercase hex — what `tokenDigest` stores
    /// (the `Subscriber.digest` precedent, ADR 0041 decision 2).
    static func digest(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).hex
    }

    /// Rails `ApiToken.generate_for`: the raw token is returned, never stored.
    static func generate(for user: User, name: String, on db: Database) async throws -> (ApiToken, raw: String) {
        var generator = SystemRandomNumberGenerator()
        let raw = "prose_" + (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }.hex
        var token = ApiToken(
            id: ObjectID(), userID: user.id, name: name, tokenDigest: digest(raw),
            tokenPrefix: String(raw.prefix(12)))
        try await token.create(on: db)
        return (token, raw)
    }
}
```

### The API posts controller (#463)

```swift
import CumulusCore
import CumulusData
import Vapor

enum ApiV1 {}

extension ApiV1 {
    struct PostsController: Controller {
        /// Rails `create`: a draft owned by the token's user, 201.
        func create(_ req: Request) async throws -> JSONResponse<PostJSON> {
            let input = try req.json(PostInput.self)          // 415 / 400 with a fixed message
            var post = Post(author: Current.user.value)
            try await input.apply(to: &post, on: req.db)      // unknown category → Abort(.unprocessableEntity, …)
            try await post.create(on: req.db)                 // ValidationFailed → 422 {"error":"Title can't be blank"}
            return .created(try await PostJSON(post, includeContent: true, on: req.db))
        }

        /// Rails `update`: only the keys sent (`post_params.key?`).
        func update(_ req: Request, slug: String) async throws -> JSONResponse<PostJSON> {
            var post = try await editablePost(slug, req)
            let patch = try req.json(PostPatch.self)
            patch.title.apply(to: &post.title)
            patch.subtitle.apply(to: &post.subtitle)
            patch.metaDescription.apply(to: &post.metaDescription)
            patch.featured.apply(to: &post.featured)
            try await patch.applyAssociations(to: &post, on: req.db)   // content, category, tags
            try await post.save(on: req.db)
            return .ok(try await PostJSON(post, includeContent: true, on: req.db))
        }

        /// Rails `head :no_content`.
        func destroy(_ req: Request, slug: String) async throws -> JSONResponse<Never> {
            _ = try await editablePost(slug, req).delete(on: req.db)
            return .noContent
        }

        func publish(_ req: Request, slug: String) async throws -> JSONResponse<PostJSON> {
            var post = try await editablePost(slug, req)
            try await post.publish(on: req.db)
            return .ok(try await PostJSON(post, on: req.db))
        }

        /// Rails `schedule`: a bad time is Prose's 422, so the body holds a
        /// `String` and the action parses it.
        func schedule(_ req: Request, slug: String) async throws -> JSONResponse<PostJSON> {
            var post = try await editablePost(slug, req)
            let body = try req.json(ScheduleInput.self)       // missing published_at → 400
            guard let time = ISO8601DateFormatter().date(from: body.publishedAt) else {
                throw Abort(.unprocessableEntity, reason: "Invalid datetime for published_at")
            }
            try await post.schedule(at: time, on: req.db)
            return .ok(try await PostJSON(post, on: req.db))
        }

        /// One rule for the admin, the API and MCP (owner decision 2, draft 57).
        private func editablePost(_ slug: String, _ req: Request) async throws -> Post {
            guard let post = try await Post.editable(by: Current.user.value).where(\.slug == slug).first(on: req.db)
            else { throw Abort(.notFound, reason: "Post not found") }
            return post
        }
    }
}

/// The update body. `Patch` tells an absent key from `null` (decision 3).
struct PostPatch: Decodable, Sendable {
    var title: Patch<String>
    var subtitle: Patch<String?>
    var metaDescription: Patch<String?>
    var featured: Patch<Bool>
    var content: Patch<String>
    var category: Patch<String?>          // null or "" clears it
    var tags: Patch<[String]>

    enum CodingKeys: String, CodingKey {
        case title, subtitle, featured, content, category, tags
        case metaDescription = "meta_description"
    }
}

struct ScheduleInput: Decodable, Sendable {
    var publishedAt: String
    enum CodingKeys: String, CodingKey { case publishedAt = "published_at" }
}
```

`PostJSON` is a plain `Codable` struct (the tests decode it) whose `CodingKeys` spell
`Mcp::PostSerializer`'s keys (`published_at`, `reading_time_minutes`, …).

Pagination is app code in #463 (decision 7):

```swift
func index(_ req: Request) async throws -> JSONResponse<PostList> {
    let perPage = min(max(req.query[Int.self, at: "per_page"] ?? 20, 1), 50)   // Rails: < 1 becomes 20
    let page = max(req.query[Int.self, at: "page"] ?? 1, 1)
    let scope = try await filteredScope(req)                                      // status, category, tag, search
    let total = try await scope.count(on: req.db)
    let posts = try await scope.sort(\.createdAt, .descending)
        .skip((page - 1) * perPage).limit(perPage).all(on: req.db)
    var answer = JSONResponse.ok(try await PostList(posts, on: req.db))
    answer.headers.replaceOrAdd(name: "X-Total-Count", value: String(total))
    let base = req.application.cumulus.baseURL
    var links: [String] = []
    if page * perPage < total { links.append("<\(base.absolute(pageLink(req, page + 1, perPage)))>; rel=\"next\"") }
    if page > 1 { links.append("<\(base.absolute(pageLink(req, page - 1, perPage)))>; rel=\"prev\"") }
    if !links.isEmpty { answer.headers.replaceOrAdd(name: .link, value: links.joined(separator: ", ")) }
    return answer
}

private func pageLink(_ req: Request, _ page: Int, _ perPage: Int) -> RoutePath {
    Routes.apiPosts.path().query([
        "status": req.query[String.self, at: "status"], "category": req.query[String.self, at: "category"],
        "tag": req.query[String.self, at: "tag"], "search": req.query[String.self, at: "search"],
        "page": String(page), "per_page": String(perPage),
    ])
}
```

### Browser JSON (drafts 17 and 45)

The tag picker's create, in the admin group, form token checked:

```swift
extension Admin {
    struct TagsController: Controller {
        /// Rails `Admin::TagsController#create`. The picker posts
        /// `URLSearchParams` (`name=…`), read by `req.form` (decision 9).
        /// Two body shapes (`{id, name, slug}` and `{errors}`), so the
        /// action is declared `any WriteResponse` (decision 1).
        func create(_ req: Request) async throws -> any WriteResponse {
            let name = try req.form(TagName.self).name.trimmingCharacters(in: .whitespaces)
            if let existing = try await Tag.where(\.name == name).first(on: req.db) {
                return JSONResponse.ok(TagChoice(existing))
            }
            var tag = Tag(name: name)
            do {
                try await tag.create(on: req.db)
            } catch let failed as ValidationFailed<Tag> {
                return JSONResponse.status(.unprocessableEntity, TagErrors(errors: failed.errors.fullMessages))
            }
            return JSONResponse.ok(TagChoice(tag))
        }
    }
}

static let adminTags = Resources(in: admin, create: Admin.TagsController.create)
```

The reading list's create, in the public group (form token checked), in an
inner `errors: .json` group so the identity filter's 401 is JSON:

```swift
Group(before: RequireIdentityJSON(), errors: .json) {
    readingListItems
    readingListImport
}

/// Rails `ReadingListJson#require_identity_json`.
struct RequireIdentityJSON: BeforeFilter {
    func before(_ req: Request) async throws {
        guard Current.identity.value != nil else {
            throw Abort(.unauthorized, reason: "Please sign in to continue.")
        }
    }
}

func create(_ req: Request) async throws -> JSONResponse<ReadingListIDs> {
    guard let identity = Current.identity.value else { throw Abort(.unauthorized) }  // the filter already refused
    let postID = try req.form(Bookmark.self).postID                 // post_id=<24 hex>
    guard let post = try await Post.live.where(\.id == postID).first(on: req.db) else {
        throw Abort(.notFound, reason: "Post not found")            // {"error": "Post not found"}, the errors group
    }
    try await identity.bookmark(post, on: req.db)                   // 500-item cap → ValidationFailed → 422 {"error": …}
    return .created(try await ReadingListIDs(for: identity, on: req.db))
}
```

### Showing a new token once (#462)

```swift
func create(_ req: Request) async throws -> FormOutcome {
    let form = try req.form(ApiToken.Create.self)
    guard !form.name.isEmpty else {
        return .invalid(render(AdminApiTokensIndex(tokens: try await visibleTokens(req), errors: ["Name can't be blank"])))
    }
    let (_, raw) = try await ApiToken.generate(for: Current.user.value, name: form.name, on: req.db)
    // The only response that ever carries `raw` (decision 11).
    return .stream(
        .replace("token_reveal", TokenRevealed(raw: raw)),
        .replace("api_token_list", ApiTokenList(tokens: try await visibleTokens(req))),
        orRedirect: Routes.adminApiTokens.path(),
        alert: "The token was created but could not be shown. Revoke it and create another.")
}
```

`TokenRevealed`'s root element carries `data-turbo-temporary`, so Turbo
removes it before it snapshots the page into its cache (vendored Turbo
8.0.23's `CacheObserver`, `selector="[data-turbo-temporary]"`,
`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`).

### Configuration (`configure.swift`)

```swift
// The client address behind kamal-proxy (#477). Empty: trust no proxy, read
// the socket's peer. Rails analogue: config.action_dispatch.trusted_proxies.
app.cumulus.trustedProxies = try TrustedProxies(Environment.get("TRUSTED_PROXIES") ?? "")
```

### A request test

```swift
@Test func createAnswers201() async throws {
    var headers = HTTPHeaders()
    headers.bearerAuthorization = BearerAuthorization(token: raw)   // Vapor's own setter
    try await app.testing().test(
        .POST, "api/v1/posts", headers: headers,
        beforeRequest: { try $0.content.encode(["title": "Hello", "content": "# Hi"], as: .json) }
    ) { res in
        #expect(res.status == .created)
        #expect(try res.content.decode(PostJSON.self).status == "draft")
    }
}

@Test func unknownTokenIs401() async throws {
    var headers = HTTPHeaders()
    headers.bearerAuthorization = BearerAuthorization(token: "prose_unknown")
    try await app.testing().test(.GET, "api/v1/posts", headers: headers) { res in
        #expect(res.status == .unauthorized)
        #expect(try res.content.decode(JSONErrorBody.self) == JSONErrorBody(error: "Invalid API token"))
    }
}

@Test func tagCreateNeedsTheFormToken() async throws {
    // browser: a TestBrowser that loaded an admin page; jsonHeaders adds Accept: application/json.
    try await app.testing().test(
        .POST, "admin/tags", headers: browser.jsonHeaders,
        beforeRequest: { try $0.content.encode(["name": "swift"], as: .urlEncodedForm) }
    ) { res in #expect(res.status == .ok) }
}
```

## Decisions

### 1. An action answers JSON with `JSONResponse<Body>` (question 1)

```swift
public struct JSONResponse<Body: Encodable & Sendable>: WriteResponse {
    public var status: HTTPStatus
    public var headers: HTTPHeaders
    public static func ok(_ body: Body) -> JSONResponse
    public static func created(_ body: Body) -> JSONResponse
    /// Any status with a body: a returned 404 or 422 (`{"error": …}`, `{"errors": […]}`).
    public static func status(_ status: HTTPStatus, _ body: Body) -> JSONResponse
}
extension JSONResponse where Body == Never {
    /// 204, no body, no Content-Type. Rails `head :no_content`.
    public static var noContent: JSONResponse { get }
}
```

- In CumulusCore. Encoded with Vapor's global JSON encoder, the one
  `FormOutcome`'s twin uses (`FormOutcome.swift:123-131`), so `Content-Type`
  is `application/json; charset=utf-8` (`HTTPMediaType.json`,
  vapor `HTTPMediaType.swift:243`) and dates are ISO 8601 without a
  fraction (`JSONEncoder.custom(dates: .iso8601)`,
  `ContentConfiguration.swift:37`). That is exactly Ruby's `Time#iso8601`,
  which `Mcp::PostSerializer` calls (`post_serializer.rb:13-15`). Key names
  are the body's `CodingKeys`.
- `headers` is mutable, for `X-Total-Count`, `Link` and `Retry-After`.
- `Never` is `Codable` (SE-0396); `JSONResponse<Never>` compiled in a probe
  (Swift 6.4.4, macOS, 2026-12-15).
- **A 4xx can be returned or thrown.** Thrown (`Abort`, `ValidationFailed`)
  inside an `errors: .json` group when `{"error": …}` is the shape (decision
  4): the API and the reading list. Returned (`.status(.unprocessableEntity,
  …)`) when the endpoint has its own error shape, such as the tag picker's
  `{errors: […]}`. `Body` is one type, so an action that answers two shapes
  is declared `-> any WriteResponse` (or `any AsyncResponseEncodable` on a
  `GET`) and returns either `JSONResponse`.

*Rails analogue:* `render json: value, status: :created`, `head :no_content`.

*Rejected:*
- **Returning a Vapor `Content` value.** It answers only 200, needs
  `Decodable` too, and a 201 or a header means building a `Response` by
  hand in every action. It still compiles for a `GET` (`any
  AsyncResponseEncodable`); the convention is `JSONResponse`.
- **A `render(json:status:)` helper returning `Response`.** `Response` is
  any answer, so a write action declared `-> Response` could return a page
  (decision 2 would be lost).

### 2. Write actions return `any WriteResponse`: `FormOutcome` or `JSONResponse` (question 2)

ADR 0027 decision 4 typed `create`, `update` and `destroy` as
`-> FormOutcome` so that a 200 page answering a form does not compile. This
ADR widens the parameter, in every builder that takes a write action
(`Resources`, `Resource`, `NestedResources`, `NestedResource`, `Member`,
`NestedMember`), to

```swift
public protocol WriteResponse: AsyncResponseEncodable, Sendable {}
extension FormOutcome: WriteResponse {}
// create: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)?
```

- Exactly two conformers. App code never conforms a type of its own; the
  doc comment says so, as `RouteContent`'s does
  (`Routing/RouteDefinition.swift:41-42`).
- **A page still does not compile.** Probed (Swift 6.4.4, Swift 6 mode,
  2026-12-15): a method reference returning a concrete `FormOutcome` and
  one returning `JSONResponse<[String: String]>` both convert to
  `-> any WriteResponse`; one returning another type fails with "cannot
  convert value of type … to expected argument type …". The conversion
  to the `any AsyncResponseEncodable` `RouteHandler.bind` takes
  (`Routing/Cumulus+Routes.swift:131-137`) compiled too. A compile-fail
  fixture pins it for `Rendered<Page>`.
- **It is independent of `.skip`.** The API needs it under `.skip`; the
  browser JSON endpoints (decision 9) need it inside the form-token check.
  A `fetch` endpoint is not a Turbo form, and a browser `<form>` cannot
  send `application/json` (its encodings are URL-encoded, multipart and
  `text/plain`), so an action that reads `req.json` answers a stray form
  415 before it could answer 200.
- **The residual risk, stated:** a JSON action with no body to read
  (`destroy`, passkey `options`) answers a mistaken Turbo form with a 200
  JSON, which Turbo reports as "Form responses must redirect". That is the
  same visible failure ADR 0027 prevents for pages, reachable only by
  pointing a form at a JSON route.
- `PostRoute` is unchanged: `.skip` only, any answer (ADR 0044).

*Rails analogue:* none; Rails lets any action render anything.

*Rejected:*
- **`.skip` lifts the rule for `Resources`.** The type checker cannot see
  which group a `Resources` is listed in, so the rule would become a boot
  check on the answer type, which a closure erased to `any` cannot report.
- **A separate `JSONResources`/`JSONMember` family.** Six builders twice,
  for one difference in a return type.
- **`Get` plus `PostRoute` plus new `Patch`/`Delete` routes for the API.**
  It loses `Resources`' param parsing and path helpers, and `PostRoute`
  cannot take a member param (ADR 0044 decision 1).

### 3. `req.json(T.self)` reads a JSON body; `Patch<Value>` tells absent from `null` (question 3)

```swift
extension Request {
    public func json<T: Decodable>(_ type: T.Type) throws(JSONBodyError) -> T
}

public enum JSONBodyError: AbortError, Equatable, Sendable {
    case unsupportedContentType      // 415 "JSON requests must be application/json."
    case unreadable                  // 400 "The JSON body could not be read."
    case missing(key: String)        // 400 "The JSON key 'published_at' is missing."
    case invalid(key: String)        // 400 "The JSON key 'featured' has a value that could not be read."
}
```

- **Only `application/json`** (type and subtype compared case-insensitively,
  parameters such as `charset` ignored, wildcards refused), with the same
  hand comparison `hasURLEncodedForm` uses because `HTTPMediaType`'s `==`
  treats `*` as a wildcard (`Forms/Request+Form.swift:55-66`). Anything
  else, or no content type, is 415.
- **Decoded with Vapor's global JSON decoder** (`ContentConfiguration.swift:38`),
  so dates are ISO 8601 without a fraction. A field that needs Prose's
  wider `Time.iso8601` or its 422 (`schedule`) is a `String` the action
  parses, as shown above.
- **Fixed messages.** `key` is the coding path joined with `.`, made of the
  body's own JSON key names (`credential.response.signature`). Vapor's
  `DecodingError` reason is never passed on: it quotes the debug
  description, which for an enum names the rejected value ("Cannot
  initialize Status from invalid String value …";
  vapor `Error/AbortError.swift:46-82`). `null` for a non-optional is
  `invalid`, a missing key `missing`, a malformed body or a top level that
  is not the expected shape `unreadable`.
- **Unknown keys are ignored**: a field not on the type is never read,
  which is the typed equivalent of `params.permit`.
- **Strings are not changed.** No `\r\n` rewriting: that rule exists for
  form textareas (ADR 0028 decision 7), and an API client's Markdown is
  stored as sent.
- **`Patch<Value>`** in CumulusCore:

  ```swift
  public enum Patch<Value: Decodable & Sendable>: Decodable, Sendable {
      case unchanged
      case set(Value)
      public func apply(to field: inout Value)
  }
  // plus a public `KeyedDecodingContainer.decode(_: Patch<V>.Type, forKey:)`
  // that answers `.unchanged` when the key is absent.
  ```

  A property typed `Patch<String>` is absent → `.unchanged`, `"A"` →
  `.set("A")`, `null` → 400 `invalid`. `Patch<String?>` takes `null` as
  `.set(nil)`, which is how `category: null` clears. Probed (Swift 6.4.4,
  Foundation `JSONDecoder`, 2026-12-15) with `{}`, `{"title":"A","category":null}`
  and `{"title":null}`: the synthesized `init(from:)` picked the overload
  and gave exactly those three results. **Named check for #439:** the same
  across modules (overload declared in CumulusCore, the type in an app
  module) and on Linux's swift-corelibs-foundation.
- **One type for a form and JSON: allowed, not offered.** Both take
  `Decodable`, so a type can be passed to either, but the rules differ (a
  form's blank is `nil`, an absent `Bool` false, dates `datetime-local`;
  JSON's are none of these). There is no `req.params` that reads whichever
  arrived. The API reads JSON only, so a form-encoded API call is a 415
  where Prose accepted it. Prose never ran in production (owner, 2026-12-15),
  so no client depends on that.

*Rails analogue:* `params` from a JSON body, `params.require(:x)`
(`ParameterMissing`, 400), `params.key?(:x)`.

*Rejected:*
- **A content-type-sniffing `req.params(T.self)`.** One call site with two
  sets of decoding rules, chosen by a header the client controls.
- **Optional fields for partial updates.** `decodeIfPresent` reads an absent
  key and `null` alike, so "clear the subtitle" and "leave it" are the same
  request.
- **A macro generating patch types.** More magic than it's worth for one
  update body.

### 4. `Group(errors: .json)`: every thrown error answers `{"error": …}` (question 4)

```swift
public enum ErrorFormat: Sendable, Hashable { case json }
// Group(before: …, formToken: .skip, errors: .json) { … }

/// The body every JSON error answers with; tests decode it.
public struct JSONErrorBody: Codable, Sendable, Equatable { public var error: String }
```

- **Group-level, inherited, no way back**, like `formToken: .skip`
  (`Routing/Group.swift:60-79`). `routes(_:)` wraps each such route's whole
  handler, outermost, the way `FormToken.guarding` wraps it
  (`Routing/Cumulus+Routes.swift:64-66`), so the param-parse 404, every
  filter's throw and the action's throw are caught. `Accept` is not
  consulted: `*/*`, none and `text/html` all get JSON.
- **The body is exactly `{"error": "<message>"}`**, Prose's shape, never
  Vapor's `{"error": true, "reason": …}`. The status and the error's
  headers (`Retry-After`) are kept.

  | Thrown | Status | `error` |
  |---|---|---|
  | `JSONBodyError`, `FormError` | theirs | their fixed reason |
  | any `DecodingError` not from `req.json` | 400 | "The request body could not be read." |
  | `ModelNotFound<Post>` | 404 | "Post not found" |
  | `ValidationFailed<M>` | 422 | `fullMessages` as one sentence ("A, B, and C"), Rails' `to_sentence` |
  | any other `AbortError` (`Abort`) | its status | its `reason` |
  | anything else | 500 | "Internal server error" |

- `ModelNotFound` and `ValidationFailed` live in CumulusData, which
  CumulusCore cannot see (ADR 0013 §4). They conform to a **`package`**
  protocol CumulusCore declares (status and message), so the mapping is
  not app-visible API. `ModelNotFound`'s `reason` prints its filter
  (`CumulusData/ModelNotFound.swift:33-34`); the JSON message does not, as
  it holds the scope's conditions. Prose's "Couldn't find Post with …" is
  not kept.
- **A 500 never shows the error, in any environment.** Vapor's middleware
  writes `String(describing: error)` outside release
  (`Middleware/ErrorMiddleware.swift:39`); this wrapper does not.
- **Logging:** the wrapper returns a response, so it logs the error itself,
  as Vapor's `report(error:)` does, with method and path. It never logs a
  header.
- **What stays outside the wrapper:** a URL no route matches, and Vapor's
  413 for an oversized body (raised while the body is collected, before
  the handler). Those keep ADR 0039's rule. Rails' API routing errors are
  HTML pages too. The form-token 422 is returned, not thrown, and stays
  ADR 0032's fixed page.
- `cumulus routes` gains an `errors: json` mark beside `formToken: skip`.

*Rails analogue:* `rescue_from … render json: { error: … }` in
`Api::V1::BaseController`.

*Rejected:*
- **Changing ADR 0039 so `*/*` prefers JSON.** Every `curl` of an HTML page
  and every crawler would get JSON errors.
- **A typed `APIError` thrown by actions, nothing at group level.** A
  `ModelNotFound`, a filter's `Abort` and a param 404 would still answer
  HTML to `*/*`.

### 5. The bearer filter, the token model and the digest lookup are app code (question 5)

Cumulus adds nothing for bearer auth. Vapor already parses the header:
`req.headers.bearerAuthorization` returns the token when the header is two
space-separated parts and the first is `bearer` in any case
(`Authentication/BearerAuthorization.swift:16-30`); `BeforeFilter`'s own
example reads it (`Routing/BeforeFilter.swift:12-16`). `RequireAPIToken`,
`ApiToken`, `digest`, `generate` and `touchUsage` are prose-swift code in
#462/#463, as identity is app code (ADR 0029 decision 3).

- **Lookup by digest, no comparison in Swift.** The raw token is hashed and
  found by an indexed equality match (`tokenDigest`, unique), as for the
  magic link (ADR 0041 decision 2). A database read yields no working
  token.
- **Only the header.** `?access_token=` is never read: nothing reads it.
  The query string is logged (Vapor's error report logs `url.string`,
  `ErrorMiddleware.swift:44-47`), which is one more reason never to accept
  it.
- **The API group resumes no session.** Its filters are `RateLimit` and
  `RequireAPIToken` only, so an admin's session cookie alone is a 401. That
  is what makes `.skip` safe here: a cross-site page cannot set
  `Authorization`, and the cookie it can send is never read.
- **`Current.user` is the same `RequestLocal`** the admin sets, so
  `Post.editable(by: Current.user.value)` serves both.

**#439's criterion "skipping the form token is allowed only on a group that
requires bearer auth" cannot be enforced as written:** the Stripe and
SendGrid webhooks (signature) and one-click unsubscribe (signed link, ADR
0041 decision 4, ADR 0044) skip it with other credentials. The rule this ADR
states instead, and #439 pins with a test: **no filter under `.skip` may
authenticate from a cookie.** The framework cannot see what a filter reads
(identity is app code), so the test is per app group: the fixture's API
group with a valid session cookie and no `Authorization` answers 401.

*Rails analogue:* `authenticate_with_http_token`, `before_action`.

*Rejected:*
- **A framework `BearerAuthenticator` protocol** (#439's sketch). It wraps
  one `guard` around a header Vapor already parses. More magic than it's
  worth.
- **Vapor's `AsyncBearerAuthenticator` and `req.auth`.** It is middleware
  beside the filter chain, with its own `Authenticatable` identity, which
  ADR 0029 decision 3 dropped.
- **A generator for API tokens.** One app needs them.

### 6. `RateLimit` is a Mongo-backed `BeforeFilter` in CumulusData (question 6)

The ledger fences rate limiting to Prose's three call sites and puts the
shared limiter in draft 12 (#439), so it belongs here.

```swift
public struct RateLimit: BeforeFilter {
    /// At most `limit` requests from one client IP per fixed window of
    /// `period`, counted under `name`. Rails `rate_limit to:, within:, name:`.
    public init(_ limit: Int, per period: Duration, name: String)
}

Group(before: RateLimit(60, per: .seconds(60), name: "api"), RequireAPIToken(), formToken: .skip, errors: .json) { … }
Group(before: RateLimit(60, per: .seconds(60), name: "mcp"), RequireAPIToken(), formToken: .skip, errors: .json) { … }
Group(before: RateLimit(300, per: .seconds(60), name: "activitypub_inbox"), formToken: .skip) { … }
```

- **In CumulusData**, because it needs the database and CumulusCore does
  not depend on it (`Package.swift:47-55`).
- **Store:** a framework collection `cumulus_rate_limits`, registered with
  `registerFrameworkModel` as `cumulus_jobs` is
  (`CumulusQueue/JobQueue.swift:70`), one document per window:
  `{_id: "<name>:<ip>:<window index>", count, expiresAt}`. One
  `findAndModify` with `upsert`, `$inc: {count: 1}` and
  `$setOnInsert: {expiresAt: <window end>}`, returning the new document:
  MongoKitten's `findOneAndUpsert(where:replacement:returnValue: .modified)`
  sets `update` and `upsert: true` on the command
  (`MongoKitten/CollectionHelpers/Collection+FindAndModify.swift:73-82`).
  **Named check for #439:** that an operator document passed as
  `replacement` is applied as an update (the server accepts operators in
  `findAndModify.update`; MongoKitten's label says replacement).
- **TTL index** on `expiresAt` with `expireAfterSeconds: 0`. CumulusData's
  `Index` cannot declare one today, and `IndexPlan` treats
  `expireAfterSeconds` as an inexpressible option
  (`CumulusData/IndexPlan.swift:129-133`). #439 adds a `package` TTL
  option to `Index` and teaches the plan to compare its value, so
  `App db prepare` creates it like every other index. The window index is
  in the key, so a document the TTL monitor has not yet removed (it runs
  about once a minute) is never read again; correctness does not depend on
  its timing.
- **Fixed window.** Window index = `floor(now / period)`. Request n+1 in a
  window is `Abort(.tooManyRequests, headers: ["Retry-After": <seconds to
  the window's end>])`; the next window starts from zero. As with Rails'
  cache counter, a client can send up to 2n across a boundary. Rails sends
  no `Retry-After`; it costs one header and tells a client when to retry.
- **Shared across processes**: the count is in Mongo, so two
  `Application`s on one database (a deploy's old and new container
  overlapping) share it.
- **One counter per `name`**, not per controller. Rails scopes by
  `controller_path`, so Prose's API allowed 60 a minute *per API
  controller*; here the whole API shares 60. Stricter, simpler, and Prose
  never ran in production.
- **Concurrent first hits** on one key can race two upserts. **Named check
  for #439:** whether the server retries the duplicate-key upsert on `_id`
  itself (MongoDB 4.2+ does for equality matches on a unique index, per its
  documentation, not probed here); if not, the filter retries once on
  error 11000. Test `rateLimitConcurrentFirstHits`.
- **Order matters, and is the app's:** `RateLimit` is listed before the
  auth filter so unauthenticated requests count, as Prose's comment says.
- **The key's IP is `req.clientIP`** (below). With no address at all (the
  in-memory tester sets `remoteAddress: nil`,
  vapor `VaporTestUtils/TestingApplication.swift:128-136`) the IP part is
  `unknown`, one shared bucket. A full IPv6 address is the key, as in
  Rails; a client rotating within its /64 is not throttled together.
- **If Mongo fails**, the filter throws and the request is a 500: it fails
  closed, as the API's own queries would.
- **Clock:** the wall clock; a `package` initializer takes `now:` for
  CumulusData's tests. ADR 0040 runs one server process, so app clocks do
  not disagree.

**The client IP:**

```swift
public struct TrustedProxies: Sendable {
    /// Comma-separated addresses and CIDR ranges: "172.16.0.0/12, 10.0.0.5".
    public init(_ list: String) throws(TrustedProxiesError)
}
// app.cumulus.trustedProxies (default: none)
// req.clientIP: String?   Rails `request.remote_ip`
```

- In CumulusCore (`req.clientIP` is used by `RateLimit`, `touchUsage` and
  the session's IP).
- **Vapor's `req.peerAddress` is not used:** it returns the first
  `Forwarded` `for=` or the whole `X-Forwarded-For` header from any peer,
  with no trust check (vapor `Request/Request.swift:81-99`), so any
  client can choose its rate-limit key.
- **The rule:** when the socket peer (`req.remoteAddress`) is not a trusted
  proxy, it is the client and every forwarding header is ignored. When it
  is, `X-Forwarded-For` (every line, comma-split, trimmed) is walked from
  the right, skipping trusted entries; the first untrusted entry is the
  client, the leftmost if all are trusted; an unparsable entry stops the
  walk and the last good hop wins. Rails' `RemoteIp` walks the same way.
  `Forwarded` is not read; #477's proxy sets `X-Forwarded-For`
  (**named check for #477** against kamal-proxy's documentation).
  IPv4-mapped IPv6 (`::ffff:a.b.c.d`) is normalised before matching.
- **Default: trust nothing.** Rails trusts private ranges by default
  (actionpack `remote_ip.rb:40-50`); here a container neighbour on a
  private network would then be trusted, so the deploy names its proxy.
  kamal-proxy reaches the app over the Docker network, so the peer is not
  loopback; #477 sets `TRUSTED_PROXIES`.
- Parsing addresses uses NIO's `SocketAddress(ipAddress:port:)`
  (`NIOCore/SocketAddresses.swift:375`); the CIDR match is a byte mask in
  Cumulus. No new dependency.

*Rails analogue:* `rate_limit to:, within:, name:` (Rails 8),
`request.remote_ip`, `config.action_dispatch.trusted_proxies`.

*Rejected:*
- **An in-process counter.** Simpler, and ADR 0040 runs one process, but
  a restart resets it and a deploy's overlapping containers count apart;
  the ledger asked for the shared Mongo limiter. The cost of Mongo is one
  `findAndModify` per limited request.
- **A general cache store to count in.** ADR 0068 built none, and a
  counter needs `$inc`, not get/set.
- **A sliding window** (a log of timestamps per client). Rails' limiter is
  a fixed window; nothing in Prose needs smoother limits.
- **Rate-limit middleware outside the route table.** It could not be
  declared per group, and Prose's three limits differ.

### 7. Pagination headers are app code (question 7)

`X-Total-Count` and `Link` are written in #463 with `Query`'s `count`,
`skip` and `limit` and `baseURL.absolute` (ADR 0050), as shown above. One
endpoint (posts index) pages in Prose's API; MCP's list tools take their
own arguments. A framework helper waits for a second consumer (CLAUDE.md,
prime directive 2). `RoutePath.query` takes a literal list, so the helper
names the filters it keeps, which is also what Prose's
`request.query_parameters.merge` amounts to for this action.

### 8. Browser JSON stays inside the form-token check (question 8)

- `lib/request.js` sends `X-CSRF-Token` on every call, and `FormToken`
  accepts that header for any body (`Security/FormToken.swift:39-45,64-70`).
  So every browser JSON endpoint stays in its usual group, token checked.
  A JSON body's `authenticity_token` key is never read: only a URL-encoded
  body's field counts.
- A request without the header is the fixed 422 page (ADR 0032 decision
  2); `requestJSON` then fails on `response.json()`, as Prose's does on
  Rails' HTML `InvalidAuthenticityToken` page.
- **In tests:** `TestBrowser.headers` already carries `X-CSRF-Token`
  (`CumulusTesting/TestBrowser.swift:82-94`). #439 adds
  `TestBrowser.jsonHeaders`: `headers` plus `Accept: application/json`,
  what `requestJSON` sends.

### 9. Which browser endpoints need #439 (acceptance criterion 4)

The rule: **bodies stay URL-encoded unless they are nested; answers that
have no HTML page or redirect beside them are `JSONResponse`.** The
`json:` twin (ADR 0063 decision 6) stays for a form that also has an HTML
answer: autosave (#403).

| Draft | Body | Answer | Needs #439 |
|---|---|---|---|
| 17 (#444) tag create | `URLSearchParams` `name=…` → `req.form` | `JSONResponse` 200 `{id, name, slug}`, `.status(.unprocessableEntity, {errors})` | **Yes**: the twin's `.invalid` needs a rendered page, and tag create has none |
| 19 (#446) reorder | `URLSearchParams` `location=…&ids[]=…` → `req.form` (arrays decode, `FormDecodingTests.swift:176`) | `JSONResponse.noContent` (Prose's 204) | **Yes**: `sortable_controller.js` sends no `Accept`, so `fetch`'s `*/*` gets the twin's 303, which `fetch` follows into a full render of the admin index |
| 25 (#452) embeds | `URLSearchParams` `url=…` → `req.form` | `JSONResponse` 200 `{sgid, html}`, 422 `{error}` | **Yes**: same as 17, no page for `.invalid` |
| 38 (#465) passkeys | `options`: none; `verify`: nested credential → `req.json` | `JSONResponse` | **Yes** (already blocked by #439) |
| 44 (#471) handle check | query string on a `GET` | `JSONResponse.ok({available})` | Already blocked by #439; a Vapor `Content` would also work on a `GET` |
| 45 (#472) reading list | `URLSearchParams` `post_id=…`, `post_ids[]=…` → `req.form` | `JSONResponse` 201/200, 404, 422; `errors: .json` group for the 401 | **Yes** (already blocked by #439) |

Only 38 sends JSON; the others keep `URLSearchParams` as autosave does,
and their JavaScript changes only the body line.

### 10. Body size: `.acceptingBody(upTo:)`, collected after the filters (question 9)

ADR 0069 decision 4 keeps the 1 MiB collected default
(`Routing/Cumulus+Routes.swift:103-109`), adds `.acceptingUploads(upTo:)`
for multipart (spooled to disk, read before the filters because a browser
form's token is in the body), and leaves MCP's 16 MiB JSON to this ADR.

```swift
// draft 37 (#464): Prose's MAX_REQUEST_BYTES (mcp/sessions_controller.rb:12-14)
Group(before: RateLimit(60, per: .seconds(60), name: "mcp"), RequireAPIToken(), formToken: .skip, errors: .json) {
    PostRoute("mcp", Mcp.SessionsController.handle).acceptingBody(upTo: "16mb")
}
```

- **The REST API's JSON bodies keep 1 MiB.** A Markdown post fits.
- **`.acceptingBody(upTo: ByteCount)`** on the same route values 0069
  names (`Resources`, `Resource`, `PostRoute`, member routes). The route
  registers `body: .stream`, and its handler runs **the filters first, then
  collects the body** with `req.body.collect(max:)`, then the action.
  `collect` stores the buffer in the request
  (vapor `Request/Request+Body.swift:42-48`), so `req.json`, `req.content`
  and `req.body.data` work in the action as on any route. Over the limit is
  Vapor's `Abort(.payloadTooLarge)` (`Request+BodyStream.swift:96-98`; its
  test is `>= max`, so Cumulus passes the limit plus one: **named check**).
- **Why after the filters:** a bearer token and a client IP are headers, so
  `RateLimit` and `RequireAPIToken` decide before a byte of the body is
  read. An unauthenticated or throttled request is refused with its body
  unread; only an authenticated client within its 60 a minute can make the
  server hold 16 MiB. That is the bound 0069's upload routes cannot have
  (their token is in the body) and this one can.
- **It boots only inside `formToken: .skip`**, refused otherwise with a
  `RouteError`, as `PostRoute` is (ADR 0044): the form-token check runs
  before the filters and may read a URL-encoded body, so a token-checked
  route cannot defer collection. A filter on such a route sees no body
  (`req.body.data` is `nil`); the doc comment says so.
- **Named check:** what Vapor 4.122.1 does with the unread body of a
  request answered early (a 401 or 429 before `collect`): drain it or close
  the connection. Either is acceptable; a test pins that the next request
  on a new connection works.
- **The API's `POST /api/v1/assets`** takes multipart `file` under 0069's
  `.acceptingUploads(upTo: "10mb")`. Its base64 `data` form is a JSON body
  on that route. 0069 collects a URL-encoded body on an upload route up to
  1 MiB; **this ADR asks 0069 to treat a JSON body the same way**, so a base64 image over about 750 KB is a 413 and a client sends
  multipart instead. Prose accepted either at any size; no client depends
  on it (Prose never ran in production). MCP's `upload_asset`, which has
  only the base64 form, keeps 16 MiB through `acceptingBody`.

*Rejected:*
- **A 16 MiB collected limit before the filters.** An anonymous client could
  make the server buffer 16 MiB per request, uncounted by `RateLimit`.
- **Spooling JSON to disk like 0069's uploads.** The JSON-RPC body is parsed
  whole anyway, so it ends in memory after the spool.

### 11. Showing a raw secret once: the Turbo Stream answer (the #462 mechanism)

- **The token is in exactly one response**, the 200 Turbo Stream answering
  the create POST (ADR 0063's `.stream`). It is never stored, never in a
  cookie (signed cookies are readable, ADR 0029 decision 2), never in the
  flash and never logged. The page after a reload shows only the prefix.
- **The reveal element carries `data-turbo-temporary`**, so Turbo's
  snapshot cache (a Back navigation) does not keep it.
- **Without Turbo** (JavaScript off, or a client without the stream
  `Accept`) the fallback is the 303 with the alert above. The token exists
  but was never shown; the alert says to revoke it. The admin needs
  JavaScript for the editor anyway, so this is the rare path, and nothing
  secret leaks on it.
- No framework change. #469 (outgoing webhooks) may reuse it for a
  signing secret.

  *Amended 2026-12-17 (#487): the stream answer carries
  `Cache-Control: no-store`, set by `FormOutcome.stream` for every stream
  answer (ADR 0063 decision 2).*

*Rejected:*
- **A short-lived server-side reveal record** (bound to the session,
  deleted on first read). It stores the raw secret, if briefly, in every
  backup taken meanwhile.
- **An encrypted flash cookie.** New cryptography in CumulusCore for one
  message; ADR 0073's encrypted fields are for stored records, not
  cookies.
- **Answering the POST with a 200 page.** ADR 0027 decision 4 forbids it,
  and Turbo shows it as an error.

### 12. Testing (question 10)

CumulusTesting gains `TestBrowser.jsonHeaders`. Everything else uses
Vapor: `headers.bearerAuthorization = BearerAuthorization(token:)` (the
setter, `BearerAuthorization.swift:31-37`),
`content.encode(_, as: .json)` for a body, `res.content.decode(T.self)` to
read an answer, and `JSONErrorBody` for an error. The fixture app gets one
bearer-protected JSON group (a fixture token filter written as an app
would, with a rate limit of 3), exercised end to end.

## Threats and the test for each

| Threat | Behaviour | Test (#439 unless noted) |
|---|---|---|
| Unknown or revoked token | 401 "Invalid API token"; nothing written | `bearerAuthCases`, `revokedTokenWritesNothing` (a create with a revoked token leaves the count unchanged) |
| Missing, `Basic …` or malformed header | 401 "Missing or invalid Authorization header" | `bearerAuthCases` |
| Token in the query string | never read: 401 | `bearerAuthCases` |
| Session cookie alone, cross-site | API group reads no cookie: 401 | `sessionCookieAloneIs401` |
| Token in logs | no header or token in any log line, on success, 401 and 500 | `bearerTokenNeverLogged` (captures the log handler, as `ErrorPagesTests` does) |
| Unauthenticated flood | counted before the token check; request 61 is 429 | `rateLimitCountsBeforeAuth`, `rateLimitWindow` |
| Spoofed `X-Forwarded-For` | ignored unless the peer is a trusted proxy | `spoofedForwardedForIgnored` (two different headers share one bucket), `clientIPTrustsOnlyConfiguredProxies` |
| Browser JSON without the form token | 422 fixed page, action not run | `browserJSONNeedsFormToken` |
| Large bodies from anonymous clients (MCP 16 MiB) | body collected only after `RateLimit` and the token check | `acceptingBodyCollectsAfterFilters` |
| Error text echoing input or internals | fixed messages; 500 generic in every environment | `jsonBodyErrors`, `apiErrorsAreJSON` |
| Raw API token at rest or in a cookie | digest only; shown in one stream answer | #462's tests |

## Rails analogue and the divergence

`ActionController::API`, `render json:`, `head :no_content`, `params` from
a JSON body, `authenticate_with_http_token`, `rescue_from`, Rails 8's
`rate_limit` and `request.remote_ip`. The differences:

- the body is a typed `Decodable`, so an unpermitted key is never read,
  and partial updates are typed `Patch` fields instead of `key?`;
- the answer is a typed value with its status, not a hash built per
  action, and a write action still cannot return a page;
- JSON errors are a group's property, not a `rescue_from` list per
  controller;
- bearer auth is app code over Vapor's header parser, no framework
  concern;
- the limiter counts in MongoDB, one counter per name rather than per
  controller, and trusts no proxy by default.

## What the implementation touches (#439)

- **CumulusCore:** `JSONResponse`, `WriteResponse` (and `FormOutcome`'s
  conformance); the write parameters of `Resources`, `Resource`,
  `NestedResources`, `NestedResource`, `Member`, `NestedMember`;
  `Request.json`, `JSONBodyError`, `Patch`; `Group(errors:)`,
  `ErrorFormat`, the JSON error wrapper, `JSONErrorBody`, the `package`
  error-message protocol; `.acceptingBody(upTo:)` and its `.skip`-only
  boot check (beside 0069's `acceptingUploads`, whichever lands second
  shares its `RouteEntry` limit field); `PendingRoute`/`RouteEntry` and `cumulus routes`
  for the `errors` mark; `TrustedProxies`, `app.cumulus.trustedProxies`,
  `Request.clientIP`.
- **CumulusData:** `RateLimit`, its framework model
  (`cumulus_rate_limits`), a `package` TTL option on `Index` and its
  `IndexPlan` comparison; `ModelNotFound` and `ValidationFailed` conform to
  the error-message protocol.
- **CumulusTesting:** `TestBrowser.jsonHeaders`.
- **CumulusFixtures:** one bearer JSON group.
- **The cumulus-conventions skill:** a "JSON APIs" section.
- **No new dependency.** SHA-256 is swift-crypto through Vapor's exports
  (`Exports.swift:4`); hex is Vapor's `Sequence<UInt8>.hex`
  (`Utilities/Bytes+Hex.swift:2`). No migration beyond the new
  collection's TTL index, which `App db prepare` creates.

**Tests #439 adds:** `jsonAnswerMatchesProseFormat`, `noContentHasNoBody`,
`writeActionsAcceptJSONResponse` plus a compile-fail fixture
(`create:` returning a page), `jsonBodyErrors` (415 for form, none and
`*/*`; 400 malformed, missing key named, `null` for a non-optional, a bad
enum value not echoed), `absentKeyLeavesFieldUntouched`, `apiErrorsAreJSON`
(each table row, with `Accept` absent, `*/*` and `text/html`; the 500 in
development), `jsonErrorsOnlyInsideTheGroup`, `bearerAuthCases`,
`revokedTokenWritesNothing`, `sessionCookieAloneIs401`,
`bearerTokenNeverLogged`, `rateLimitWindow`, `rateLimitCountsBeforeAuth`,
`rateLimitRetryAfter`, `rateLimitSharedAcrossProcesses`,
`rateLimitConcurrentFirstHits`, `rateLimitTTLIndexPrepared` (Mongo
integration, skipping cleanly without mongod), `clientIPIgnoresForwardedForByDefault`,
`clientIPTrustsOnlyConfiguredProxies`, `rightmostUntrustedHopWins`,
`ipv4MappedIPv6Normalised`, `spoofedForwardedForIgnored`,
`browserJSONNeedsFormToken`, `acceptingBodyCollectsAfterFilters` (a 401
and a 429 answered without reading the body; an authorized body over 1 MiB
and under the limit decodes; limit plus one is 413),
`acceptingBodyNeedsSkip`, and the fixture app's end-to-end bearer route.

**Named checks for #439:** `Patch`'s overload across modules and on Linux;
`findOneAndUpsert` with an operator document; the server's duplicate-key
upsert retry; `collect(max:)`'s `>= max` boundary; an early answer with an
unread streamed body.

## Out of scope

- The `ApiToken` model, the tokens admin and the reveal's markup (#462);
  the API's endpoints (#463); MCP's JSON-RPC transport (#464).
- Role checks on API writes: `Post.editable(by:)` (#483).
- A pagination helper (decision 7), a general cache store (ADR 0068),
  rate limiting beyond Prose's three call sites (ledger fence).
- OAuth, scopes, token expiry, API versions beyond the `v1` path, CORS:
  Prose has none.
- `WWW-Authenticate` on a 401: Prose sends none.

## Consequences

- **#439** builds decisions 1–4, 6, 8, 10 and 12 as listed. Its criterion
  "skipping the form token is allowed only on a group that requires bearer
  auth" is replaced by decision 5's rule and test. Its sketch's
  `BearerAuthenticator` is not built (decision 5).
- **#444, #446 and #452** gain #439 as a blocker and answer with
  `JSONResponse` (decision 9). #446's 200 `{}` twin becomes Prose's 204.
- **#462** shows the token with decision 11. **#463** writes pagination as
  decision 7. **#464** and **#473** use `RateLimit` as in decision 6.
- **#477** sets `TRUSTED_PROXIES` for kamal-proxy and checks that it sends
  `X-Forwarded-For`.
- **The session's IP:** prose-swift's `Session.init` and the auth
  generator's copy record `req.remoteAddress?.ipAddress`
  (`Sources/cumulus/AuthTemplate/app/models/Session.swift:40`), which
  behind the proxy is the proxy. Both switch to `req.clientIP` once #439
  lands (a generator change, so `CUMULUS_GENERATOR_BUILD=1 swift test
  --filter CumulusCLITests`).
- **ADR 0069** (#428): MCP's 16 MiB is `.acceptingBody(upTo:)` here
  (decision 10); 0069 is asked to collect a JSON body on an upload route
  as it collects a URL-encoded one (up to 1 MiB). **#464** declares
  `.acceptingBody(upTo: "16mb")` on its route.

## Amendment (2026-12-16): the reveal target is a plain wrapper

The sample under "Showing a new token once" and decision 11 put `data-turbo-temporary` on `TokenRevealed`'s root element, which is also the `token_reveal` stream target. Turbo removes every `[data-turbo-temporary]` element before it caches a page. After a Back navigation, Turbo restores the cached copy without a request, and that copy has no `token_reveal` element. The next create's `.replace("token_reveal", …)` then has no target: the secret is created and never shown, with no error. The #462 review reproduced this with vendored Turbo 8.0.23 (nwwatson/prose-swift#38).

The corrected markup keeps the stream target as a plain wrapper and marks the box inside it:

```html
<div id="token_reveal">
  <div data-turbo-temporary data-controller="clipboard" data-clipboard-text-value={ raw }>
    …the secret and the Copy button…
  </div>
</div>
```

Decision 11 stands as written: the element showing the secret is still kept out of Turbo's cache. Anything reusing the mechanism (#469's signing secret) uses this shape. The original text above is unchanged.
