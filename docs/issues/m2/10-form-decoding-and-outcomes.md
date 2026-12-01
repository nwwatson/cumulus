---
title: "Controllers: decode forms into Draft structs; render-or-redirect outcomes with 303/422"
labels: [complexity:high, area:core, kind:feature, needs-adr]
depends_on: [02-design-form-requests-and-responses, 09-routes-crud-verbs-namespace]
---
## Milestone & why now
M2. Every admin write follows the same flow:
1. Decode only the permitted fields.
2. Save.
3. On success, redirect with a notice, as a 303 so that Turbo follows it.
4. On failure, re-render the form with 422.

The 422 is required too: Turbo 8 ignores a 200 response to a form
submission. In Prose this is `admin/editor_resource.rb`'s HTML branch
and `sessions_controller.rb`. ADR 0006 explicitly deferred
"render-vs-redirect" branching to M2's forms. A filter's
`Abort.redirect` (ADR 0010 §4) is how `require_authentication` sends a
user to the login page.

## App-developer API
Per ADR 02. The placeholder:
```swift
func update(_ req: Request, slug: String) async throws -> FormOutcome {
  var post = try await Post.find(\.slug, slug, on: req.db)
  post.apply(try req.form(Post.Draft.self))
  guard try await post.save(on: req.db) else { return .invalid(render(AdminPostsEdit(post: post))) }
  return .redirect(to: Routes.adminPosts.edit(post.slug), notice: "Post updated.")
}
```

## Rails analogue / deliberate divergence
`params.require(:post).permit(…)`, `redirect_to …, notice:`,
`render :edit, status: :unprocessable_entity`. The divergence: strong
params are a type, so mass assignment is impossible by construction
(PRD §4.3).

## Acceptance Criteria
- [ ] `req.form(T.self)` decodes urlencoded and multipart bodies into a
      `Draft`. Body fields that are not on the `Draft` are ignored and
      cannot reach the model; a test posts `role=admin` to a User
      draft without `role`.
- [ ] Malformed input (a wrong type, or a missing required field) is a
      400 with a typed error, never a 500, and never a partially
      applied model.
- [ ] Optional fields: an empty string becomes nil where the ADR says
      so. This matters for `publishedAt` and `slug`, where blank means
      auto-generate.
- [ ] A redirect outcome after a non-GET request responds 303 with
      `Location` set to the typed path helper. An invalid outcome
      responds 422 with the rendered body.
- [ ] `Abort.redirect(to:)` thrown from a `BeforeFilter` produces a 303
      (or the status ADR 02 picks), and the action does not run.
- [ ] #168 is closed by this work, or its remaining scope is restated
      on the issue, as ADR 02 records.

## Tests
VaporTesting request tests: decoding (happy, extra field, malformed,
blank-to-nil), each outcome's status and headers, and the filter
redirect.

## Out of scope
- Flash storage (11): this issue's `notice:` argument is wired there.
- JSON responses.
- File uploads.
