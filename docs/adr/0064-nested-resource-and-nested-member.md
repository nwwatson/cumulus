# 0064 — Nested routes, part two: `NestedResources` gains `index`, `show` and `update`; `NestedResource` and `NestedMember`

**Status:** accepted · 2026-12-15 · extends 0057 · leaves 0010, 0027, 0037 unchanged

Issue #391. Found by the M4 expansion survey (docs/issues/m4/README.md).

## Pulling need (M4)

Prose's `config/routes.rb`:

```ruby
resources :posts, only: [ :index, :show ], param: :slug do
  resource :love, only: [ :create, :destroy ]                  # #400
  resources :comments, only: [ :create, :update, :destroy ]    # #399
end

namespace :admin do
  resources :posts do
    resources :post_versions, only: [ :index, :show, :create ] do   # #397
      member do
        post :restore
      end
    end
  end
end
```

- `LovesController#create`/`#destroy` act on the signed-in identity's love
  for `params[:post_slug]`. There is no love id in the URL: `button_to
  post_love_path(post), method: :delete` (`loves/_button.html.erb`).
- `CommentsController#update` edits `params[:id]` under the post, from
  `form_with url: post_comment_path(post, comment), method: :patch`
  (`comments/_edit_form.html.erb`).
- `Admin::PostVersionsController#index` and `#show` render fragments for a
  lazy turbo-frame on the editor (`render layout: false`); `#restore` loads
  `params[:id]` under the post and redirects to `edit_admin_post_path`.

ADR 0057 gave Cumulus `NestedResources` with `create` and `destroy`, and
`Member` under a `Resources`. It cannot declare any of the three shapes
above: `update`, `index` and `show` are missing from `NestedResources`;
there is no singular nested resource; and `Member` takes only a
`Resources`.

## The surface

```swift
// prose-swift: app/config/routes.swift
extension Routes {
    static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)

    /// `POST /posts/:slug/love` and `DELETE /posts/:slug/love`. Rails analogue:
    /// `resources :posts do resource :love, only: [:create, :destroy] end`,
    /// `post_love_path(post)`.
    static let love = NestedResource(
        "love", under: posts,
        create: LovesController.create,
        destroy: LovesController.destroy)

    /// `POST /posts/:slug/comments`, `PATCH`/`PUT`/`DELETE /posts/:slug/comments/:id`.
    /// Rails analogue: `resources :comments, only: [:create, :update, :destroy]`
    /// nested under posts; `post_comments_path(post)`, `post_comment_path(post, comment)`.
    static let comments = NestedResources(
        under: posts, param: "id",
        create: CommentsController.create,
        update: CommentsController.update,
        destroy: CommentsController.destroy)
}

// prose-swift: app/config/admin_posts_routes.swift
extension Routes {
    static let adminPosts = Resources(in: admin, param: "slug", index: …, new: …, create: …,
                                      edit: …, update: …, destroy: …)

    /// `GET  /admin/posts/:slug/post_versions`
    /// `POST /admin/posts/:slug/post_versions`
    /// `GET  /admin/posts/:slug/post_versions/:id`
    /// Rails analogue: `resources :post_versions, only: [:index, :show, :create]`.
    static let adminPostVersions = NestedResources(
        under: adminPosts, param: "id",
        index: Admin.PostVersionsController.index,
        create: Admin.PostVersionsController.create,
        show: Admin.PostVersionsController.show)

    /// `POST /admin/posts/:slug/post_versions/:id/restore`. Rails analogue:
    /// `member { post :restore }`, `restore_admin_post_post_version_path(post, version)`.
    static let restoreAdminPostVersion = NestedMember(
        of: adminPostVersions, post: "restore", Admin.PostVersionsController.restore)
}

// in Routes.body: each beside its parent, in the parent's group (ADR 0057 decision 6)
posts
love
comments
Group(before: RequireAuthentication(), LoadAdminLayout()) {
    adminPosts
    adminPostVersions
    restoreAdminPostVersion
}
```

```swift
// prose-swift: app/controllers/LovesController.swift (#400)
struct LovesController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        let post = try await Post.live(slug: slug, on: req.db)
        try await post.love(by: try Current.requireIdentity(req), on: req.db)
        // ADR 0063 (#389) adds the turbo-stream answer; the fallback is this redirect.
        return .redirect(to: Routes.posts.path(slug))
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome { … }
}

// prose-swift: app/controllers/CommentsController.swift (#399)
extension CommentsController {
    struct Edit: Decodable { let body: String }

    func update(_ req: Request, slug: String, id: ObjectId) async throws -> FormOutcome {
        let post = try await Post.live(slug: slug, on: req.db)
        var comment = try await post.comment(id, on: req.db)   // 404 if not this post's
        guard comment.isEditable(by: try Current.requireIdentity(req)) else {
            return .redirect(to: Routes.posts.path(slug), alert: "You can no longer edit this comment.")
        }
        comment.body = try req.form(Edit.self).body
        comment.editedAt = .now
        try await comment.save(on: req.db)
        return .redirect(to: Routes.posts.path(slug))
    }
}

// prose-swift: app/controllers/admin/AdminPostVersionsController.swift (#397)
extension Admin {
    struct PostVersionsController: Controller {
        func index(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable { … }
        func create(_ req: Request, slug: String) async throws -> FormOutcome {
            …
            return .redirect(to: Routes.adminPostVersions.path(slug), notice: "Version saved.")
        }
        func show(_ req: Request, slug: String, id: ObjectId) async throws -> some AsyncResponseEncodable { … }
        func restore(_ req: Request, slug: String, id: ObjectId) async throws -> FormOutcome {
            let post = try await Post.find(\.slug, slug, on: req.db)
            let version = try await post.version(id, on: req.db)
            try await post.restore(version, on: req.db)
            return .redirect(to: Routes.adminPosts.editPath(slug), notice: "Version restored.")
        }
    }
}
```

