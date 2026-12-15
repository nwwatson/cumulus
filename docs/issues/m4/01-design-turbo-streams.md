---
title: "Design: Turbo Stream responses — builders, Accept negotiation, and the write-action outcome"
labels: [complexity:high, area:core, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M4. PRD §5's acceptance line is "comment/love flows work without full page
loads". In Prose, every comment and love action answers
`format.turbo_stream` (`comments_controller.rb:14,19,28,33,43`,
`loves_controller.rb:9,19`), and so does the subscribe form
(`subscriptions_controller.rb:6,11`, fenced to M4 by ADR 0041's table).

Cumulus has no stream type. `FormOutcome` has two cases, `.redirect`
(303) and `.invalid` (422). ADR 0027 says "M4's Turbo Stream replies will
need another outcome, added then". PRD §4.4 sketches
`turboStream { $0.append("comments", CommentRow(...)) }`.

This is new app-developer API with no ADR, so `/design-api` runs first.

## App-developer API
To be settled by `/design-api`. Starting sketch:
```swift
func create(_ req: Request, _ slug: String) async throws -> FormOutcome {
    let post = try await Post.live.find(slug: slug, on: req.db)
    guard let comment = try await saveComment(req, on: post) else {
        return .invalid(
            stream: { $0.replace("comment_form", with: CommentForm(post: post, errors: …)) },
            html: render(PostsShow(…)))
    }
    return .stream({ $0.append("comments", CommentRow(comment: comment)) },
                   orRedirect: Routes.posts.path(post.slug) + "#comment_\(comment.id.hexString)")
}
```

The ADR must decide:
1. **Where the builder lives.** CumulusView, as `TurboStream`, holding
   `append`, `prepend`, `replace`, `update`, `remove`, `before` and
   `after` actions. Each takes a target id and a `Template`, renders it
   into an `HTMLBuffer`, and wraps it in `<turbo-stream action=… target=…><template>…</template></turbo-stream>`.
   The target id is escaped as an attribute value.
2. **Negotiation.** Rails' `respond_to` picks the format from the `Accept`
   header. Decide whether the outcome carries both answers (stream plus
   fallback) and picks by `Accept: text/vnd.turbo-stream.html`, or whether
   the controller branches on `req.acceptsTurboStream`. Prose always
   supplies both answers. Answer with
   `Content-Type: text/vnd.turbo-stream.html; charset=utf-8` and a 200
   status, or a 422 status for the invalid stream.
3. **The outcome.** Decide which cases `FormOutcome` gains, so that a 200
   page answer to a form still does not compile (ADR 0027 decision 4).
   Turbo accepts a 200 stream answer to a form.
4. **Render context.** A stream's templates render with the request's
   `RenderContext` (form token, asset paths). They have no layout.
5. **Flash.** A stream answer leaves no flash, because no page follows
   it. Decide whether `notice:` is refused at compile time on a stream
   case or ignored with a documented reason.
6. **JSON for autosave.** Draft 16 (autosave, owner's call) needs a
   write action to answer JSON `{slug, url, edit_url}` or a 422
   `{errors}` (`concerns/admin/editor_resource.rb:22-34`). Decide whether
   that is a `FormOutcome` case too, or out of this ADR. If draft 16 is
   dropped, say so and leave it out.
7. **Testing.** Decide how `TestBrowser` sends a stream request and how a
   test reads the actions back (action, target, rendered HTML).
8. **WebSocket broadcasts are out.** Every `broadcast_*_to` in Prose is
   admin-only and M5 (AI chat, AI images, exports, membership tiers). No
   public page subscribes, and comments and loves are not broadcast. The
   ADR records that M4 needs no channel (see the ledger).

## Rails analogue / deliberate divergence
`respond_to { |f| f.turbo_stream { render turbo_stream: turbo_stream.append(…) }; f.html { redirect_to … } }`
and turbo-rails' `turbo_stream` tag builder. The divergence is that the
streamed template is a typed component, so a wrong prop is a compile
error. There is no implicit `create.turbo_stream.erb` lookup by action
name.

## Acceptance Criteria
- [ ] An ADR (0063 or the next free number) is accepted. It answers
      questions 1–8 and amends ADR 0027's outcome table.
- [ ] The ADR shows the comment create, update and destroy actions and
      the love create and destroy actions as they would be written in
      prose-swift.
- [ ] The ADR names the tests that the implementation issue (draft 06)
      must add.

## Tests
None. This is a design issue; draft 06 carries the tests.

## Out of scope
- Turbo Streams over WebSocket (the Action Cable analogue). No M4 page
  needs it, so it is proposed for M5 with AI chat.
- Turbo Frame helpers. A frame is plain HTML, and the frame request header
  is already read in prose-swift (`PostsController.swift:56`).
- Morphing (`refresh` action), and `turbo_stream.action` with custom
  actions.
