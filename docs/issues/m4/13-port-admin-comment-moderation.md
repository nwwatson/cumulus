---
title: "Port: admin comment moderation — pending/approved tabs, approve, reject, delete"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [11-port-comments]
---
## Milestone & why now
M4. The PRD says comments are "threaded, moderated". Prose's admin
(`admin/comments_controller.rb`, `admin/comments/index.html.erb`,
`routes.rb:110`) has:
- **index:** filtered by `pending` (`approved: false`) or `approved`,
  with filter tabs.
- **update:** approve (`approve!`) or reject (`approved: false`),
  redirecting with HTML only.
- **destroy:** a **hard** delete.

Local comments start approved, so in Prose the pending tab fills only
from fediverse replies (M5). The port needs the screen so that a
comment can be taken down, and the demo shows reject and delete.

## App-developer API
App code, using existing `Resources` under the admin namespace:
```swift
static let comments = Resources(Admin.CommentsController.self, param: "id",
    only: [.index, .update, .destroy])
```

## Rails analogue / deliberate divergence
This is a straight port.

## Acceptance Criteria
- [ ] `/admin/comments` lists comments newest first, with each one's
      post and author. `?filter=pending` and `?filter=approved` filter.
      The tabs mark the active one.
- [ ] Approve and reject set `approved` and redirect back with a notice.
      A rejected comment no longer renders on the post page. Tests.
- [ ] Delete removes the comment document and its replies (Prose's
      `has_many :replies, dependent: :destroy`, `comment.rb:8`). The ADR
      0040 §8 explicit-call rule applies: write the cascade in the
      action. Test.
- [ ] Every action requires the admin session. An anonymous request
      redirects to sign-in. Test.
- [ ] The admin sidebar links to Comments with a pending count.

## Tests
prose-swift `AppTests`.

## Out of scope
- The `comment.approved` webhook (M5).
- Bulk moderation. Prose has none.
