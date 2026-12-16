---
title: "Port: ActivityPub post federation — Create/Update/Delete fan-out with a 2-minute coalesced Update"
labels: [complexity:high, area:port, kind:feature]
depends_on: [46-port-activitypub-actor-and-inbox, 55-queue-public-delayed-enqueue]
---
## Milestone & why now
M5, track E, kept only if owner decision 1 keeps ActivityPub. Draft 46
lets the fediverse follow the site and reply; this draft sends posts to
those followers.

Prose's behaviour:
- **Triggers** (`app/models/post/federatable.rb`), only while federation
  is enabled, and on the model so every publish path federates the same
  way (`:1-4`):
  - status changes to published: a Create (`:22-24`);
  - status leaves published: a Delete (`:25-27`);
  - a published post saved with a changed title, subtitle, plain body or
    visibility: an Update, **delayed 2 minutes** and carrying the
    post's `updated_at` (`:8-10,30-32,38-40`);
  - a published post destroyed: a Delete (`:17,34-36`).
- **Fan-out** (`app/jobs/federate_post_job.rb`): builds the activity
  (`activity_pub/activities.rb`: Create and Update wrap the Article,
  Update ids carry the timestamp, Delete wraps a Tombstone) and enqueues
  one `DeliverActivityJob` per follower inbox, shared inboxes first and
  de-duplicated (`fediverse_actor.rb:14-16`). A Create or Update for a
  post no longer live sends nothing. A coalesced Update whose post has
  changed again since it was enqueued sends nothing, because a newer job
  will (`:6-7,28`).
- **Delivery** (`app/jobs/deliver_activity_job.rb`, built in draft 46):
  5 attempts with polynomial backoff; 410 unfollows every follower on
  that inbox; another 4xx except 429 is logged and dropped; 429, 5xx and
  network errors retry; after the last attempt the delivery is dropped
  with a warning.
- **Paywall:** the Article for a members-only or paid post carries only
  a teaser and a link (`article_serializer.rb:31-40`, draft 46), so a
  visibility change federates an Update without the body.

**Framework gap: delayed enqueue is `package`.** The coalescing needs
"run this job in 2 minutes". `JobQueue.enqueue(_:availableAt:on:)`
exists but is `package` (`Sources/CumulusQueue/JobQueue.swift:263`).
ADR 0040 §11 (`docs/adr/0040-queue.md:479-484`) says it "becomes public
with the first caller" and names this one (`:39-41`). No M5 draft makes
it public. Draft 55 ("Queue: public delayed enqueue") is that gap, and
this draft depends on it. Prose's polling alternative (an every-minute
job scanning for stale posts) is not what Prose does and is not proposed.

## App-developer API
App code, with the gap's public call:
```swift
extension Post {
    func federateUpdate(queue: JobQueue, now: Date) async throws {
        try await queue.enqueue(FederatePostJob(action: .update, postID: id, postURL: url, updatedAt: updatedAt),
                                at: now.addingTimeInterval(120))     // the gap: public delayed enqueue
    }
}
```

## Rails analogue / deliberate divergence
`after_update_commit` and `after_destroy_commit` callbacks become explicit
calls from the few places prose-swift changes a post's status or deletes
it (the admin controller, the scheduled-publish job, `Post+Destroy`), as
prose-swift already does for notifications and webhooks. `set(wait:)`
becomes the gap's delayed enqueue.

## Acceptance Criteria
- [ ] Publishing a post (from the admin and from the scheduled-publish
      job) enqueues one Create fan-out; a test counts one
      `DeliverActivityJob` per distinct inbox, using the shared inbox
      when an actor has one.
- [ ] Unpublishing or deleting a published post sends a Delete with a
      Tombstone for the post URL, even though the post is gone. Tests.
- [ ] Saving a published post with a changed title, subtitle, body or
      visibility enqueues an Update available 2 minutes later; other
      changes (a tag, a featured flag) send nothing. Tests with a clock.
- [ ] Three saves within 2 minutes deliver one Update, the last; an
      Update whose post changed after it was enqueued sends nothing. Test
      running the queue with an injected clock.
- [ ] A Create or Update for a post that is no longer live sends nothing.
      Drafts never federate. Tests.
- [ ] With federation disabled, nothing is enqueued, and a queued job
      that runs after disabling sends nothing. Test.
- [ ] Each delivery POSTs the activity signed by the site key (verified
      by draft 46's verifier in the test) with
      `Content-Type: application/activity+json`. Test against a stub
      inbox.
- [ ] 410 unfollows every follower on that inbox; 400/403/404 are dropped
      without retry (`UnretryableError`); 429 and 5xx retry up to 5
      attempts. Tests.
- [ ] A members-only post's Create carries no body text. Test.
- [ ] Draft 55 (public delayed enqueue) is merged before this starts.
- [ ] Manual check, recorded in the PR: a post published here appears in
      a following Mastodon account's timeline, and an edit updates it.

## Tests
prose-swift `AppTests` against a real Mongo, running jobs with
`performEnqueued` and an injected clock (ADR 0047).

## Out of scope
- Federating pages, comments or likes; boosts (Announce).
- Backfilling posts published before federation was enabled (the outbox
  in draft 46 lists them).
