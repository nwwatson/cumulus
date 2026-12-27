# 0010 — The routes builder: route values that are also their path helpers

**Status:** accepted · 2026-09-24 · extends 0006 (does not supersede it)

ADR 0006 left routing to "a sibling ADR pulled by M1 (#18), when Prose's
`resources :posts, param: :slug do … end` needs them". This is that record,
decided in #111. It settles the seven questions #111 asks. It also absorbs
the design half of #113 (request context), because a before filter is only
useful if it can hand values to the page it runs before.

**The Prose need.** The M1 routes in `prose-rails/config/routes.rb:10–17,
30–32, 107–110`. It also covers the one `before_action` every public page
inherits, and the path helpers the public views call about sixty times
(`post_path(post, slug: post.slug)`, `page_path(nav_page.slug)`,
`posts_path(page: next_page, q: query)`, `feed_path(format: :xml)`, …).

## The surface

The whole Prose M1 table, in `app/config/routes.swift`:

```swift
import CumulusCore

/// Rails analogue: `config/routes.rb` plus the `*_path` helpers it generates.
enum Routes: RouteDefinition {
    // A route you link to is a named value. Its helpers are its methods.
    static let root = Root(PostsController.index)
    static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
    static let authors = Resources(param: "handle", index: AuthorsController.index, show: AuthorsController.show)
    static let categories = Resources(param: "slug", show: CategoriesController.show)
    static let tags = Resources(param: "slug", show: TagsController.show)
    static let feed = Get("feed.xml", FeedsController.index)
    static let sitemap = Get("sitemap.xml", SitemapsController.index)
    static let page = Get(":slug", PagesController.show, constraint: .slug)

    // The table: registration order, and which filters wrap what.
    static var body: some RouteContent {
        Group(before: LoadSiteContext()) {
            root
            posts
            authors
            categories
            tags
            feed
            sitemap
            Get("robots.txt", RobotsController.index)
            page
        }
        Get("up", HealthController.show)  // Rails::HealthController skips ApplicationController's filters
    }
}

// app/config/configure.swift
try app.cumulus.routes(Routes.self)
```

A controller, `posts_controller.rb#show` ported (ODM calls per #101, not yet
settled):

```swift
struct PostsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let page = max(req.query[Int.self, at: "page"] ?? 1, 1)
        let query = req.query[String.self, at: "q"]
        // …
        return render(PostsIndex(posts: posts, page: page, nextPage: nextPage, query: query))
    }

    func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
        let post = try await Post.live.find(slug: slug, on: req.db)
        return render(PostsShow(post: post, related: try await post.related(on: req.db)))
    }
}
```

