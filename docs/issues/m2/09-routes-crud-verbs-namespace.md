---
title: "Routes: CRUD verbs on Resources, Namespace + Resources(in:), method override"
labels: [complexity:high, area:core, kind:feature, needs-adr]
depends_on: [02-design-form-requests-and-responses]
---
## Milestone & why now
M2. Prose's admin is `namespace :admin` with:
- `resources :posts` (index, new, create, edit, update, destroy);
- `resource :session` (new, create, destroy) and `resource :setup`
  (new, create);
- `root "dashboard#show"`.

Turbo's `data-turbo-method="delete"` (the sign-out and post-delete
buttons) needs `_method` override.

Today the DSL hardcodes GET (`Get.swift:42`, `Resources.swift:84`/`:92`,
`Root.swift:37`) and `Resources.init` has only `index:`/`show:`. ADR
0010 already decides:
- §1: CRUD verbs with Rails' paths;
- §5: `static let admin = Namespace("admin")` plus `Resources(in:
  admin, …)` under `Group(before:)`.

Draft 02 decides the parts 0010 leaves open: method override, the
singular `resource`, and the outcome types these actions return.

## App-developer API
```swift
struct AppRoutes: RouteDefinition {
  static let admin = Namespace("admin")
  var body: some Routes {
    Group(before: Authenticate()) {
      Group(before: RequireAuthentication()) {
        Root(in: Self.admin, Admin.DashboardController.show)
        Resources(in: Self.admin, "posts", param: \.slug,
                  index: Admin.PostsController.index, new: …, create: …, edit: …, update: …, destroy: …)
      }
      Resource(in: Self.admin, "session", new: Admin.SessionsController.new, create: …, destroy: …)   // singular, per ADR 02
    }
  }
}
Routes.adminPosts.edit(post.slug)   // "/admin/posts/<slug>/edit"
```

## Rails analogue / deliberate divergence
`namespace`, `resources`, `resource` and Rack::MethodOverride. The
divergence was settled in ADR 0010 §5: the namespace is a value, not a
block, so path helpers know their prefix at compile time.

## Acceptance Criteria
- [ ] `Resources` accepts any subset of index, show, new, create, edit,
      update and destroy, mapped to Rails' verbs and paths. `new`
      outranks `show`'s `:param` (`/posts/new` is not a show of slug
      "new"). A test pins that ordering.
- [ ] `update` answers both PATCH and PUT.
- [ ] `Namespace` plus `Resources(in:)` prefixes the paths and the
      helpers (`Routes.adminPosts.edit(_:)`) exactly as ADR 0010 §5
      specifies.
- [ ] The singular `Resource` exists if ADR 02 adopts it.
- [ ] A POST carrying `_method=delete` or `_method=patch` (form body)
      routes to destroy or update. `_method` on a GET is ignored.
      Unknown values are rejected with 400.
- [ ] `cumulus routes` lists the new verbs and the
      namespaced paths, and its golden output is updated.
- [ ] Every change to an existing route's signature shows up as a
      compile error in prose-swift, not as a runtime change. Verify this
      by building prose-swift.

## Tests
- **Unit:** the route table and helpers.
- **VaporTesting request tests:** each verb, override and precedence
  rule.
- The `cumulus routes` output test.

## Out of scope
- Nested resources (M4).
- Shallow routes.
- `member`/`collection` routes, unless draft 20 needs a publish action
  (it shouldn't: Prose publishes via the status field).
