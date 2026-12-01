---
title: "Design: form requests and responses — write routes, method override, Draft decoding, redirect/422 outcomes"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M2. Every admin write is a form POST. The flow is: decode only the
permitted fields, then redirect with a flash on success, or re-render
with 422 on failure. Prose's HTML branch lives in
`app/controllers/concerns/admin/editor_resource.rb` and
`admin/sessions_controller.rb`.

None of that exists yet:
- The route DSL is GET-only (`Get.swift`, `Resources.swift`, `Root.swift`).
- `Resources.init` takes only `index:`/`show:`, although ADR 0010 §1
  promises that "M2 adds `new`, `create`, `edit`, `update` and
  `destroy`".
- ADR 0006 deferred mixed outcomes: an action "cannot branch
  render-vs-redirect. M2's form flows pull that answer".

Already decided, not reopened here:
- ADR 0010 §5 designed `Namespace` as `static let admin =
  Namespace("admin")` plus `Resources(in: admin, …)` under
  `Group(before: RequireAdmin())`.

Related open issue: **#168**. `Root`/`Get` refuse an action that returns
`any AsyncResponseEncodable`. The outcome type chosen here should close
it or explain why it doesn't.

## App-developer API
A sketch to confirm or replace:
```swift
extension Post {
  struct Draft: FormDecodable {               // strong params: only these fields decode
    var title: String
    var subtitle: String?
    var slug: String?
    var status: Post.Status
    var publishedAt: Date?
    var metaDescription: String?
    var bodyHTML: String
  }
}

struct Admin.PostsController {
  func create(_ req: Request) async throws -> FormOutcome {   // name TBD
    let draft = try req.form(Post.Draft.self)                 // 400 on malformed, never 500
    var post = Post(draft: draft, author: req.currentUser)
    guard try await post.save(on: req.db) else {
      return .invalid(render(AdminPostsNew(post: post)))      // 422
    }
    return .redirect(to: Routes.adminPosts.edit(post.slug), notice: "Post created.")  // 303
  }
}
```

Questions the ADR must answer:
1. **CRUD verbs on `Resources`.** How the five actions join
   `Resources.init`, how their paths are derived (Rails':
   `/posts/new`, `/posts/:id/edit`), and how the typed path helpers grow.
2. **Method override.** HTML forms only send GET/POST; Rails uses
   `_method` plus Rack::MethodOverride, and Turbo's `data-turbo-method`
   relies on it. Middleware or router?
3. **Decoding into a `Draft`.** How a struct decodes from
   `application/x-www-form-urlencoded` and multipart bodies:
   - Vapor's `URLEncodedFormDecoder` is the obvious base. Does it handle
     Rails-style `post[title]`, or does Cumulus pick flat names?
   - Malformed or extra fields: ignored or 400?
   - Is "mass assignment impossible by construction" (PRD §4.3) met by
     `Draft` alone?
4. **The outcome type.** A render-or-redirect result:
   - the 303-after-POST and 422-on-invalid conventions Turbo 8
     requires (it ignores a 200 response to a form submission);
   - how it relates to #168;
   - how flash attaches, which needs a session (04).
5. **`Abort.redirect` from filters** (ADR 0010 §4 mentions it), used by
   `require_authentication`.

## Rails analogue / deliberate divergence
`resources`, strong params (`params.require(:post).permit(…)`),
`redirect_to … notice:`, `render :new, status: :unprocessable_entity`,
Rack::MethodOverride. The divergence is that strong params are a type
(`Draft`), not a runtime filter. Fields missing from the struct cannot be
assigned, and the compiler sees every field.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-form-requests-and-responses.md` is accepted and
      answers all five questions above, each with a rejected
      alternative.
- [ ] The ADR shows Prose's admin posts controller (index, new, create,
      edit, update, destroy) and sessions controller (new, create,
      destroy) in the chosen API.
- [ ] The ADR states Turbo 8's form-submission status requirements
      and cites the vendored Turbo version (ADR 0011 Decision 5).
- [ ] The ADR records how #168 is resolved: closed by this design, or
      left open with a reason.
- [ ] `needs-adr` is removed from drafts 09 and 10 once accepted.

## Tests
None. This is a design issue.

## Out of scope
- JSON responses: the autosave flow is not ported in M2 (see draft 20).
- File uploads beyond what multipart decoding gives for free; featured
  images are M5.
- Nested resources (`/posts/:id/versions`, M4).
