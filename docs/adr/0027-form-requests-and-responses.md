# 0027 — Forms: CRUD routes, router-level `_method`, `req.form`, `FormOutcome`

**Status:** accepted · 2026-12-02 · extends 0006 and 0010 (supersedes neither)

Issue #200. M2's acceptance is "write and publish a post through the Swift
admin" (PRD §5). Every admin write reads the permitted fields, saves, then
redirects, or shows the form again with errors. Prose does this in
`admin/posts_controller.rb`, `admin/sessions_controller.rb` and
`concerns/admin/editor_resource.rb`. #207 and #208 implement this ADR.

## The surface

### Routes

```swift
static let admin = Namespace("admin")
static let adminRoot = Root(in: admin, Admin.DashboardController.show)
static let adminPosts = Resources(
    in: admin, param: "slug",
    index: Admin.PostsController.index, new: Admin.PostsController.new,
    create: Admin.PostsController.create, edit: Admin.PostsController.edit,
    update: Admin.PostsController.update, destroy: Admin.PostsController.destroy)
static let adminSession = Resource(
    "session", in: admin, new: Admin.SessionsController.new,
    create: Admin.SessionsController.create, destroy: Admin.SessionsController.destroy)
```

| Helper | Path | Rails |
|---|---|---|
| `Routes.adminPosts.path()` | `/admin/posts` | `admin_posts_path` |
| `Routes.adminPosts.newPath()` | `/admin/posts/new` | `new_admin_post_path` |
| `Routes.adminPosts.path(slug)` | `/admin/posts/<slug>` | `admin_post_path` |
| `Routes.adminPosts.editPath(slug)` | `/admin/posts/<slug>/edit` | `edit_admin_post_path` |
| `Routes.adminSession.path()` | `/admin/session` | `admin_session_path` |
| `Routes.adminSession.newPath()` | `/admin/session/new` | `new_admin_session_path` |

### Draft

```swift
extension Post {
    struct Draft: Decodable, Sendable {
        var title: String
        var subtitle: String?
        var slug: String?
        var status: Status
        var publishedAt: Date?
        var featured: Bool
        var showTOC: Bool
        var categoryID: ObjectID?
        var metaDescription: String?
        var bodyHTML: String
    }
}
```

### Posts controller

`Post.search`, `Post.apply`, the `Post` initializers and `Current.user` are
app code. A `@template` prop takes no default, so every call passes every
prop. `errors: [String]` and `alert: String?` are placeholders: #201 decides
how errors reach a template, and #202 decides how an alert does.

```swift
extension Admin {
    struct PostsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            let posts = try await Post.search(req).all(on: req.db)
            return render(AdminPostsIndex(posts: posts))
        }

        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminPostsNew(post: Post(authorID: Current.user.value.id), errors: []))
        }

        func create(_ req: Request) async throws -> FormOutcome {
            var post = Post(draft: try req.form(Post.Draft.self), authorID: Current.user.value.id)
            do {
                try await post.create(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(render(AdminPostsNew(post: post, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.editPath(post.slug), notice: "Post created.")
        }

        func edit(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
            let post = try await Post.find(\.slug, slug, on: req.db)
            return render(AdminPostsEdit(post: post, savedSlug: slug, errors: []))
        }

        func update(_ req: Request, slug: String) async throws -> FormOutcome {
            var post = try await Post.find(\.slug, slug, on: req.db)
            post.apply(try req.form(Post.Draft.self))
            do {
                try await post.save(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(
                    render(AdminPostsEdit(post: post, savedSlug: slug, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.editPath(post.slug), notice: "Post updated.")
        }

        func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
            try await Post.find(\.slug, slug, on: req.db).delete(on: req.db)
            return .redirect(to: Routes.adminPosts.path(), notice: "Post deleted.")
        }
    }
}
```

`savedSlug` keeps a re-rendered form pointed at the stored post when the
submitted slug is the invalid field.

### Sessions controller

`startSession` and `endSession` are #202's to design.

