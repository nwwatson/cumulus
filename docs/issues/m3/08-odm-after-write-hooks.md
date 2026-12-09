---
title: "ODM: after-write hooks that can enqueue — or the queue ADR's verdict that an explicit line wins"
labels: [complexity:high, area:odm, kind:feature]
depends_on: [01-design-queue, 04-queue-enqueue-claim-retry]
---
## Milestone & why now
M3. ADR 0026: "No after-callbacks. `afterCreate` and `afterSave` arrive
with the first need: M3's post notification". That need is here.
`post/notifiable.rb` uses `after_commit … if: :notify_subscribers?`
(`saved_change_to_status? && published? && subscribers_notified_at.nil?`)
so the admin editor, the API, MCP and the scheduled-post job all notify
the same way. `subscriber/list_subscribable.rb` uses `after_create` to
join the default mailing lists.

The queue ADR (draft 01, question 8) decides between a hook and an
explicit line after `save`. This issue implements whichever it chose.

## App-developer API
If the hook wins:
```swift
extension Post {
  func afterSave(_ write: WriteContext, was previous: Post?) async throws {
    guard status == .published, previous?.status != .published else { return }
    …claim, then write.queue.enqueue(SendPostNotificationsJob(postID: id))
  }
}
```
If the explicit line wins, nothing is added to CumulusData; the port
writes `try await post.notifySubscribersIfNewlyPublished(on: db, queue:)`
at each call site that publishes, and this issue closes with the ADR
reference and a note listing those call sites for draft 24.

## Rails analogue / deliberate divergence
`after_create`, `after_save`, `after_commit`, `saved_change_to_*?`.
Divergence: CumulusData does no dirty tracking (ADR 0026 decision 7), so
"did status change" needs the previous value handed to the hook or
compared by the caller. There are no transactions, so "after commit" is
"after the write returned".

## Acceptance Criteria
- [ ] If the hook was chosen: it runs once after a successful `create`
      and `save`, never after a write that failed validation or was
      refused by the database; tests `afterSaveRunsOnce`,
      `afterSaveSkippedOnInvalid`, `afterSaveSkippedOnDuplicateKey`.
- [ ] If the hook was chosen: it can tell a status change from a save
      that left status alone, by the ADR's mechanism; test
      `afterSaveSeesPreviousValue`.
- [ ] If the hook was chosen: a hook that throws surfaces the error to
      the caller, and the doc comment says the document is already
      written.
- [ ] If the hook was chosen: CumulusData does not import CumulusQueue
      (the dependency runs the other way in `Package.swift`); the
      enqueue capability reaches the hook as the ADR says.
- [ ] If the explicit line was chosen: this issue is closed with the ADR
      section linked and no code, and ADR 0026's "arrive with the first
      need" sentence is amended.
- [ ] Either way, the cumulus-conventions skill states the idiom.

## Tests
Mongo integration for the hook path. None for the verdict path.

## Out of scope
- Dirty tracking or `changes`. Around-callbacks. `after_destroy`.
- Running hooks from query-level updates (draft 07 says they are
  skipped).
