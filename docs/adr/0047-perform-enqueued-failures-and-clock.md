# 0047 — `performEnqueued`: failure order, `JobNotPerformed`, and the drain's clock

**Status:** accepted · 2026-12-09 · extends 0040 (queue), decision 9

Issue #318. ADR 0040 §9 gives the two queue test calls, `enqueued(_:)` and
`performEnqueued(at:)`, and leaves several behaviours open. The owner decided
them at #318's plan-approval gate; this record writes them down. It adds one
public type, `JobNotPerformed`. Each rule below names the
`QueueTestHelperTests` case that pins it.

## Pulling need (M3)

`prose-rails/test/jobs/send_newsletter_job_test.rb` uses
`perform_enqueued_jobs`. #300 (`deliverLater`) and #303 (`cumulus g job`'s
generated test) call `performEnqueued()` and are blocked on it.

## The surface

The two calls, as 0040 §9 gives them:

```swift
let jobs = try await app.cumulus.queue.enqueued(SendNewsletterJob.self)   // [SendNewsletterJob]
try await app.cumulus.queue.performEnqueued(at: instant)                  // instant defaults to Date()
```

and the one new type, in CumulusTesting:

```swift
public struct JobNotPerformed: Error, Hashable, Sendable, CustomStringConvertible {
    public let name: String?    // the stored job name; nil when the stored document was not a job record
    public let reason: String   // what the runner recorded as the job's lastError
}
```

```swift
let error = await #expect(throws: JobNotPerformed.self) {
    try await app.cumulus.queue.performEnqueued()
}
#expect(error?.name == "GhostJob")
```

## Decisions

### 1. The drain runs every claimable job, then throws for the first failure in claim order

A job that throws does not stop the drain. 0040 §9 says `performEnqueued`
"runs every job available at `instant` … until none is left"; it names no
exception for a failure. A worker carries on after a throwing job, and §6's
scheduler pass attempts every schedule and throws after the last one.
When several jobs fail, the first one claimed decides what is thrown; the
others are in the log and in each job's `lastError`. An error `perform`
threw is rethrown unchanged, never wrapped. An error from the store itself
(a claim or an outcome write failing) ends the drain at once.

Pinned by `drainContinuesPastAThrowingJob`, `firstThrownErrorIsTheOneRethrown`
and `throwingJobIsRetriedAndRethrown`. The "or failed" arm of recording is
pinned by `unretryableErrorFailsTheJobAndIsRethrown`.

### 2. `JobNotPerformed`: a job failed without `perform` throwing

Any run whose outcome is `.failed` and whose `perform` threw nothing makes
the call throw `JobNotPerformed`, after the drain. The runner does this in
four cases: a stored name that is not registered, a payload that no longer
decodes, `attempts` already past `maxAttempts` ("worker lost the job"), and a
claimed document that is not a job record at all. The rule is "any failed
outcome", not a list. `name` is optional because the last case has no name to
give. Precedence is claim order alone: a thrown error and a `JobNotPerformed`
are one sequence, and neither outranks the other.

It lives in CumulusTesting and not in `QueueError`: `QueueError` is what the
queue throws to app code, found at enqueue or at boot, and no production path
throws this one. It has no public initializer.

*Rejected:* a `QueueError` case; one error listing every failure of a drain
(the log and each `lastError` already hold the rest).

Pinned by `unregisteredStoredJobThrowsAfterTheDrain`,
`undecodablePayloadThrowsAfterTheDrain`,
`lostJobThrowsJobNotPerformedAfterTheDrain`,
`storedDocumentThatIsNotAJobThrowsWithNoName`,
`firstFailureInClaimOrderWinsWhateverItsKind` and
`jobNotPerformedDescribesItself`.

### 3. Jobs enqueued during a drain are stamped with `instant`

Public `enqueue` stamps `availableAt` with the queue's clock, the wall clock
unless set. For the length of the call, `performEnqueued` sets the clock to
return `instant` and restores the earlier value on every exit path. Without
this, a drain at a fixed past instant would never run the jobs its jobs
enqueue.

Pinned by `performsJobsEnqueuedByJobs` and `restoresTheQueueClock`.

### 4. `enqueued(_:)` lists the stored state `ready`

That includes a job waiting for a retry, and a job not yet claimable at the
wall clock. It does not filter on `availableAt`. Running and failed jobs and
other types are left out; a stored payload that does not decode throws and is
never skipped.

Pinned by `enqueuedReturnsReadyJobsOldestFirst`, `enqueuedIgnoresOtherTypes`,
`enqueuedIgnoresRunningAndFailedJobs`, `enqueuedListsAJobWaitingForRetry`,
`enqueuedOnAnEmptyQueueIsEmpty` and `enqueuedThrowsWhenAPayloadDoesNotDecode`.

### 5. Termination

The drain ends at the first claim at `instant` that finds nothing. A job that
succeeds is deleted; a claimed job's lease ends at `instant` + 60 s; a job
that throws is retried at `instant` + `retryDelay(after:)`, so by default
(3 s and up) it is not claimable again. A type whose `retryDelay` is zero is:
one call runs it once per attempt until `maxAttempts`, then it is failed. A
job that enqueues another job every time it runs never drains. There is no
cap; a cap needs a new public error or a trap, and this record decides
neither.

Pinned by `zeroRetryDelayRunsEveryAttemptThenFails`,
`performsEveryJobClaimableAtTheInstant`, `defaultInstantRunsAJobEnqueuedNow`
and `emptyQueueReturnsAndASecondDrainIsANoOp`.

### 6. Two limits, documented and not fixed

- A job enqueued through public `enqueue` is stamped with the wall clock, so
  `performEnqueued(at:)` with an earlier instant does not run it. The default
  `Date()` always does. `runRecurring(at: x)` stamps with `x`, so
  `runRecurring(at: x)` then `performEnqueued(at: x)` works for any `x`.
- Two jobs with the same `availableAt` to the millisecond come back from
  `enqueued(_:)` in no promised order; nothing stored orders them.

## Rails analogue and the divergence

`perform_enqueued_jobs` raises at the first failing job and performs nothing
after it, against the test adapter's array; `enqueued_jobs` reads that array.
Cumulus reads and drains the real `cumulus_jobs` collection, and carries on
after a failure so a test sees every job's outcome recorded as a worker would
record it.

## Consequences

- #300 and #303 call `performEnqueued()` with the default instant.
- 0040 §9's sample skips a step: `runRecurring` enqueues
  `SendScheduledNewslettersJob`, and `SendNewsletterJob` appears only after
  that job runs. 0040 is not edited for it.
- `queue.clock` is per-application state: two drains at once on one
  application overwrite each other's clock. A test drains from one task.
