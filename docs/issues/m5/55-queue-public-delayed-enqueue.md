---
title: "Queue: public delayed enqueue — `enqueue(_:at:)` for ActivityPub's coalesced Update"
labels: [complexity:medium, area:queue, kind:gap]
depends_on: []
---
## Milestone & why now
M5, track E. Found while drafting 47 (ActivityPub post federation).

Prose federates a post update **2 minutes later**:
`FederatePostJob.set(wait: 2.minutes)` in `post/federatable.rb`. The job
then drops itself when `updated_at` has moved on, so a burst of edits
sends one Update.

Cumulus can already delay a job: retries set `availableAt`. But
`JobQueue.enqueue(_:availableAt:on:)` is `package`
(`Sources/CumulusQueue/JobQueue.swift:263`). ADR 0040 §11
(`docs/adr/0040-queue.md:479-484`) says it "becomes public with the first
caller". It names Prose's federation as the only `set(wait:)` (:39-41).
This is that caller.

This is a gap, not a design: the ADR already settled that delayed
execution exists and when it turns public. What is left is the public
spelling. It goes in an addendum record that extends 0040 (accepted ADRs
are not edited), written in the same PR, so this draft carries no
`needs-adr`.

## App-developer API
```swift
// prose-swift, Post+Federatable (draft 47)
try await req.queue.enqueue(FederatePostJob(postID: post.id, kind: .update, updatedAt: post.updatedAt),
                            at: req.db.clock().addingTimeInterval(120))
// or, if the addendum prefers a duration:
try await req.queue.enqueue(FederatePostJob(...), after: .seconds(120))
```
The addendum picks one spelling (absolute `at:` or relative `after:`),
names the Rails analogue `set(wait:)` / `set(wait_until:)`, and says how
the test clock (ADR 0047) drives it.

## Rails analogue / deliberate divergence
`perform_later` with `set(wait: 2.minutes)`. There is one divergence:
no cron, no scheduled-job table. A delayed job is an ordinary job record
with `availableAt` in the future, claimed by the same lease (ADR 0040).

## Acceptance Criteria
- [ ] One public delayed-enqueue method, documented with `///` and the
      Rails analogue. An addendum extending ADR 0040 §11 records the
      spelling and its first caller (47).
- [ ] A job enqueued for `now + 120 s` is not claimed before then and is
      claimed after. Mongo integration test with the injected clock (ADR
      0047).
- [ ] A time in the past is claimable at once, not refused. Test.
- [ ] The registry check (an unregistered job type throws
      `QueueError.unregistered`) applies to the delayed path. Test.
- [ ] CumulusTesting's `enqueued` lists a delayed job with its
      `availableAt`, and `performEnqueued` does not run it before that
      time unless the test advances the clock. Test.
- [ ] The `package` overload stays the single implementation. The public
      method is a thin wrapper, with no second insert path.

## Tests
- Mongo integration tests (real `mongod`; skip when absent).
- CumulusTesting helper tests.

## Out of scope
- Cancelling or rescheduling a delayed job. Prose coalesces by checking
  `updated_at` inside the job, and the port does the same.
- Cron-style schedules (recurring jobs cover them, ADR 0040).
- Unique-job or deduplication keys.