```html
<!-- app/views/loves/button.html -->
<form action="{ Routes.love.path(post.slug) }" method="post">
  <input type="hidden" name="_method" value="delete">
  <input type="hidden" name="authenticity_token" value="{ context.formToken }">
  <button class="love-btn love-btn--liked">…</button>
</form>

<!-- app/views/comments/edit_form.html -->
<form action="{ Routes.comments.path(post.slug, comment.id) }" method="post">
  <input type="hidden" name="_method" value="patch">
  …
</form>

<!-- app/views/admin/post_versions/show.html -->
<form action="{ Routes.restoreAdminPostVersion.path(post.slug, version.id) }" method="post">…</form>
```

`cumulus routes`, with no change to its format:

```
POST    /posts/:slug/love                                  LovesController#create            …  String
DELETE  /posts/:slug/love                                  LovesController#destroy           …  String
PATCH   /posts/:slug/comments/:id                          CommentsController#update         …  String, ObjectId
PUT     /posts/:slug/comments/:id                          CommentsController#update         …  String, ObjectId
GET     /admin/posts/:slug/post_versions                   PostVersionsController#index      …  String
GET     /admin/posts/:slug/post_versions/:id               PostVersionsController#show       …  String, ObjectId
POST    /admin/posts/:slug/post_versions/:id/restore       PostVersionsController (App/admin_posts_routes.swift:31)  …  String, ObjectId
```

*Amended 2026-12-16 (#514): a `NestedResource` with `show` adds this row:*

```
GET     /admin/posts/:slug/dashboard                       PostDashboardController#show      …  String
```

## Rails analogue and divergence

Rails: `resources :x do resource :y; resources :z do member { post :w } end end`,
with generated helpers `x_y_path(x)`, `x_z_path(x, z)` and `w_x_z_path(x, z)`.

Cumulus keeps ADR 0057's four divergences (the parent is a value passed as
`under:`/`of:`; the parent's placeholder keeps its name; a member segment is
a literal string; writes return `FormOutcome`) and adds two:

- **The singular resource's name is written out**, as `Resource("session")`
  is: Cumulus has no singularizer (ADR 0027 decision 1), and the segment
  `love` is not derivable from `LovesController`.
- **Nesting under a nested route is a different type, not a different
  initializer.** Swift infers a route's generic parameters from its
  initializer, and an initializer cannot add a type parameter its type does
  not have. `Member<C, P>` carries one value type and its helper is
  `path(_: P)`; a member of a nested resource needs two values and
  `path(_: Q, _: P)`. So it is `NestedMember<C, Q, P>`, as `NestedResources`
  sits beside `Resources`. App code never spells either type; it writes
  `static let x = NestedMember(of: …)`.

## Decisions

1. **`NestedResources` gains `index`, `show` and `update`,** as ADR 0057
   decision 2 provided, as labelled optional arguments in Rails' order:
   `index:`, `create:`, `show:`, `update:`, `destroy:`. Existing call sites
   (`create:`, `destroy:`) compile unchanged.
   - `index` is `(Request, Q) -> any AsyncResponseEncodable` at
     `GET <collection>`.
   - `show` is `(Request, Q, P) -> any AsyncResponseEncodable` at
     `GET <collection>/:<param>`.
   - `update` is `(Request, Q, P) -> FormOutcome` at `PATCH` and `PUT
     <collection>/:<param>`. A `POST` to the member path with `_method=patch`
     or `put` reaches it; with `_method=delete`, `destroy`; behind the same
     filters (ADR 0027 decision 2).
   - `path(_ parent:)` asserts in debug that `index` or `create` is
     declared, as `Resources.path()` does (ADR 0010 §7).
   - `new` and `edit` are still not added: Prose's M4 forms are inline.
