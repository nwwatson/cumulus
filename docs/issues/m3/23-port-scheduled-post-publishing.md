---
title: "Port: scheduled post publishing — the scheduled status in the admin form and the every-minute job"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [06-queue-recurring-jobs]
---
## Milestone & why now
M3, PRD §5: "scheduled post publishing". ADR 0026 fenced "the
scheduled-post future check" to M3 and ADR 0028 §2 says "M3 settles
this when it offers scheduling" about the status select. prose-swift's
`Post.Status` already has `.scheduled` and `Post.live` already includes
scheduled posts whose time has passed; the admin form cannot set it and
nothing flips the status. Work happens in `../prose-swift` via `/port`.

Rails sources: `concerns/publishable.rb`, `post/publishable.rb`,
`jobs/publish_scheduled_posts_job.rb`,
`views/admin/posts/_settings_fields.html.erb`,
`javascript/controllers/status_toggle_controller.js`.

## App-developer API
```swift
struct PublishScheduledPostsJob: Job {               // Every(.minute, …)
  func perform(_ context: JobContext) async throws {
    for var post in try await Post.readyToPublish.all(on: context.db) {
      try await post.publish(on: context.db)
    }
  }
}

extension Post {
  static var readyToPublish: Query<Post> { Post.where(\.status == .scheduled, \.publishedAt <= .now) }
}
```

## Rails analogue / deliberate divergence
As the Rails files above. Note for the port: because `Post.live`
already shows a scheduled post once its time passes, the job changes
the status label, not visibility. What depends on the *transition* is
the new-post notification (draft 24), so the job must go through the
same publish path the admin does.

## Acceptance Criteria
- [ ] The admin form always offers Draft, Scheduled and Published;
      `formOptions`' "only when already scheduled" workaround from #218
      is removed, and after a 422 the select shows the submitted status.
- [ ] Choosing Scheduled reveals the publish-time field
      (`status_toggle_controller.js` ported); with JavaScript off the
      field is visible.
- [ ] Saving as scheduled with a future time stores it; with a blank or
      past time it is a 422 with Prose's `future` message on
      `publishedAt`; tests `scheduledNeedsFutureTime`.
- [ ] Editing an already scheduled post without touching the time does
      not re-run the future check after the time has passed (Prose:
      `if scheduled? && published_at_changed?`); test
      `unchangedPastScheduleStillSaves`.
- [ ] A scheduled post is absent from public pages before its time and
      present at it, with no job run (pins `Post.live`).
- [ ] `PublishScheduledPostsJob` at or after the time sets `published`
      and keeps `publishedAt`; before the time it changes nothing; run
      twice it is harmless; test `dueDraftIsPublishedOnce`.
- [ ] The admin posts index's Scheduled tab lists scheduled posts.
- [ ] The recurring schedule is declared in `configure.swift`.
- [ ] Every framework gap met is filed here as `kind:gap` and added to
      the M3 ledger.

## Tests
prose-swift `AppTests`: `TestBrowser` for the form, the queue's test
mode for the job, injected clock, real MongoDB.

## Out of scope
- The API's `schedule`/`publish`/`unpublish` endpoints (M5). Autosave.
  Federation and webhooks on publish.
- Subscriber notification on publish (draft 24).