The one filter, and what it hands the layout (this is the #113 surface):

```swift
// app/models/Current.swift — Rails analogue: ActiveSupport::CurrentAttributes
enum Current {
    static let site = RequestLocal<SiteSetting>()
    static let navigation = RequestLocal<[Page]>()
}

// app/filters/LoadSiteContext.swift — Rails analogue: `before_action` in ApplicationController
struct LoadSiteContext: BeforeFilter {
    func before(_ req: Request) async throws {
        Current.site.value = try await SiteSetting.single(on: req.db)
        Current.navigation.value = try await Page.navigation.all(on: req.db)
    }
}
```

Templates call the helpers as ordinary Swift expressions. `RoutePath` is
`CustomStringConvertible`, so `HTMLBuffer.text(_:)` escapes it like any other
value, and CumulusView needs no change:

```html
<a href={ Routes.root.path() } class="masthead__title">{ Current.site.value.name }</a>
@for navPage in Current.navigation.value {
  <a href={ Routes.page.path(navPage.slug) } class="masthead__nav-link">{ navPage.title }</a>
}
<a href={ Routes.posts.path(post.slug) } class="post-card__link">{ post.title }</a>
<a href={ Routes.posts.path().query(["page": String(nextPage), "q": query]) }
   data-turbo-frame="posts_page_{ nextPage }" class="hidden">Next</a>
<link rel="alternate" type="application/rss+xml" href={ Routes.feed.path() }>
```

### The Vapor registrations this produces

`cumulus routes` (#114) prints this table from `app.cumulus.routeTable`, in
this order:

| Method | Vapor path components | Action | Filters | Param check |
|---|---|---|---|---|
| GET | `[]` | `PostsController` (routes.swift:‹line›) | LoadSiteContext | — |
| GET | `["posts"]` | `PostsController#index` | LoadSiteContext | — |
| GET | `["posts", :slug]` | `PostsController#show` | LoadSiteContext | `String` |
| GET | `["authors"]` | `AuthorsController#index` | LoadSiteContext | — |
| GET | `["authors", :handle]` | `AuthorsController#show` | LoadSiteContext | `String` |
| GET | `["categories", :slug]` | `CategoriesController#show` | LoadSiteContext | `String` |
| GET | `["tags", :slug]` | `TagsController#show` | LoadSiteContext | `String` |
| GET | `["feed.xml"]` | `FeedsController` (routes.swift:‹line›) | LoadSiteContext | — |
| GET | `["sitemap.xml"]` | `SitemapsController` (routes.swift:‹line›) | LoadSiteContext | — |
| GET | `["robots.txt"]` | `RobotsController` (routes.swift:‹line›) | LoadSiteContext | — |
| GET | `[:slug]` | `PagesController` (routes.swift:‹line›) | LoadSiteContext | `String`, `.slug` |
| GET | `["up"]` | `HealthController` (routes.swift:‹line›) | — | — |

Each row becomes one `app.on(.GET, components)` call, with one handler
shape. The handler reads the param, then opens the request scope, then runs
the filters, the action and `encodeResponse(for:)` inside it. It returns the
encoded `Response`:

```swift
app.on(.GET, ["posts", ":slug"]) { req in
    guard let raw = req.parameters.get("slug"), constraint.test(raw[...]),
          let slug = P(raw) else { throw Abort(.notFound) }
    return try await RequestScope.run {                 // #113's TaskLocal
        for filter in filters { try await filter.before(req) }
        return try await action(controller)(req, slug).encodeResponse(for: req)
    }
}
```

## The seven decisions

### 1. `only:` is the set of labelled method references you pass, checked at compile time

`Resources` has no `only:` array. Each action is a labelled argument. The
label is the REST role (`index:`, `show:`). The value is an unapplied method
reference (`PostsController.show`). If you leave an argument out, that route
does not exist. A reference to a method that does not exist is a compile
error. The prototype's diagnostic is ``type 'PostsController' has no member
'edit'``. A method with the wrong shape is a conversion error. So is mixing
two controllers in one `Resources`. **What a missing `show` produces:**
nothing is registered, and a request for it is a 404, just as with Rails
`only:`. What cannot happen is naming an action the controller lacks.

The resource's path segment comes from the controller type. The generic `C`
is inferred from the references, so `Resources` takes no `PostsController.self`.
`String(describing: C.self)` drops a trailing `Controller`, and the rest is
snake-cased: `PostsController` → `posts`, `SiteSettingsController` →
`site_settings`. There is no `path:` override. No Prose route needs one.

The roles and verbs follow Rails. M1 implements only `index` (GET
`/posts`) and `show` (GET `/posts/:slug`). M2 adds `new`, `create`, `edit`,
`update` and `destroy` to the same initializer, with Rails' verbs and paths.
The initializer is two overloads. The general one has every action optional
and infers the param type `P` from any member action. The other,
`where P == String`, takes collection actions only, so `Resources(index:
AuthorsController.index)` still infers.

- *Rejected: `only: [.index, .show]` checked at boot.* Swift cannot
  enumerate a type's methods at runtime, so a boot check would need a
  protocol per action (`Showable`, …). The controller would then declare
  each conformance a second time, and every action's signature would be
  frozen by the protocol. More ceremony for a weaker check.
- *Rejected: `Resources(PostsController.self) { $0.index; $0.show }`.* A
  closure over an instance cannot tell the builder *which role* each
  reference plays without the labels this design already uses.

### 2. Typed params: a member action takes the param as its second argument

ADR 0006's action signature is **extended, not replaced**. A collection
action keeps `(Request) async throws -> some AsyncResponseEncodable`. A
member action is `(Request, P) async throws -> some AsyncResponseEncodable`,
where `P: LosslessStringConvertible & Sendable`. Prose's params are all
`String`. M2's admin resources take `ObjectId`, with the default `param:
"id"`. The argument label inside the action is the author's choice
(`slug:`). By convention it matches `param:`, but only `param:` reaches the
URL. If the value does not parse as `P`, or it fails its constraint, the
response is **404**, and no filter runs.

`param:` is a string because it names a URL placeholder. It is display
(`/posts/:slug`) and Vapor's parameter key. Reads never go through it.

- *Rejected: `req.params.slug` via a generated struct.* It needs a macro
  (#101 has not settled that swift-syntax arrives at all) or `@dynamicMemberLookup`
  over strings, which is a typo that compiles. More magic than it's worth.
- *Rejected: Vapor's `req.parameters.require("slug")`.* It is no better than
  Rails: a typo in the name is a 500 (`Abort(.internalServerError)`), and an unparseable value is a 422 (`.unprocessableEntity`), where a 404 is what a bad URL deserves.

### 3. The catch-all: literal beats parameter at every segment, and a constraint failure is a 404

Vapor's `TrieRouter` tries constants before the wildcard at every segment,
and it never backtracks. So `/feed.xml`, `/up` and `/posts` beat `[:slug]`
**whatever the declaration order**. "Must be last" is a Rails rule, and it
is not needed here. The table stays in declaration order only so that it
reads like `routes.rb`. `FileMiddleware` is global middleware, so it runs
before routing: `/tailwind.css` and `/icon.png` are served before `:slug` is
consulted.

`ParamConstraint` is a `@Sendable (Substring) -> Bool`. It ships exactly one
constraint, `.slug`, which is Prose's `/[a-z0-9]+(?:-[a-z0-9]+)*/`
hand-matched without `Regex`. `ParamConstraint(_:)` is public for the next
one. The constraint is checked before filters. If it fails, the response is
404. There is **no fall-through**: the trie has already chosen the route.
`/Not-A-Slug` and `/a--b` are 404s.

Two consequences the port must know about:

- **No backtracking.** (ADR 0037 adds one exception inside a `Resources`:
  `GET <base>/new/edit` is served as `edit("new")`.) `/categories` matches the `categories` constant.
  Categories have no index, so it 404s without ever reaching `PagesController`.
  In Rails it would fall through to `pages#show`. A `Page` whose slug is
  `categories` or `tags` is therefore unreachable. Prose has none. #127's
  parity check confirms that.
- **No implicit `(.:format)`.** Rails serves `get "feed"` at both `/feed` and
  `/feed.xml`, and Prose links the `.xml` form (`feed_path(format: :xml)`).
  Crawlers fetch `/robots.txt`. The table therefore declares
  `feed.xml`, `sitemap.xml` and `robots.txt` as literal segments. This is a
  deliberate change from #111's sketch, which wrote `Get("feed")`. If #127
  finds inbound links to the bare `/feed`, it adds a second `Get`.

At boot, `app.cumulus.routes` throws a typed `RouteError` in three cases:
a `Get` pattern whose placeholder count does not match its action's arity,
a duplicate method and path, and two parameter names at one trie position.
The third is Vapor's own `precondition` crash, caught first.

### 4. Before filters: `Group(before:)`, in argument order, outer first

```swift
public protocol BeforeFilter: Sendable {
    func before(_ req: Request) async throws
}
```

A filter **can** read the request. It can set `RequestLocal`s. It can throw:
an `Abort(.notFound)`, or M2's `Abort.redirect(to:)`, becomes the response
through Vapor's error middleware. It **cannot** render or return a response,
because the signature has no result. Filters attach to a `Group`. An inner
group's filters run after its outer group's. Within a group they run in
argument order. There are no per-controller filters. Prose's
`ApplicationController` filter is one `Group` around the public routes. Its
controller-specific ones (`Trackable`'s view counting) are fenced out of M1,
and in Cumulus they would be a call in the action.

**Request context (#113, absorbed).** For each request the router opens one
scope. It covers filters, then the action, then `encodeResponse(for:)`. So a
template rendered by the action reads what a filter set. The app declares
`static let site = RequestLocal<SiteSetting>()`. It sets and reads
`.value`. Reading a value outside a scope, or before any filter has set it,
traps. The trap message names the declaration site, which the
initializer's defaulted `#fileID`/`#line` captured. #113 owns the storage:
a `TaskLocal`-bound, `Mutex`-guarded box, `Value: Sendable`.

- *Correction to #113's sketch:* `@RequestLocal static var site: SiteSetting`
  **does not compile** in Swift 6 language mode. The wrapper's backing
  storage is a `static var`, and that is "nonisolated global shared mutable
  state" (probed with swiftc 6.4). Making it compile would take
  `nonisolated(unsafe)`, and CLAUDE.md rules that out. The `static let`
  plus `.value` spelling compiles clean.
- *Rejected: filters as plain Vapor `AsyncMiddleware`.* It would work, but
  a middleware can rewrite the response. That is `after`/`around`
  territory, and nothing in M1 pulls it. A middleware is also registered
  where the table cannot print it.
- *Rejected: filters on `Controller` (`static var before`).* No M1 or M2
  need. Rails' per-controller `before_action :set_post` is a call in the
  action here.

### 5. `Namespace` (designed for M2, not implemented in M1)

A path prefix has to live **on the route value**, or its helpers would
return `/posts` for a route served at `/admin/posts`. Filters live in the
body. So M2 writes:

```swift
static let admin = Namespace("admin")
static let adminPosts = Resources(in: admin, index: Admin.PostsController.index, /* … */)
static var body: some RouteContent {
    Group(before: LoadSiteContext()) { /* public, as above */ }
    Group(before: RequireAdmin()) { adminPosts }
}
```

PRD §4.3's block form, `Namespace("admin", middleware:) { … }`, is
**rejected** for that reason: a route declared inside the block cannot know
its prefix when a template calls its helper. `Group` takes `before:` only.
Whether M2 also needs a Vapor `middleware:` argument (sessions) is M2's
call, as an addition to `Group`. M1 implements neither `Namespace` nor
`Resources(in:)`.

### 6. Registration: `app.cumulus.routes(Routes.self)`, a table the CLI can read

```swift
public protocol RouteDefinition {
    associatedtype Body: RouteContent
    @RouteBuilder static var body: Body { get }
}
extension Application.Cumulus {  // `app.cumulus`: created here, unless #103 lands it first
    public func routes<R: RouteDefinition>(_ table: R.Type) throws
    public var routeTable: [RouteEntry] { get }  // method, path, controller, action, filters
}
```

`RouteBuilder` has `buildBlock` and `buildExpression`, and nothing else.
There are no `if` or `for` routes, because no Prose route is conditional.
`routes(_:)` also re-registers Vapor's `routes` command (`App routes`) to
print `routeTable`. #114 builds on that. **What the table cannot show:**
Swift cannot recover a method's name from a function value, or a static's
name from a type. So

- a `Resources` row prints its REST role (`PostsController#show`),
- a `Get`/`Root` row prints the controller plus the source location
  (captured by a defaulted `#fileID`/`#line`), and
- the helper's name (`Routes.posts`) is not printed.

This is less than `rails routes` shows. It is true, though, and it costs no
macro.

`Controller` gains its first requirement: **`init()`**. The DSL is handed
`PostsController.show`, which is unapplied, so it needs an instance. It
builds one per controller type at registration and reuses it. Controllers
are stateless `Sendable` structs, so this is safe. A struct with no stored
properties has `init()` for free. If `@Inject` arrives later, it must keep
that true, or it amends this ADR.

### 7. Path helpers: the route value *is* the helper

`Root`, `Get` and `Resources` values carry their pattern. Their methods
build a `RoutePath`:

| Declaration | Helper | Rails |
|---|---|---|
| `Root(…)` | `Routes.root.path()` → `/` | `root_path` |
| `Resources(param: "slug", index:, show:)` | `.path()` → `/posts`, `.path(slug)` → `/posts/my-slug` | `posts_path`, `post_path(post, slug:)` |
| `Get("feed.xml", …)` | `.path()` → `/feed.xml` | `feed_path(format: :xml)` |
| `Get(":slug", …)` | `.path(slug)` → `/about` | `page_path(slug)` |

`path(_:)` is typed by `P`. It percent-encodes the segment. A `Get` without a
placeholder has no `path(_:)`: it is a compile error. `RoutePath.query(_:)`
takes `KeyValuePairs<String, String?>`. It drops `nil` values and encodes
the rest, which is what `posts_path(page:, q:)` needs. Renaming or deleting
`Routes.posts` breaks every template that links to it **at compile time**.
Changing its URL moves every link with it. That is the whole pitch, and it
takes no codegen.

Known soft spots, stated:

- **Declared twice.** A linked route is a `static let` *and* a line in
  `body`. Forget the body line and the helper links to a 404. Swift
  cannot enumerate a type's statics, so this cannot be checked at boot.
  The two lists sit next to each other in one file, and `cumulus routes`
  shows what is served. Routes nobody links to (`/up`, `/robots.txt`) are
  written inline and declared once.
- **Shape presence is not in the type.** `Routes.categories.path()`
  compiles, even though categories have no index. (Since ADR 0108 the call
  logs an error in every build instead.) In debug the call
  asserts that the resource declared a collection action. In release it
  returns the path, so the link 404s. Phantom-typing each combination of
  actions is combinatorial once M2's seven roles arrive.
- **Absolute URLs** (`post_url`, `root_url` in OG tags, the feed and the
  sitemap) need an origin. `RoutePath` stays origin-relative. #118 decides
  where the origin comes from (configuration or the request's `Host`), since
  the feed and sitemap are its pull. #123 uses the same answer for the
  layout's OG tags.

- *Rejected: a `@Routes` macro that reads `body` and emits `enum Paths`.*
  It would give PRD §4.3's exact spelling and a single declaration. But it
  needs swift-syntax, which #101/#110 may still refuse, and it only works
  on literal syntax. More magic than it's worth while a plain value does
  the job.
- *Rejected: a table of stored properties registered by `Mirror`.* This
  removes the double listing and would print helper names. But it cannot
  express `Group` scoping without nesting tables, and it makes
  registration order depend on reflected property layout.
- *Rejected: hand-written string helpers (`"/posts/\(slug)"`).* A renamed
  route compiles and ships broken links, which is Rails' failure mode
  without Rails' generated helpers.

## Rails analogue and the divergence

`config/routes.rb`, `before_action`, `CurrentAttributes`, `*_path`. The
Cumulus design diverges in four ways:

1. Routes name methods, not `"posts#show"` strings, and the set of actions
   is the set of method references, checked by the compiler.
2. A member param arrives as a typed argument, and a bad one is a 404.
3. Helpers are methods on the declared route value, not generated
   globals, so a route has to be named to be linked.
4. There is no implicit `(.:format)`, and no fall-through past a literal
   segment.

## Consequences

- #112 implements everything above except `Namespace`/`Resources(in:)`
  and M2's roles. Its tests are the Prose table against stub controllers,
  the catch-all matrix, 404 shapes, and filter order. The negative case
  for decision 1 is a *compile* error, so #112 pins it with a typecheck
  probe, not an HTTP test. #112 also updates `CumulusFixtures.configure`
  and `cumulus new`'s `routes.swift` to `Root(PagesController.home)`
  (ADR 0006's promise), along with the "plain Vapor until the routes ADR"
  notes in `Controller.swift`, the fixture README and the skill.
- #113 no longer needs its own ADR. It implements `RequestLocal`,
  `RequestScope`, and the fixture's one filter against decision 4. Its
  sketch's `@RequestLocal static var` spelling is superseded.
- #114 prints `routeTable` as decision 6 describes. It has no helper
  column.
- #118 owns the origin for absolute URLs.
- The cumulus-conventions skill's "Controllers and routing" section
  documents this syntax.
