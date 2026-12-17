# 0063 — Turbo Stream responses: `TurboStream` values, `FormOutcome.stream`, negotiation by `Accept`

**Status:** accepted · 2026-12-15 · amends 0027 decision 4 (the outcome table)

Issue #389. M4's acceptance line is "comment/love flows work without full
page loads" (PRD §5). In Prose, every comment and love action, and the
subscribe form, answers `format.turbo_stream` and falls back to an HTML
redirect (`comments_controller.rb:12-45`, `loves_controller.rb:8-21`,
`subscriptions_controller.rb:5-16`). Cumulus has no stream type, and ADR 0027
left "another outcome, added then". #394 implements this ADR.

## What Prose actually does

A survey of `prose-rails/app` (2026-12-15):

- **Actions used:** `turbo_stream.replace` 14 times, `append` 3, `remove` 2.
  The M4 controllers use only `append` and `replace`. Both `remove`s are in
  admin AI code (M5).
- **Every stream answer has an HTML twin, and the twin is always a
  redirect**, with a flash on some of them. No stream action pairs with a
  rendered 422 page.
- **Stream answers are 200,** including the failure answers (the comment
  form replaced with its errors, the subscribe form with "Please enter a
  valid email address."). turbo-rails' `render turbo_stream:` has no other
  default.
- **Targets** are `dom_id`-style strings: `comments`, `comment_form`,
  `comment_<id>`, `edit_comment_<id>`, `love_button_<post id>`,
  `subscription_form`.
- **Autosave** (draft 16, #403) is the only JSON answer to a form: `{slug,
  url, edit_url}` on save, `{errors}` with a 422 on failure, an HTML redirect
  or 422 page otherwise (`concerns/admin/editor_resource.rb:22-34`).
- **Broadcasts** (`broadcast_*_to`, `turbo_stream_from`) are all admin and
  all M5 (AI chat, AI images, exports, membership tiers). No public page
  subscribes, and comments and loves are not broadcast.

## The surface

### The streams (CumulusView)

```swift
/// One `<turbo-stream>` element: an action, a target id and a template.
public struct TurboStream: Sendable {
    public static func append(_ target: String, _ content: some Template) -> TurboStream
    public static func replace(_ target: String, _ content: some Template) -> TurboStream
}
```

### The outcome (CumulusCore)

```swift
extension FormOutcome {
    /// Rails: respond_to { |f| f.turbo_stream { render turbo_stream: […] }; f.html { redirect_to … } }
    public static func stream(
        _ streams: TurboStream..., orRedirect path: RoutePath,
        notice: String? = nil, alert: String? = nil) -> FormOutcome
}

extension RoutePath {
    /// Rails: post_path(post, anchor: "comment_1") → `/posts/a#comment_1`
    public func anchor(_ id: String) -> RoutePath
}
```

### Comments (prose-swift, #399)

The route declarations are #391's (ADR 0064): comments nest under posts with
`create`, `update` and `destroy`; a love is a singular resource nested under a
post with `create` and `destroy`. Only the action bodies are this ADR's.
`Current.identity`, `Comment.editable(by:)`, the components and their props
are app code that #399 and #400 settle; what matters here is that every
answer is one `FormOutcome`.

```swift
struct CommentsController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        let post = try await Post.live.find(\.slug, slug, on: req.db)
        var comment = Comment(
            draft: try req.form(Comment.Draft.self), postID: post.id,
            identityID: Current.identity.value.id)
        do {
            try await comment.create(on: req.db)
        } catch let failed as ValidationFailed<Comment> {
            return .stream(
                .replace("comment_form", CommentForm(post: post, comment: comment, errors: failed.errors)),
                orRedirect: Routes.posts.path(post.slug), alert: "Your comment could not be saved.")
        }
        return .stream(
            .append("comments", CommentRow(comment: comment, post: post, viewer: Current.identity.value)),
            orRedirect: Routes.posts.path(post.slug).anchor("comment_\(comment.id.hexString)"))
    }

    func update(_ req: Request, slug: String, id: ObjectID) async throws -> FormOutcome {
        let post = try await Post.live.find(\.slug, slug, on: req.db)
        var comment = try await Comment.editable(id, in: post, by: Current.identity.value, on: req.db)
        comment.edit(body: try req.form(Comment.Edit.self).body)
        do {
            try await comment.save(on: req.db)
        } catch let failed as ValidationFailed<Comment> {
            return .stream(
                .replace(
                    "edit_comment_\(comment.id.hexString)",
                    CommentEditForm(post: post, comment: comment, errors: failed.errors)),
                orRedirect: Routes.posts.path(post.slug), alert: "Your comment could not be saved.")
        }
        return .stream(
            .replace(
                "comment_\(comment.id.hexString)",
                CommentRow(comment: comment, post: post, viewer: Current.identity.value)),
            orRedirect: Routes.posts.path(post.slug).anchor("comment_\(comment.id.hexString)"))
    }

    func destroy(_ req: Request, slug: String, id: ObjectID) async throws -> FormOutcome {
        let post = try await Post.live.find(\.slug, slug, on: req.db)
        var comment = try await Comment.deletable(id, in: post, by: Current.identity.value, on: req.db)
        try await comment.softDelete(on: req.db)
        return .stream(
            .replace(
                "comment_\(comment.id.hexString)",
                CommentRow(comment: comment, post: post, viewer: Current.identity.value)),
            orRedirect: Routes.posts.path(post.slug), notice: "Comment deleted.")
    }
}
```

### Loves (prose-swift, #400)

```swift
struct LovesController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        var post = try await Post.live.find(\.slug, slug, on: req.db)
        try await Love.add(post: post, identity: Current.identity.value, on: req.db)
        post = try await post.reloaded(on: req.db)  // loves_count, as Rails' @post.reload
        return .stream(
            .replace("love_button_\(post.id.hexString)", LoveButton(post: post, viewer: Current.identity.value)),
            orRedirect: Routes.posts.path(post.slug))
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
        var post = try await Post.live.find(\.slug, slug, on: req.db)
        try await Love.remove(post: post, identity: Current.identity.value, on: req.db)
        post = try await post.reloaded(on: req.db)
        return .stream(
            .replace("love_button_\(post.id.hexString)", LoveButton(post: post, viewer: Current.identity.value)),
            orRedirect: Routes.posts.path(post.slug))
    }
}
```

### Subscribe form (prose-swift, #398)

`create.turbo_stream.erb` becomes a component, `SubscribeSent`, because there
is no implicit template lookup by action name.

```swift
func create(_ req: Request) async throws -> FormOutcome {
    let signup = try req.form(Subscriber.Signup.self)
    do {
        try await Subscriber.subscribeOrSignIn(/* unchanged */)
    } catch is ValidationFailed<Subscriber> {
        return .stream(
            .replace("subscription_form", SubscribeForm(sourcePostID: signup.sourcePostID,
                                                        error: "Please enter a valid email address.")),
            orRedirect: Routes.root.path(), alert: "Please enter a valid email address.")
    }
    return .stream(
        .replace("subscription_form", SubscribeSent()),
        orRedirect: Routes.root.path(), notice: "Check your email for a sign-in link.")
}
```

### A request test (#394, and the ports)

```swift
try await app.testing().test(
    .POST, "posts/hello/comments", headers: browser.turboStreamHeaders,
    beforeRequest: { try $0.content.encode(["body": "Nice post"], as: .urlEncodedForm) }
) { res in
    #expect(res.status == .ok)
    #expect(res.headers.contentType == .turboStream)
    let streams = try RenderedTurboStreams(res.body.string)
    #expect(streams.map(\.action) == ["append"])
    #expect(streams[0].target == "comments")
    #expect(streams[0].html.contains("Nice post"))
}
```

The same request with `browser.headers` (no stream `Accept`) gets the 303
and its flash, which is how a test covers the JavaScript-off path.

## Decisions

### 1. `TurboStream` is a value in CumulusView, with the actions M4 uses

- `TurboStream.append(_:_:)` and `.replace(_:_:)` each hold an action, a
  target id and `any Template`. Nothing renders when the value is made.
- It renders as
  `<turbo-stream action="append" target="comments"><template>…</template></turbo-stream>`,
  the template's HTML written straight into the one `HTMLBuffer` (ADR 0004).
  The target goes through `HTMLBuffer.escaped`, as any attribute value does.
- **Only `append` and `replace`.** They are the two the M4 controllers use.
  `remove`, `prepend`, `update`, `before` and `after` are added when a port
  pulls one; each is one more case with the same rendering. `refresh` and
  custom actions stay out (#389's out-of-scope list).
- **The target is a `String`.** It is an element id the template wrote
  (`id="comment_{ comment.id.hexString }"`), and both sides are app code. A
  typed `dom_id` helper would have one caller per id and no check that the
  template wrote the same id, so it buys nothing.
- **Values, not a builder closure.** PRD §4.4 sketches
  `turboStream { $0.append("comments", CommentRow(…)) }`. A variadic list of
  values does the same with no `inout` closure, matches turbo-rails'
  `render turbo_stream: [a, b]`, and is plain data a test can inspect. This
  ADR replaces the PRD sketch.

### 2. The outcome carries both answers; `Accept` picks one

- `FormOutcome.stream(_:orRedirect:notice:alert:)` holds the streams and the
  redirect. The controller does not branch. Prose always supplies both
  answers, and PRD §4.4 promised "automatic `Accept` negotiation".
- **The stream answer** goes to a request whose `Accept` header names
  `text/vnd.turbo-stream.html` with a non-zero q. Turbo 8.0.23 adds it to
  `Accept` on every non-GET form submission (`requestAcceptsTurboStreamResponse`
  in the vendored file). Every other request, including one with JavaScript
  off and one with no `Accept`, gets the redirect.
- **It answers 200** with `Content-Type: text/vnd.turbo-stream.html;
  charset=utf-8`, success or failure. Turbo applies a stream at any status:
  its `turbo:before-fetch-response` listener takes the response by its
  content type and prevents the form's own handling. 422 would buy nothing,
  and Prose answers 200. A test tells success from failure by the streams.
- **The redirect answer** is exactly `.redirect(to:notice:alert:)`: a 303,
  with the flash written.
- No public `req.acceptsTurboStream`. No M4 action needs to branch, and a
  public test would invite the `respond_to` block this outcome replaces. It
  is added if a port finds an action that must.
- No `Vary: Accept`. These are answers to non-GET requests, which no shared
  cache stores.

*Amended 2026-12-17 (#487): the stream answer also carries
`Cache-Control: no-store`. It renders with one browser's form token and
answers a write (a `Get` may return it too, where no `Vary` is sent), so no
cache may keep it; ADR 0070 decision 11 shows a
secret in it. The 303, the 422 page and the JSON twin are unchanged. No new
API.*

*Rejected:* the controller branching on `req.acceptsTurboStream` and
returning one of two outcomes. Every Prose action would write the same `if`,
and forgetting the HTML branch compiles.

### 3. `FormOutcome` gains one case; a 200 page still doesn't compile

ADR 0027 decision 4's table becomes:

| Outcome | Stream request | Other requests |
|---|---|---|
| `.redirect(to:notice:alert:)` | 303 | 303 |
| `.invalid(rendered page)` | 422 page | 422 page |
| `.stream(_:orRedirect:notice:alert:)` | 200 stream | 303 |

`.stream` takes `TurboStream` values, never a `Rendered` page, so the 200
page mistake decision 4 guards against still does not compile. A 200 stream
is what Turbo expects from a form. `.redirect` and `.invalid` keep answering
the same way to a stream request: Turbo follows a 303 and renders a 422 page.

*Rejected:* `.invalid(stream:html:)`, the #389 sketch's failure case pairing
a stream with a 422 page. No Prose action answers that way; every failure
falls back to a redirect with an alert.

### 4. Streams render with the request's `RenderContext` and no layout

- Each template renders with
  `assets.renderContext(for:flash:csrfToken:)`, the call `Rendered` makes:
  asset paths, and the form token from the `form_token` cookie, so a form
  replaced by a stream (the comment form with its errors) still posts.
- **The flash is empty and is not consumed.** No page follows a stream, so a
  flash the browser carries is left for the next page that renders.
- **No layout.** The streamed templates are components. A page template
  that declares `@layout` would render its layout inside the `<template>`;
  nothing in the type system marks a template as a page, so this is
  documented on `TurboStream`, not checked.

### 5. `notice:` and `alert:` are for the redirect only

They are not refused on `.stream`, because the redirect uses them: Prose's
comment failure redirects with an alert, and the delete with a notice. The
stream answer ignores them and leaves `req.flash` alone. A stream shows a
message by putting it in the streamed markup, as Prose's
`create.turbo_stream.erb` does. Documented on `.stream`.

*Rejected:* refusing them at compile time with a second overload without
them. The redirect needs them.

### 6. JSON for autosave is a `json:` twin on `.redirect` and `.invalid`, built by #403

Autosave is decided here so `FormOutcome`'s shape is settled once, and built
by #403, its only consumer, as the framework step before its port:

```swift
return .redirect(
    to: Routes.adminPosts.editPath(post.slug), notice: "Post updated.",
    json: SavedPost(slug: post.slug, url: …, editURL: …))
