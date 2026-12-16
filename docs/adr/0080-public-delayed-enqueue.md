# 0080 — Public delayed enqueue: `enqueue(_:at:)` with an absolute `Date`

**Status:** accepted · 2026-12-16 · extends 0040 §11 and 0047

Issue #481. First caller: #474 (draft 47), Prose's coalesced ActivityPub Update.

## Pulling need (M5)

ADR 0040 §11 left delayed enqueue `package` until the first caller. Prose's
`post/federatable.rb` sets `UPDATE_DELAY = 2.minutes` and calls
`FederatePostJob.set(wait: UPDATE_DELAY).perform_later("update", …)`. Create
and Delete are not delayed. The coalescing lives in the job: an "update" job
returns without sending when the post changed again after it was enqueued.
The framework need is one thing: a job no worker claims before an instant.

## The surface

```swift
// Rails: FederatePostJob.set(wait: 2.minutes).perform_later(...)
try await req.queue.enqueue(
    FederatePostJob(postID: post.id, kind: .update, updatedAt: post.updatedAt),
    at: Date().addingTimeInterval(120))
// inside a job: at: job.now.addingTimeInterval(120)
```

`public func enqueue<J: Job>(_ job: J, at instant: Date) async throws` on
`JobQueue`, reached as `req.queue`, `app.cumulus.queue` and `job.queue`. It is
a one-line wrapper over the `package` `enqueue(_:availableAt:on:)`, which stays
the single insert path.

## Decisions

1. **The spelling is an absolute `at:`; there is no `after:`.** The single
   implementation takes `availableAt: Date?`, so `at:` forwards it unchanged.
   ADR 0040 §11 and draft 47 already write `enqueue(_:at:)`. A test that
   enqueues `at: due` drains with `performEnqueued(at: due)`, the same value
   (`after:` would hide the stored instant behind a wall-clock read). A past
   instant is a statement about an instant, where a negative duration is odd.
   `at:` covers both Rails spellings: `set(wait_until: t)` is `at: t`,
   `set(wait: d)` is `at: now + d`. Pinned by
   `delayedJobIsNotClaimedBeforeItsInstant`.
2. **The job is an ordinary `cumulus_jobs` record**, `ready`, with
   `availableAt` the instant truncated to the millisecond and `enqueuedAt` the
   queue's clock. Same claim, lease, retries and registry check; an
   unregistered type throws `QueueError.unregistered` and writes nothing. No
   scheduled-job table. Pinned by `delayedJobIsNotClaimedBeforeItsInstant` and
   `unregisteredJobIsRefusedAtDelayedEnqueue`.
3. **A past instant is stored as given**: not clamped, not refused. It is
   claimable at once and, because claims go oldest `availableAt` first, it runs
   ahead of waiting jobs with a later `availableAt` and behind those with an
   earlier one. Pinned by `delayedJobInThePastIsClaimableAtOnce`.
4. **Which "now".** In a request, `Date()`; in a job, `job.now`, so a job run
   by `performEnqueued(at: x)` delays from `x`. `Database.clock`,
   `withClock(_:)` and `JobQueue.clock` stay `package`. Pinned by
   `delayedEnqueueFromAJobDelaysFromItsNow`.
5. **Tests.** `enqueued(_:)` lists the job (0047 decision 4, unchanged; it returns
   `[J]` and does not show `availableAt`). `performEnqueued()` leaves it;
   `performEnqueued(at: t)` with `t >= instant` runs it. Pinned by
   `enqueuedListsADelayedJob` and
   `performEnqueuedLeavesADelayedJobUntilItsInstant`.

## Limits

"Not before", never "exactly at": the poll interval and worker load add to it.
Delivery is still at-least-once. There is no cancel, no reschedule and no
uniqueness; Prose coalesces inside the job.

## Rails analogue and the divergence

ActiveJob `set(wait:)` / `set(wait_until:)`. Solid Queue keeps delayed jobs in
a separate scheduled-executions table; here one collection and one claim query
serve both, because retries already delay by `availableAt` (0040).

## Consequences

One public method and one doc line in CumulusTesting. ADR 0040 §11 carries a
dated note pointing here. The skill's Jobs bullet names the method.
