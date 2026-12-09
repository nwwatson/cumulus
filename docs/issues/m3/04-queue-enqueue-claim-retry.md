---
title: "Queue: store, enqueue (now and delayed), atomic claim, retries with backoff"
labels: [complexity:high, area:queue, kind:feature]
depends_on: [01-design-queue]
---
## Milestone & why now
M3. `SendNewsletterJob`, `SendPostNotificationsJob` and every
`deliver_later` need a job to be stored in one process and run exactly
once in another. `Sources/CumulusQueue/Job.swift` is only a protocol.
This is the storage half of the queue ADR (draft 01); the worker loop is
draft 05.

## App-developer API
As the queue ADR settles it. Its sketch:
```swift
struct SendNewsletterJob: Job {
  var newsletterID: ObjectID
  func perform(_ context: JobContext) async throws { … }
}
try await req.queue.enqueue(SendNewsletterJob(newsletterID: id))
try await req.queue.enqueue(job, at: newsletter.scheduledFor)
```

## Rails analogue / deliberate divergence
`perform_later`, `set(wait_until:)`, `retry_on` with
`wait: :polynomially_longer`, Solid Queue's `ready`/`claimed`/`failed`
executions. Divergence per the ADR: typed Codable payloads and an
explicit job registry.

## Acceptance Criteria
- [ ] `enqueue` writes one document whose payload decodes back to an
      equal job value; test `enqueueRoundTripsPayload`.
- [ ] A job enqueued `at:` a future instant is not claimable before it
      and is claimable at it (the clock is injected, not slept on); test
      `delayedJobIsNotClaimedEarly`.
- [ ] Claiming is one `findAndModify`. Twenty concurrent claimers over
      ten ready jobs claim each job exactly once; test
      `concurrentClaimsNeverShareAJob`.
- [ ] Claims come out oldest run-time first; test `claimsAreFIFO`.
- [ ] A job whose `perform` throws is rescheduled with the ADR's backoff
      and its attempt count and last error are stored; after the ADR's
      maximum attempts it is marked failed and never claimed again; tests
      `failedJobIsRetriedWithBackoff`, `exhaustedJobIsParkedAsFailed`.
- [ ] A stored job whose type name is not registered is not dropped: it
      is marked failed with an error naming the type; test
      `unknownJobTypeFailsLoudly`.
- [ ] A payload that no longer decodes (a field was renamed) fails the
      same way, naming the decoding error; test
      `undecodablePayloadFailsLoudly`.
- [ ] Registering two job types under one stored name is refused at boot
      with an error naming both.
- [ ] The queue's indexes are created by `cumulus db prepare` and appear
      in its plan output; test in `CumulusCLITests` or the ADR's chosen
      place.
- [ ] Finished jobs are kept or pruned as the ADR says, and the test for
      it names the rule.
- [ ] `Tests/CumulusQueueTests` exists, runs against real MongoDB and
      skips cleanly when it is absent.

## Tests
Mongo integration (real mongod; never mock the driver). Unit tests for
backoff arithmetic with an injected clock.

## Out of scope
- The worker loop, shutdown and stale-claim recovery (draft 05).
- Recurring schedules (draft 06).
- Priorities, per-class concurrency limits, a dashboard.
