---
title: "Routes: nested resources gain index, show and update; a singular resource and a member action can nest (loves, comment edits, post versions)"
labels: [complexity:high, area:core, kind:gap, needs-adr]
depends_on: []
---
## Milestone & why now
M4. Three Prose route shapes in M4 can't be declared today.

1. **Comment edits.** `resources :comments, only: [:create, :update, :destroy]`
   is nested under `posts/:slug` (`config/routes.rb:40-43`).
   `NestedResources` has `create` and `destroy` only. ADR 0057 decision 2
   says `index`, `new`, `show`, `edit` and `update` "are added, as
   labelled optional arguments, when a port pulls them". Comment update
   pulls `update`.
2. **Post versions.** `resources :post_versions, only: [:index, :show, :create]`
   has a `member { post :restore }` nested under `admin/posts/:id`
   (`routes.rb:92-96`). This pulls `index` and `show`. It also needs a
   `Member` whose parent is a `NestedResources`. Today `Member(of:)`
   takes only `Resources`.
3. **Loves.** `resource :love, only: [:create, :destroy]` is a singular
   resource under a post (`routes.rb:41`): `POST` and `DELETE
   /posts/:slug/love`, with no id. `Resource` exists only at the top
   level, and `NestedResources` needs a `param:`.

Items 1 and 2 follow ADR 0057's stated path. Item 3 and a member under a
nested resource are new API, so `/design-api` amends ADR 0057 before code.

## App-developer API
To be settled by `/design-api`. Starting sketch:
```swift
static let comments = NestedResources(
    CommentsController.self, under: posts, param: "id",
    create: CommentsController.create, update: CommentsController.update,
    destroy: CommentsController.destroy)
static let love = NestedResource(
    LovesController.self, under: posts,
    create: LovesController.create, destroy: LovesController.destroy)

static let versions = NestedResources(
    Admin.PostVersionsController.self, under: adminPosts, param: "versionID",
    index: …, show: …, create: …)
static let restoreVersion = Member(of: versions, post: "restore",
                                   Admin.PostVersionsController.restore)
```

## Rails analogue / deliberate divergence
`resources … do resources …; resource …; member { post … } end`. The
divergence matches ADR 0057: each nested route is a separate typed
`static let`, and its parent's params are typed arguments to the
action. There is no block nesting and no runtime-built `params` hash.

## Acceptance Criteria
- [ ] ADR 0057 is amended, or a new ADR is accepted, covering a singular
      nested resource and a member under a nested resource. It shows
      the loves, comments and versions routes as prose-swift writes them.
- [ ] `NestedResources` accepts `update`, `index` and `show`.
      `PATCH`/`PUT` (and `POST` with `_method=patch`) reach `update`
      behind the form-token check. Test `nestedUpdateChecksFormToken`.
- [ ] A singular nested resource serves `POST` and `DELETE` at
      `<parent>/:<param>/<segment>`, behind the form-token check.
      `path(parent)` returns the path. Test `nestedSingularRoutesAndPath`.
- [ ] A `Member` under a `NestedResources` serves
      `POST <parent>/:p/<segment>/:q/<action>`. Both params are typed
      and either failing to parse is a 404 (ADR 0057 decision 4). Test
      `memberUnderNestedParsesBothParams`.
- [ ] The duplicate-placeholder boot check (ADR 0057 decision 3) covers
      all three new shapes. Test `duplicatePlaceholderRefusedForNestedMember`.
- [ ] `cumulus routes` lists every new route with its verb and path.
      Test, golden or unit, in `RouteTableCommand` tests.

## Tests
Unit and integration tests in `CumulusCoreTests` against the fixture
app, using `TestBrowser` for the form-token cases.

## Out of scope
- `new` and `edit` on nested resources. Prose's M4 forms are inline on
  the post page and the edit page.
- A `Member(get:)`. ADR 0057 decision 5 keeps member GETs as `Get`.
- Shallow nesting.
