---
title: "Port: writers edit only their own posts — one post rule for the admin, the REST API and MCP"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B. Owner decision 2 (2026-12-15), "fix the defects", plus the
owner's answer the same day: **writers only edit their own posts.**

Prose has two roles, `admin` and `writer` (`prose-rails/app/models/user.rb:9`).
Its admin finds a post by slug alone
(`app/controllers/admin/posts_controller.rb:63-64`, `set_post`). So a
writer can edit, publish or delete any post, and so can any API token or
MCP client, because every token belongs to a user.

prose-swift ports this as Prose has it (`origin/master`):
- `User.Role` is `admin` or `writer` (`app/models/User.swift:40-41`).
- `Post.authorID` is the author's identity (`Post.swift:39`, indexed at
  :73).
- `Admin.PostsController` finds posts by slug alone in `edit`, `update`
  and `destroy` (`AdminPostsController.swift:83,93,116`).
- `index` lists every post (:41).

The same unscoped lookup reaches every page nested under a post:
- versions, with "Save version", the diff and restore
  (`admin_posts_routes.swift`, ADR 0064);
- autosave (#403).

M5 adds more pages under a post:
- the post dashboard (29);
- AI chat and images (39, 40);
- the featured image (23);
- the API (36) and MCP (37).

Drafts 36 and 37 already require the API and MCP to use the admin's post
rule. This draft is that rule, built once.

## App-developer API
App code (prose-swift):
```swift
extension Post {
    /// The posts `user` may change. Admins: every post. Writers: the posts they author.
    /// Rails analogue: `Current.user.admin? ? Post.all : Current.user.posts`.
    static func editable(by user: User) -> Query<Post> {
        user.role == .admin ? Post.where() : Post.where(\.authorID == user.identityID)
    }
}

// Admin.PostsController.edit / update / destroy, versions, autosave, …
let post = try await Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)

// API v1 and MCP tools (36, 37) call the same scope with the token's user.
```

## Rails analogue / deliberate divergence
The analogue is scoping the lookup with `current_user.posts.find_by!(slug:)`,
which turns another user's post into a 404, and Pundit-style policies
when there are more.

The divergence: one named query scope, used by every caller, instead of a
policy object. There is one rule and one model, so a policy layer would
be more magic than it is worth.

## Acceptance Criteria
- [ ] `Post.editable(by:)` returns every post for an admin and only the
      writer's own posts for a writer. Mongo integration test with two
      writers and an admin.
- [ ] **Admin posts:**
      - A writer's edit, update and destroy of another writer's post
        answer 404 and change nothing.
      - An admin can still edit any post.
      - Request tests for each action.
- [ ] **Admin index:** a writer's list shows only their own posts, and the
      tab counts count only those. An admin's list is unchanged. Test.
- [ ] **Every page nested under a post** uses the scope, and a writer gets
      404 on another writer's post. That covers:
      - versions (index, create, show, restore);
      - autosave;
      - those M5 adds: the post dashboard (29), AI chat and images (39,
        40), the featured image (23).
      Today's routes get a request test each. Each M5 draft adds the
      criterion for its own page, citing this draft.
- [ ] **The API and MCP** (36, 37) look posts up through
      `Post.editable(by:)` with the token's user, for update, delete,
      publish, schedule, unpublish and `set_featured_image`. A writer's
      token on another writer's post answers 404 (MCP: a tool error).
      This is stated as a criterion in 36 and 37, which depend on this
      draft.
- [ ] Creating a post still sets `authorID` to the signed-in user's
      identity. A writer cannot set `authorID` through the form, the API
      or MCP. `authorID` is not in `Post.Draft`. Test.
- [ ] Reading stays open: writers still see every published post on the
      public site, and comment moderation is unchanged. This draft is
      about changing posts.

## Tests
prose-swift `AppTests`: Mongo integration and request tests.

## Out of scope
- Roles beyond `admin` and `writer`. Changing a post's author. Per-post
  collaborators.
- Restricting what writers may do outside posts. Settings, categories,
  tiers, comps and tokens are made admin-only by their own drafts (17,
  20, 31, 34, 35).