```swift
extension Admin {
    struct SessionsController: Controller {
        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminSessionsNew(alert: nil))
        }

        func create(_ req: Request) async throws -> FormOutcome {
            let login = try req.form(Login.self)
            guard let user = try await User.authenticate(login, on: req.db) else {
                return .invalid(render(AdminSessionsNew(alert: "Invalid email or password.")))
            }
            try await startSession(user, req)
            return .redirect(to: Routes.adminRoot.path(), notice: "Signed in successfully.")
        }

        func destroy(_ req: Request) async throws -> FormOutcome {
            try await endSession(req)
            return .redirect(to: Routes.adminSession.newPath(), notice: "Signed out.")
        }
    }
}
```

## Decisions

### 1. Routes: seven labelled actions, and a singular `Resource`

- `Resources` takes any subset of `index`, `new`, `create`, `show`, `edit`,
  `update` and `destroy`, with Rails' verbs and paths. `update` answers PATCH
  and PUT.
- `/posts/new` beats `/posts/:slug`: Vapor tries a literal first (ADR 0010
  §3). A post whose slug is `new` has no reachable `show` page. Since ADR
  0037, its edit page (`/posts/new/edit`) is reachable.
- `Resource` is for a thing with one copy. Its name is written out, because
  Cumulus has no singularizer.
- `in:` takes the `Namespace` of ADR 0010 §5, on `Root`, `Resources` and
  `Resource`.
- New and edit pages get their own helpers: `newPath()` and `editPath(_:)`.
  The `Path` suffix keeps them apart from the `new:` and `edit:` actions.
- **Corrects ADR 0010 §2**, which says M2's admin resources take `ObjectId`
  with the default `param: "id"`. Admin posts take the slug as a `String`,
  because Prose's `set_post` finds by slug. The rest of §2 stands.

*Rejected:* deriving `session` from `SessionsController`. It needs a
singularizer, which the few names here don't justify.

### 2. Method override happens in the router

- Plain HTML forms send only GET and POST. `_method` in a POST body selects
  `update` (`patch`, `put`) or `destroy` (`delete`).
- **Turbo 8.0.23** (the vendored file, ADR 0011 Decision 5) contains no
  `_method` code. Its form code recognizes PUT, PATCH and DELETE directly.
  The override serves forms that POST, including Rails-style delete buttons
  and forms with JavaScript off.
- Vapor's `DefaultResponder` picks the route, then runs middleware, so
  middleware is too late. Instead, `Resources` and `Resource` register a POST
  handler at the path that serves `update` or `destroy`. It reads `_method`,
  then runs that action behind the same filters.
- Where `create` shares that path (singular `Resource`), one handler serves
  both. No `_method` means `create`.
- An unknown value is a 400. A known value whose action isn't declared is a
  404, as is a POST with no `_method` where there is no `create`. `_method`
  on GET is ignored.
- The override handler is not a row in `routeTable`, but boot validation
  still counts its method and path as taken.

This handler has not been prototyped; #207 tests it.

*Rejected:* middleware, which runs after the route is chosen.

### 3. `req.form(T.self)` decodes a flat `Decodable` struct

- **Names are flat** (`title`). Two models in one form could clash; no M2
  form has two.
- **Draft is a plain `Decodable & Sendable` struct.** Fields it lacks are
  dropped. That meets PRD §4.3 for form data. App code can still copy a
  wrong value by hand.
- **A bad or missing value is a 400**, with a typed error. Decoding finishes
  before the model is touched.
- **A `Draft` is the whole form.** An absent optional decodes as nil and an
  absent `Bool` as false, and `apply` writes both. Rails leaves an attribute
  alone when its param is absent. A form that shows fewer fields therefore
  needs its own `Draft`, or saving it resets the missing ones (`featured`,
  `showTOC`, `categoryID`).
- **Blank becomes nil for optionals only.** A blank required `String` stays
  `""`, so `.presence` can report it as a 422.
- **URL-encoded only in M2.** Any other content type is a 415. No M2 form
  needs multipart; M5's file uploads bring it. Vapor's multipart decoder
  (read in multipart-kit 4.7.1, not run) can't reuse the rules here: it
  rejects `1`, `0` and `on` for a `Bool`, an absent `Bool` is an error, a
  blank `Date?` fails, and it has no date strategy. #208's criterion is
  narrowed to URL-encoded bodies.
- **Booleans:** absent is false. `0` then `1`, Rails'
  hidden-plus-checkbox pair, is true.