// and
return .invalid(render(AdminPostsEdit(…)), json: ErrorList(errors: failed.errors.fullMessages))
```

- `json:` takes an `Encodable & Sendable` value. A request whose `Accept`
  ranks `application/json` above `text/html` (ADR 0039 decision 1's rule)
  gets it: 200 for `.redirect`, 422 for `.invalid`. Others get the redirect
  or the page.
- Prose answers 201 to the JSON create. Its one client, `autosave_controller.js`,
  reads only `response.ok`, so Cumulus answers 200 and does not add a status
  parameter.
- **Found for #403:** `autosave_controller.js` posts `FormData`, which the
  browser sends as `multipart/form-data`. `req.form` reads URL-encoded bodies
  only (ADR 0027 decision 3), so the port sends
  `new URLSearchParams(new FormData(form))` instead. That is app JavaScript,
  not a framework change.

*Rejected:* a separate JSON answer type for autosave. The action would
return one of two types, and the HTML and JSON answers come from the same
save.

### 7. Testing

- `TestBrowser.turboStreamHeaders`: `headers` plus Turbo's exact `Accept`,
  `text/vnd.turbo-stream.html, text/html, application/xhtml+xml`.
- `RenderedTurboStreams` in CumulusTesting reads a stream body back into
  `[(action: String, target: String, html: String)]`, the way `RenderedForm`
  reads a form. It reads the markup CumulusView writes; it is not a general
  HTML parser.
- `HTTPMediaType.turboStream`, so a test can compare `contentType`.

### 8. No WebSocket channel in M4

Every `broadcast_*_to` and `turbo_stream_from` in Prose is admin and M5. M4
needs no channel. The seed is on epic #22 (owner's decision 3 in the M4
ledger), beside AI chat, its first consumer.

*(ADR 0071: the broadcast channel is SSE; #440.)*

## Rails analogue and the divergence

`respond_to { |f| f.turbo_stream { render turbo_stream: turbo_stream.append(…) }; f.html { redirect_to … } }`,
turbo-rails' `turbo_stream` tag builder, and `post_path(anchor:)`. The
differences:

- the streamed template is a typed component, so a wrong prop is a compile
  error;
- there is no `create.turbo_stream.erb` lookup by action name;
- the action returns both answers and the framework picks one; there is no
  `respond_to` block to forget a branch of;
- a write action still cannot answer a 200 page.

## Tests #394 adds

- `TurboStream` rendering: append and replace markup, the target escaped
  (`"a\"b"` → `a&quot;b`), a template's HTML unescaped inside `<template>`,
  two streams in order.
- `.stream` with the stream `Accept`: 200, the content type, the body.
- `.stream` without it (no `Accept`, a browser's `Accept`, `*/*`): 303 to the
  path, notice and alert in the flash.
- `.stream` with the stream `Accept` leaves an incoming flash unconsumed, and
  the next rendered page shows it.
- A streamed template sees the request's form token (`context.csrfTokenField`
  non-empty) and asset paths.
- `.redirect` and `.invalid` answer a stream request as before.
- `RoutePath.anchor`: `/posts/a#comment_1`, after a query string, and
  percent-encoding of characters outside the fragment set.
- `RenderedTurboStreams` reads what `TurboStream` writes, and throws on a body
  that isn't streams.
- A request test through `NestedResources` `create` with
  `turboStreamHeaders`, so the form token check and the stream answer are
  covered together.

## Consequences

- **#394:** `TurboStream` (CumulusView), `FormOutcome.stream`,
  `RoutePath.anchor`, `HTTPMediaType.turboStream`, `TestBrowser.turboStreamHeaders`
  and `RenderedTurboStreams`. No new dependency, no migration.
- **#403:** `json:` on `.redirect` and `.invalid`, and the `URLSearchParams`
  change in its JavaScript.
- **#398, #399, #400** write their actions as shown above.
- **PRD §4.4's `turboStream { $0.append(…) }` sketch** is replaced by
  decision 1's values.
- ADR 0027's outcome table is amended by decision 3; the rest of 0027 stands.
