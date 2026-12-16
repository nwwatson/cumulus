---
title: "Port: post visibility and the paywall — choose it in the admin, gate the page for members and staff, and stop the RSS and search leaks"
labels: [complexity:high, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B, and the gate draft 32 (paid memberships) unlocks. prose-swift
stores `Post.visibility` (`app/models/Post.swift:19,44`) and imports it,
but:
- the admin can't set it: `Post.Draft` has no `visibility`
  (`Post+Draft.swift:15-29`), so every saved post resets to public;
- `canView` is `post.visibility == .public` (`PostsController.swift:72-74,85`):
  a signed-in member or admin sees the paywall too;
- the RSS feed puts every live post's full body in `content:encoded`,
  members-only and paid included (`FeedsController.swift:13-15`,
  `feeds/index.rss:16`).

Prose's behaviour:
- **Model** (`post/accessible.rb`): `visibility` public, members_only,
  paid_only. `accessible_by?(subscriber)`: public yes; no subscriber no;
  members-only needs a confirmed subscriber; paid-only needs
  `subscriber.paid_member?` (`:8-15`), an active membership
  (`subscriber/billable.rb:8-14`).
- **Who sees the body** (`concerns/membership_access.rb:6-12`): public, or
  any signed-in staff user (admin or writer), or `accessible_by?`.
- **Page** (`posts/show.html.erb:43,102`): the body, TOC and comments when
  allowed; else the teaser and `_paywall`. Members-only says "Subscribe to
  read" and links home; paid-only links to `/memberships` only when payments
  are configured (`posts/_paywall.html.erb:5-15`).
- **Admin:** a visibility select with help text in the settings
  (`admin/posts/_settings_fields.html.erb:57-63`); `:visibility` permitted
  (`admin/posts_controller.rb:72`).
- **Leaks** (ledger, owner decision 2): RSS `content:encoded` is
  `post.content` for every post (`feeds/index.xml.builder:17`), and so are
  the REST API, MCP `get_post` and the JSON and Markdown exports
  (`exports/json_exporter.rb:96`, `markdown_exporter.rb:51`). Only
  ActivityPub checks (`activity_pub/article_serializer.rb:32`). One more,
  not in the ledger: search snippets are cut from the whole body
  (`post/searchable.rb:17-32`), so a search shows 32 words from anywhere in
  a paid post; the port copies that (`helpers/SearchSnippets.swift:38`).

Owner decision 2 recommends fixing the paywall leaks; with Prose never
having run in production it now leans firmly to "fix". This draft fixes the
two leak sites it owns (RSS, search snippets). The others are fixed where
they are ported: REST API (36), MCP `get_post` (37), exports (43) — each
of those drafts must carry a "gated body is not served to a reader who
can't view it" criterion. ActivityPub (47) keeps Prose's check.

## App-developer API
App code (prose-swift):
```swift
extension Post {
    /// Rails `can_view_post?` + `accessible_by?`.
    func isViewable(by viewer: Viewer) -> Bool {
        switch visibility {
        case .public: true
        case _ where viewer.isStaff: true
        case .membersOnly: viewer.subscriber?.isConfirmed == true
        case .paidOnly: viewer.isPaidMember        // false until 32
        }
    }
}
struct Viewer: Sendable { var isStaff: Bool; var subscriber: Subscriber?; var isPaidMember: Bool }
extension Current { static let viewer = RequestLocal<Viewer>() }   // set by ResumeIdentity's session read
```

## Rails analogue / deliberate divergence
`Post::Accessible` and `MembershipAccess`, with one `Viewer` value built
once per request (the session is already resumed in `ResumeIdentity.swift:22`).
Divergences, all leak fixes: the feed and search snippets.
`paid_member?` is false for everyone until draft 32 adds memberships and
sets `Viewer.isPaidMember`; until then a paid post is readable by staff
only, and the paywall shows no upgrade link (payments are not configured).

## Acceptance Criteria
- [ ] The post settings have a visibility select (Public, Members only, Paid
      members only) with Prose's help text; saving stores it, autosave
      included; an unknown value is refused. Tests.
- [ ] Visibility matrix, one test per cell, for public, members-only and
      paid-only posts: anonymous; an unconfirmed subscriber cookie (none is
      set, so anonymous); a confirmed subscriber; an unsubscribed one; a
      signed-in admin; a signed-in writer. The body, TOC and comments show
      exactly where Prose shows them; elsewhere the teaser and the paywall.
- [ ] The paywall: members-only says "Subscribe to read" linking home;
      paid-only shows no upgrade link while payments are not configured
      (32 adds it). Test.
- [ ] The gated page's HTML contains no text from past the teaser: a
      sentinel sentence at the end of a members-only body is absent from the
      page for an anonymous reader (the seeds' `membersOnlySentinel`). Test.
- [ ] RSS: a members-only or paid-only item has title, description, link,
      date, author and categories but no `content:encoded`; public items are
      unchanged. The sentinel is absent from `/feed.xml`. Test.
- [ ] Search: a query matching only past the teaser of a gated post still
      lists the post (Prose's match) but its card shows no snippet from past
      the teaser; the sentinel is absent from `/?q=…`. Test.
- [ ] Meta description, JSON-LD and the featured hero use at most the
      teaser for a gated post (they do today: `seoDescription` is 155
      characters). Test with the sentinel on the post page's `<head>`.
- [ ] `PostsController`'s doc comment and the `canView` line are updated;
      comments on gated posts stay as Prose has them (any identity can post
      to a live post: `CommentsController.swift:17-20`), recorded in the
      PR.

## Tests
prose-swift `AppTests` against a real Mongo: `PostsControllerTests`,
`FeedsControllerTests`, `AdminPostsFormTests`.

## Out of scope
- Memberships, `paid_member?` and the upgrade link (31, 32).
- The REST API, MCP and export leak fixes (36, 37, 43).
- Gating comments or loves by visibility: Prose doesn't.
- Hiding gated posts from listings, the sitemap or search results.