- **Dates** use the browser's `datetime-local` format, read as UTC. Prose
  leaves `config.time_zone` at its default.
- **Size:** Vapor 4.122.1's default body limit is 16 KB, too small for many
  posts. #208 sets a larger limit and tests a long post.

How: wrap Vapor's decoder in one that answers `decodeNil` with true for a
blank value, plus a custom date strategy.

**Probe (2026-12-02, Vapor 4.122.1, Swift 6.4.2, macOS):** for URL-encoded
bodies, the wrapper handled an extra field, blanks, a date, checkboxes, a bad
enum and a missing title. Vapor alone rejects a blank date and the
`datetime-local` format. **Not probed:** `ObjectID` fields and Linux.
#208 covers them.

*Rejected:*
- `post[title]` names. Vapor reads them, but each form needs a wrapper type.
- A macro generating `Draft`. More magic than it's worth; the list of
  permitted fields should be easy to see.

### 4. Write actions return `FormOutcome`

`FormOutcome` is a `Sendable` `AsyncResponseEncodable` with two outcomes:

| Outcome | Status |
|---|---|
| `.redirect(to: RoutePath, notice: String? = nil, alert: String? = nil)` | 303, with `Location` |
| `.invalid(some rendered page)` | 422, with the page |

- Turbo 8.0.23's form code treats a non-redirected 200 to a non-GET form as
  an error ("Form responses must redirect to another location") when its
  `mustRedirect` flag is set. It renders 4xx and 5xx responses.
- The `create`, `update` and `destroy` parameters require `FormOutcome`, so
  returning a plain page from one is a compile error (probed).
- `.invalid` sets 422 whatever status `render` was given.
- The outcome carries the notice and alert. #202 decides how they are stored
  and #209 wires them. Until then they have no effect.
- M4's Turbo Stream replies will need another outcome, added then.
  *Amended by ADR 0063 decision 3:* `.stream(_:orRedirect:notice:alert:)`
  answers a Turbo Stream request with a 200 stream and any other request
  with the redirect.

*Rejected:*
- Any return type on write actions. The 200 mistake would compile.
- Turning `ValidationFailed` into a 422 automatically. The framework can't
  know which page to show.

**#168:** `Root` and `Get` take `any AsyncResponseEncodable`, as `Resources`
does. A probe of that initializer shape accepted both `some` and `any`
actions. `FormOutcome` alone would not close #168, because
`PostsController.index` chooses between two pages. #208 makes the change and
closes it.

### 5. Filters redirect by throwing

`Abort.redirect(to:)` already responds 303. Cumulus adds an overload taking
`RoutePath`. The action does not run. An action that must redirect instead of
render, such as the sign-in page for a signed-in user, throws the same error.
The "Please sign in" alert waits for #202.

*Rejected:* letting filters return a response. ADR 0010 §4 rules it out.

## Rails analogue and the divergence

`resources`, `resource`, `namespace`, strong params, `redirect_to`,
`render status: :unprocessable_entity` and `Rack::MethodOverride`. The
differences:

- a missing action is a compile error;
- permitted fields are a type, and an absent field is written, not skipped;
- a write action can't return a plain page;
- `_method` is read by the router, not middleware.

## Consequences

- **#207:** routes, `Namespace`, `Resource`, helpers, `_method`, and all of
  `FormOutcome`, including its 303 and 422 responses. The write-action
  signatures and their request tests need it.
- **#208:** `req.form`, the `Abort.redirect` overload, the body limit and #168.
- **Superseded sketches.** #201, #202, #207 and #208 show earlier code:
  `Routes.adminPosts.edit(…)` and `.update(…)`, `Routes.adminSession.new`,
  `param: \.slug`, a string path on `Resources`, and `save` returning a
  `Bool`. This ADR's surface replaces those, including in #207's acceptance
  criteria. Form actions use `Routes.adminPosts.path(slug)`. The bodies of
  #207 and #208 are updated when their labels come off.
- `needs-adr` comes off #207 and #208.
- **#201** uses flat field names. **#202** owns flash and sign-in.
- **CumulusCore** only, plus `cumulus routes` output. No new dependencies,
  no migrations.