2. **`NestedResource<C, Q>`: a singular resource under a member of a
   `Resources<_, Q>`.** `NestedResource(_ name:, under: parent, create:,
   destroy:)`. It serves `POST` (create) and `DELETE` (destroy) at
   `<parent base>/:<parent param>/<name>`; a `POST` with `_method=delete`
   reaches `destroy`. Both actions are `(Request, Q) -> FormOutcome`.
   Helper: `path(_ parent: Q)`. `name` is literal and may contain `/`, as
   `Resource`'s does. Only `create` and `destroy` exist; `show`, `update`
   and the rest are added, as labelled optional arguments, when a port
   pulls them. It has no placeholder of its own, so `param:` does not
   exist.

   *Amended 2026-12-16 (#514): `show` is added, pulled by #456: `show:`
   between `create:` and `destroy:`, `(Request, Q) -> any
   AsyncResponseEncodable`, at `GET <parent base>/:<parent param>/<name>`;
   `path(_:)` asserts that any of the three is declared.*
3. **`NestedMember<C, Q, P>`: one custom write on a member of a
   `NestedResources<_, Q, P>`.** `NestedMember(of: parent, post: segment,
   action)`, where `action` is `(Request, Q, P) -> FormOutcome`. It serves
   `POST <parent base>/:<parent's parent param>/<segment>/:<param>/<segment…>`.
   Helper: `path(_ parent: Q, _ value: P)`. Everything else is ADR 0057
   decision 1: `POST` only, the segment may contain `/`, and the
   `routeTable` row names the declaration site.
4. **Parsing and the form token are unchanged.** Every value in the path
   is typed; any that does not parse is a 404 before any filter runs
   (ADR 0057 decision 4). Every write checks the form token unless listed
   under `Group(formToken: .skip)`; a `POST` with no valid token is a 422
   whatever `_method` says (ADR 0029 decision 7).
5. **The duplicate-placeholder boot check covers all three.** It is
   computed from each route's segments, so a `NestedResources` whose
   `param` repeats its parent's is refused at boot together with every
   `NestedMember` under it, with `RouteError.duplicatePlaceholder`, and
   nothing is registered.
6. **Writes return `FormOutcome`, and stream answers come from ADR 0063.**
   #389 adds turbo-stream cases to `FormOutcome`; these routes take them
   with no change here. A love or comment write is not a `PostRoute`.
7. **Filters come from where the route is listed** (ADR 0057 decision 6).
8. **Only one level of nesting under each kind.** `NestedResource` sits
   only under a `Resources`, and `NestedMember` only under a
   `NestedResources`. A `NestedResources` under a `NestedResources`, a
   `NestedResource` under a `NestedResources`, and a member of a singular
   resource are not pulled by Prose and do not exist. Prose's
   `reading_list` block (a singular parent) is M5 and will be designed
   then.
9. **`P` must be inferable.** A `NestedResources` with only `index` and
   `create` has no action that names `P`; the app annotates the type
   (`NestedResources<C, String, ObjectId>`). No Prose route needs this, so
   there is no `P == String` overload like `Resources`' (more magic than
   it's worth until a port pulls it).

## Rejected

- **`Resource("love", under: posts, …)`, an overload on `Resource`.**
  `Resource<C>` has no `Q`, so it cannot store a `(Request, Q)` action or
  offer `path(_: Q)`. ADR 0057 rejected `Resources(under:)` for the same
  reason.
- **`Member<C, Q, P>` with `Q == Void` for top-level members.** It would
  break the spelling of every existing `Member` type, and `path((), id)`
  or a `where Q == Void` overload set is worse to read than a second type.
- **`NestedResources(…, members: [.post("restore", …)])`.** As ADR 0057
  found for `Resources`, the member route would have no value to hang its
  path helper on.
- **Deriving the singular segment from the controller (`LovesController`
  → `love`).** It needs a singularizer. More magic than it's worth.
- **A generic `Nested<Parent, Child>` combinator for any depth.** No Prose
  route nests deeper than these, and the types would leak into every
  helper's signature. Speculative.

## Consequences

- **CumulusCore:** `Routing/NestedResources.swift` gains the three actions
  and their routes. New `Routing/NestedResource.swift` and
  `Routing/NestedMember.swift`. `RouteContent`'s doc list names them.
  `RouteHandler` already has the one- and two-placeholder member handlers
  ADR 0057 added; `MethodOverride.handler` already takes `update`. The
  `routeTable` format, `cumulus routes`, the CLI and the generators do not
  change.
- **Tests (`CumulusCoreTests`):** `nestedUpdateChecksFormToken`,
  `nestedSingularRoutesAndPath`, `memberUnderNestedParsesBothParams`,
  `duplicatePlaceholderRefusedForNestedMember`, index/show reachability
  and 404s, `_method=patch` and `_method=delete` on the nested member, and
  route-table rows for every new route in `RouteTableCommandTests`.
  `PublicTypeNameTests` (ADR 0024, 0048 decision 4) covers `NestedResource`
  and `NestedMember`; neither is a Prose model.
- **#397** ports post versions with `NestedResources` and `NestedMember`;
  **#399** ports comment edits with `NestedResources(update:)`; **#400**
  ports loves with `NestedResource`.
- No dependency, no storage, no migration.
