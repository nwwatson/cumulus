# 0037 — `Resources` serves `GET <base>/new/edit` as `edit("new")`

**Status:** accepted · 2026-12-08 · extends 0010 (§3) and 0027 (decision 1); supersedes neither

Decided in #260. Found in the review of #218, the admin posts port (M2).

**The Prose need.** Prose's admin posts take a slug (`resources :posts,
param: :slug` under `namespace :admin`). `beforeValidation` derives the
slug from the title, so a post titled "New!" gets the slug `new`. The
controller then redirects to `Routes.adminPosts.editPath("new")`, which is
`/admin/posts/new/edit`. That URL is a **404**: routing-kit's `TrieRouter`
matches the `new` constant (the new-post form) and has no `edit` child
under it. It never backtracks to `:slug` (ADR 0010 §3). Rails serves the
same URL as `edit` with `params[:slug] == "new"`.

To work around this, prose-swift added `Slug.reserved = ["new"]` with a
validation rule and three tests. Prose itself has no such rule. M2 is the
first milestone with a `Resources` that declares both `new` and `edit`
over a free-form param, so this is where the gap first bites.

## The surface

Nothing new for the app developer. The table and the helper stay the way
#218 wrote them:

```swift
// prose-swift app/config/admin_posts_routes.swift
static let adminPosts = Resources(
    in: admin, param: "slug",
    index: Admin.PostsController.index, new: Admin.PostsController.new,
    create: Admin.PostsController.create, edit: Admin.PostsController.edit,
    update: Admin.PostsController.update, destroy: Admin.PostsController.destroy)

// Admin.PostsController.create, after a successful save
return .redirect(to: Routes.adminPosts.editPath(post.slug), notice: "Post created.")
```

```
GET /admin/posts/new          → Admin.PostsController#new        (unchanged)
GET /admin/posts/new/edit     → Admin.PostsController#edit, slug = "new"   (was 404)
GET /admin/posts/hello/edit   → Admin.PostsController#edit, slug = "hello" (unchanged)
```

The port then deletes `Slug.reserved`, its validation rule and its three
tests in the same change. They exist only for this gap.

## Decisions

### 1. When a `Resources` declares both `new` and `edit`, it also registers `GET <base>/new/edit`

- The extra route's path is all literals: `<base>` + `["new", "edit"]`.
  Its handler is the `edit` handler, with the member value fixed to
  `"new"` and also set as `req.parameters[<param>]`, so filters see what
  they see on `:param/edit`. The rest is the same:
  `P("new")`, then the filters, then `edit`, then encode. If
  `P("new")` is nil (for example `Int` or `ObjectId`), the response is
  404, the same as any unparseable member value.
- It is registered only when **both** `new` and `edit` are declared.
  Without `new`, nothing shadows `:param/edit`. Without `edit`, there is
  nothing to alias.
- **Only this one route.** It is the only member route that a
  `Resources` shadows with its own literal, on the one method (GET) where
  the literal exists. `PATCH`/`PUT`/`DELETE /posts/new` and the `_method`
  POST already reach the member actions, because Vapor's trie is keyed by
  method first (#260). `GET /posts/new` stays the new form, which is
  Rails' behaviour too. A member *page* whose value is `new` has no `show`
  URL in either framework.
- `editPath(_:)` is unchanged: `editPath("new")` already builds
  `/posts/new/edit`.

### 2. `cumulus routes` does not show it; boot validation counts it as taken

- The alias is a hidden route, like the `_method` POST handler (ADR 0027
  decision 2). It is not a row in `routeTable`, so `cumulus routes` /
  `App routes` print the same table as before. Its method and path go
  into the hidden list that later `routes(_:)` calls check, so a
  hand-written `Get("admin/posts/new/edit", …)` is still refused at boot
  with `RouteError.duplicate`.
- The reason: `rails routes` prints one `edit` row,
  `/posts/:slug/edit`, and that row is still true. The alias doesn't
  serve a different action or path shape. It only makes one value of
  `:slug` reachable that the trie would otherwise shadow. A second row
  would suggest a route the developer declared, and it would break the
  table's "one row per role" reading (ADR 0010 §6).
- The `edit` row's doc comment and the `routeTable` doc both name the
  alias, so a reader who finds it in Vapor's own route list can trace it.

### 3. What stays as ADR 0010 §3 says

The router rule is unchanged: a literal beats a parameter at every
segment, and nothing backtracks. This ADR patches the one place where a
`Resources` collides with itself. Collisions *between* routes stay
documented consequences: a `Page` whose slug is `categories` is still
unreachable at `/categories`. So is a slug equal to any literal an app
declares next to the param.

**Not covered:** a route *nested* under a member whose value is `new`
(Prose's `admin/posts/:slug/post_versions`, not yet ported) would be
shadowed the same way. Nested resources have no ADR yet. Whichever ADR
introduces them decides whether the alias extends to them.

## Rails analogue and the divergence

Rails' journey router tries routes in declaration order and falls through
on a miss, so `/posts/new/edit` reaches `edit` with no special case. Cumulus
can't fall through: Vapor's trie commits at each segment, and adding
backtracking means changing routing-kit. So Cumulus registers the one URL
that Rails reaches by fall-through. The behaviour matches Rails for every
URL a `Resources` serves, apart from the `show`-of-`new` case, which Rails
can't serve either.

## Consequences

- ADR 0010 §3 gains a sentence pointing here. Its consequence list
  ("unreachable") still holds for collisions between routes.
- ADR 0027 decision 1's line "A post whose slug is `new` has no reachable
  member page" is narrowed: such a post has no `show` page, but its edit
  page and its update and destroy actions are reachable.
- Implementation (#260): `Resources.collect` adds the row with
  `listed: false`. `RouteHandler` gains a member shape that takes a fixed
  raw value instead of a placeholder name. Tests cover: GET
  `/posts/new/edit` reaches `edit` with `"new"`; `/posts/new` is still
  the form; no alias without `new` or without `edit`; an `Int` param
  404s; filters run; the alias is absent from `routeTable`; a hand-written
  duplicate is refused.
- prose-swift removes `Slug.reserved`, its rule and its three tests.

## Rejected

- **Keep the rule and let apps reserve `new`.** Every `Resources` with a
  free-form param and both `new` and `edit` would need its own
  `Slug.reserved`, and the reason is a router detail the app shouldn't
  have to know. The port would also diverge from Prose, which has no
  such rule.
- **Backtracking in routing-kit (a fork or patch).** This fixes every
  collision, but it means forking a dependency, which needs its own ADR,
  and it changes the precedence ADR 0010 settled. That is too much for
  one URL.
- **A responder that retries a 404 against the parameter route.** Vapor
  picks the route before middleware runs, so this needs a custom
  `Responder` that re-resolves paths. That is more magic than it's worth.
- **List the alias as its own `cumulus routes` row.** It would be honest
  about Vapor's registrations, but it shows a route nobody declared and
  breaks the table's one-row-per-role reading (decision 2).
