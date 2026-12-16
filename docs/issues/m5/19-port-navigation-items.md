---
title: "Port: navigation items — header, footer and social links, with their admin (move and reorder)"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B (admin parity). prose-swift's header still renders the
pre-September model: a hard-coded "Home" plus every live page with
`showInNavigation` (`components/masthead.html:23-28`, `Page.navigation`
in `Page.swift:36-40`, loaded by `LoadSiteContext.swift:11`). Prose
replaced that with a `navigation_items` table and dropped the two page
columns (`db/migrate/20260918120000_create_navigation_items.rb:4-19`).
The footer in the port has only the copyright line
(`components/site_footer.html:1-6`).

Prose's behaviour:
- **Model** (`navigation_item.rb`): `label` (stripped, present, at most 50),
  `url` (stripped, present, at most 2048), `location` (`header`, `footer`,
  `social`), `position`, `open_in_new_tab`. Index on `(location, position)`
  (`db/structure.sql:288`).
- **URL rule** (`navigation_item.rb:9-11,55-63`): header and footer take an
  internal path (`/about`, not `//host`), an `http(s)` URL or a `mailto:`;
  social takes only `http(s)`. Messages: `en.yml:4-5`.
- **Position:** a new item, or one moved to another location, goes last
  (`append_to_location`, `:20,65-67`). `ordered` is `(position, id)`.
- **reposition!(location, ids)** (`:26-37`): rewrites positions to the
  given order, ignores ids not in that location, appends the missing ones.
  **move(direction)** (`:39-47`) swaps with a neighbour; the ends do nothing.
- **Social icon** (`navigation_item/social_platform.rb`): x, github,
  linkedin, bluesky, youtube, instagram, facebook, threads, mastodon by host
  (or `/@user` path), rss by a `/feed` or `/rss` path, else website. SVG
  paths in `navigation_helper.rb` `SOCIAL_ICONS`.
- **Public render:** `_header_nav.html.erb` (the nav, only when there are
  items, `aria-current="page"` on an internal link to the current path);
  `_footer.html.erb` (footer links, social icons with an `sr-only` label,
  copyright). `navigation_link` adds `target="_blank" rel="noopener
  noreferrer"` for `open_in_new_tab` (`navigation_helper.rb:24-27`).
- **Admin** (`admin/navigation_items_controller.rb`, `routes.rb:133-136`,
  path `/admin/navigation`, no `show` or `new`): `require_admin`; index has
  one section per location with its list and an inline add form; create and
  failed create re-render index with the failing form in its section (422);
  edit, update and destroy redirect to `#<location>`; `PATCH :id/move`
  with `direction=up|down` is the no-JS fallback; `PATCH reorder`
  (`location`, `ids[]`) answers 204, or 422 for an unknown location, and is
  sent by `sortable_controller.js` after a drag (on failure it reloads).
- **Cache:** `NavigationItem::Cacheable` caches each location (Solid
  Cache) and expires on commit.

## App-developer API
App code (prose-swift):
```swift
@Model("navigation_items")
struct NavigationItem {
    var id: ObjectID; var label: String; var url: String
    var location: Location; var position: Int = 0; var openInNewTab = false
    enum Location: String, Codable, Sendable, CaseIterable { case header, footer, social }
    static var ordered: Query<NavigationItem> { NavigationItem.sort(\.position).sort(\.id) }
    static func reposition(_ location: Location, ids: [ObjectID], on db: Database) async throws
    var socialPlatform: SocialPlatform { … }
}

// The segment is the controller's name (Resources.swift:9): NavigationController → /admin/navigation
static let adminNavigation = Resources(in: admin,
    index: …, create: …, edit: …, update: …, destroy: …)
// Member is POST-only (Member.swift:29): Prose's PATCH becomes a POST
static let moveAdminNavigationItem = Member(of: adminNavigation, post: "move", …)
// No collection PATCH exists; a singular resource's update serves it
static let adminNavigationOrder = Resource("admin/navigation_order", update: …)

struct RequireAdmin: BeforeFilter { … }   // Rails `require_admin`
```
`sortable_controller.js` ports with one change: the body is
`URLSearchParams` (`location=…&ids[]=…`), because `req.form` reads only
URL-encoded bodies (the port's `autosave_controller.js:77-84` precedent).

## Rails analogue / deliberate divergence
- No cache: `LoadSiteContext` reads the three locations in one query per
  public request (`location` index), as ADR 0068 has no cache store. At
  Prose's size that is one indexed read.
- `reposition!`'s transaction becomes a loop of per-item
  `updateAll(.set(\.position, …))`, each idempotent. A concurrent reorder
  can interleave; the next reorder repairs it.
- Routes: `move` is a `POST` member, not `PATCH` (Cumulus has no PATCH
  member, `Member.swift:29`); `reorder` is `PATCH /admin/navigation_order`
  (a singular `Resource`'s update), answered with `FormOutcome`'s JSON twin
  (200 `{}`) instead of 204, since `sortable_controller.js` reads only
  `response.ok`.
- `RequireAdmin` is new here (Rails `authorization.rb:6-10`): a writer is
  redirected to the admin root with "You are not authorized to perform this
  action." Drafts 17, 20 and 21 reuse it; whichever lands first adds it.

## Acceptance Criteria
- [ ] `NavigationItem` with the validations above; each URL rule has a
      passing and a failing test (`/about` ok, `//evil.com` and
      `javascript:alert(1)` refused everywhere, `mailto:` refused for
      social). Prose's messages. Tests.
- [ ] Creating, or moving an item to another location, puts it last;
      `ordered` is `(position, id)`. Tests.
- [ ] `reposition` writes the given order, ignores foreign ids, appends
      omitted ones; `move` swaps with the neighbour and does nothing at the
      ends. Tests.
- [ ] `socialPlatform` returns each of the eleven values for a sample URL,
      `www.` stripped and subdomains matched; an unparsable URL is
      `website`. Table test.
- [ ] `Page.showInNavigation`, `Page.position` and `Page.navigation` are
      removed; `Current.navigation` holds the three locations. Seeds add
      Prose's migration default ("Home" `/` in the header) plus footer and
      social samples. The importer's `show_in_navigation`/`position` page
      fields are deleted (Prose never ran in production, so nothing is
      carried over).
- [ ] The public header renders header items (no nav when empty) with
      `aria-current="page"` on the current internal path; the footer renders
      footer links, social icons with `sr-only` labels, then the copyright.
      `openInNewTab` adds `target="_blank" rel="noopener noreferrer"`.
      Tests on rendered HTML.
- [ ] Admin: `/admin/navigation` shows three sections with inline add
      forms; a failed add re-renders index 422 with the error in that
      section only; edit, update, destroy and move redirect to
      `#<location>` with Prose's notices ("Link added." etc.). Tests.
- [ ] `PATCH /admin/navigation_order` (`Accept: application/json`) answers
      200 and stores the order; an unknown location answers 422 and writes
      nothing. Tests.
- [ ] A writer gets the not-authorized redirect on every action, including
      reorder; signed out redirects to sign-in; no form token is refused.
      Tests.
- [ ] The sidebar shows "Navigation" under System, to admins only
      (`_admin_sidebar_content.html.erb:65`).
- [ ] Manual check, recorded in the PR: drag to reorder, then the up/down
      buttons with JavaScript off.

## Tests
prose-swift `AppTests` against a real Mongo (`AdminBrowser`, `LayoutTests`).

## Out of scope
- A navigation cache (ADR 0068).
- Nested menus: Prose has none.
- Email footer social links: those are `email_social_*` settings (21).
