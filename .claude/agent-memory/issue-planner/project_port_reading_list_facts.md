---
name: cumulus-port-reading-list-facts
description: Facts read or probed while planning #472 (reading list port) that later port plans reuse - no nesting under a singular Resource (Namespace covers a literal prefix), JSON-group token/404 ordering, "newest first" lists need explicit stamps, public-layout RequestLocal sites, card markup sites, planner worktree write hook
metadata:
  type: project
---

Planned 2026-12-17 (cumulus f6b6dba, prose-swift ace1337, prose-rails c176ff7). Re-check before citing.

- **`NestedResources`/`NestedResource` take `under: Resources<…>` only**; ADR 0064 decision 8 says a
  singular parent does not exist. A Rails block nested under a singular `resource` adds only a
  literal prefix, which `Namespace("x")` plus `Resources(in:)`/`Resource("name", in:)` declares
  (the admin has the same shape with `Root(in: admin, …)`). `Resources` derives its segment from the
  controller name, so the controllers live in a namespace enum (`ReadingList.ItemsController` →
  `items`), and files need a prefixed basename (SwiftPM unique basenames). Whether that is a "gap"
  was left to the owner; not compiled while planning.
- **Inside `Group(errors: .json)`**: the form-token failure is still the fixed 422 HTML page
  (returned, not thrown) and runs before the param parse and every filter; a param that does not
  parse is a JSON 404 before filters; `ModelNotFound<Post>` is 404 "Post not found";
  `ValidationFailed` is 422 with the full messages as one sentence, so a base error
  (`errors.add(base:)`) comes out verbatim.
- **ADR 0070 decision 9's table fixes body shapes per port issue** (most are `URLSearchParams` →
  `req.form`, including `x[]` arrays); an issue saying "JSON bodies" loses to it. `req.form` with
  no body is a `FormError` (400/415), where Rails treats a missing param as nil.
- **"Newest first" lists**: BSON dates are whole ms and the ObjectId tail is random, so Rails'
  `order(created_at: :desc, id: :desc)` does not order same-ms writes. A batch that must keep an
  order gets explicit stamps 1 ms apart through `Model.insert(_:on:)`; tests seed items with
  explicit old dates rather than writing twice in a row.
- **No pluck/projection** (#515 open, "not blocking"): "ids of live X" loads whole documents. Add
  the port as a caller on #515 and mark `TODO(cumulus#515)`.
- **Public layout request locals** are set by filters in the outer public group and by exactly two
  test render scopes: `LayoutTests.render` and `PostsViewTests.render` (`FeedTests` renders XML,
  not the layout). A new local read by `layouts/public.html` must be set in both.
- **The post card markup is in five places** (`post_card.html`, `featured_post.html`,
  `authors/show.html`, `tags/show.html`, `categories/show.html`) plus `posts/show.html`'s meta row;
  whole-string pins of them are in `ComponentTests`, `PostsViewTests` and `LayoutTests`.
- **Template compiler accepts** (binary run, generated Swift not type-checked): a bare `hidden`
  attribute, `@window` inside an attribute value, `<meta>` inside `@if let … { } @else { }`,
  `<turbo-frame>` inside `@if`.
- prose-swift README has per-feature prose: public pages under `## Pages`, admin features as `###`
  under `## Admin`.
- **A planner session is pinned to its own cumulus worktree**: a PreToolUse hook refuses `Write`
  to another worktree's `docs/plans/`. When asked to plan issue N from issue M's worktree, write
  the plan to the scratchpad and hand the path back; do not route around the hook with a shell
  write.

**Why:** the issue made the port conditional on a routing check, and several criteria ("401 JSON
for every write", "JSON bodies", "newest first") only hold with the orderings above.

**How to apply:** any port with fetch-driven JSON writes in the public group, a list ordered by
save time, or a change to the public layout or post cards. Related: [[cumulus-routes-dsl-facts]],
[[cumulus-port-handles-facts]], [[cumulus-port-navigation-facts]], [[cumulus-macro-and-bson-facts]].
