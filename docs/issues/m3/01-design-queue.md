---
title: "Design: CumulusQueue — job declaration, enqueue, claiming, retries, delayed and recurring jobs, workers"
labels: [complexity:high, area:queue, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M3. The acceptance line ("a scheduled newsletter reaches a real inbox")
needs a recurring job that finds due newsletters, a job that sends one,
and mail delivered off the request. Today `Sources/CumulusQueue/Job.swift`
is a 10-line protocol: no storage, no enqueue, no worker. ADR 0003 settles
only the philosophy (Mongo, `findAndModify`, no Redis).

What Prose runs (`prose-rails/app/jobs/`, `config/recurring.yml`,
`config/queue.yml`):
- **Enqueued with arguments:** `SendNewsletterJob(newsletter_id)`,
  `SendPostNotificationsJob(post_id)`, every `deliver_later` mail.
- **Recurring:** `PublishScheduledPostsJob` and
  `SendScheduledNewslettersJob` "every minute"; `SendDigestsJob("weekly")`
  at `0 8 * * 1` and `("monthly")` at `0 8 1 * *` (a recurring job with
  an argument).
- **Not M3:** `PrunePostVersionsJob` is enqueued per post, not recurring
  (epic #20's seed list is wrong on this), and is M4.
  `sync_stripe_subscriptions` is M5.
- **Retry policy:** `ApplicationJob` declares none. Prose relies on the
  jobs being idempotent (`NewsletterDelivery`'s unique row,
  `subscribers_notified_at` claimed before enqueue, `last_digest_at`).
- **Process shape:** one worker process with 3 threads, a dispatcher
  polling each second, or in-Puma via `SOLID_QUEUE_IN_PUMA`.

## App-developer API
PRD §4.5's sketch, to confirm or diverge from on purpose:
```swift
struct SendNewsletterJob: Job {
  var newsletterID: ObjectID
  func perform(_ context: JobContext) async throws {      // what is in context? db, queue, logger, now
    let newsletter = try await Newsletter.find(newsletterID, on: context.db)
    …
  }
}

try await req.queue.enqueue(SendNewsletterJob(newsletterID: newsletter.id))
try await req.queue.enqueue(job, at: date)                // delayed

// configure.swift
app.cumulus.queue.recurring {
  Every(.minute, PublishScheduledPostsJob())
  Every(.minute, SendScheduledNewslettersJob())
  Cron("0 8 * * 1", SendDigestsJob(frequency: .weekly))
}
```

Questions the ADR must answer, each with its rejected alternative:
1. **Job declaration.** A protocol on a Codable struct (today's stub) or
   a macro? How is the stored type name mapped back to a type at claim
   time with no runtime reflection (a registry in `configure`, checked at
   boot)? What happens to a stored job whose type is no longer
   registered?
2. **What `perform` receives.** Today's `perform()` has no database. Name
   the context's members and how a job reaches the app's services (mail,
   settings) without a `Request`.
3. **The document.** One `jobs` collection or several (ready / scheduled /
   failed, as Solid Queue splits them)? Fields, indexes, and how they are
   declared so `db prepare` creates them (ADR 0013 indexes belong to
   models; the queue's collection is the framework's).
4. **Claiming.** The exact `findAndModify` filter and update, ordering
   (FIFO by run time; priorities are not needed by Prose), and how a claim
   held by a dead worker is released (visibility timeout or heartbeat).
   This crosses the driver boundary: say which CumulusData capability it
   uses, or what ADR 0015's inventory gains.
5. **Failure.** Default attempts and backoff, per-job override, what a
   job that exhausts retries leaves behind, and whether finished jobs are
   kept and pruned (Prose clears finished jobs hourly in production).
6. **Recurring.** The declaration; which schedule forms M3 needs (every
   minute, and five-field cron for digests — or a typed
   `.weekly(on:at:)` instead of a cron parser); the time zone; how two
   processes are kept from enqueuing the same tick twice; whether a tick
   missed while down is run late or dropped.
7. **Worker lifecycle.** Polling interval, concurrency, graceful shutdown
   on SIGTERM (finish or release the claimed job), in-process under
   `cumulus dev` versus a dedicated `serve --workers`-style process, and
   what runs the recurring scheduler in each shape.
8. **Enqueue after a write.** ADR 0026 left `afterCreate`/`afterSave` to
   "M3's post notification". Decide: an after-write hook that can
   enqueue, or the explicit line after `save` (draft 08 implements the
   verdict).
9. **Tests.** How an app test asserts "this enqueued that" and runs
   queued jobs inline (CumulusTesting), with the real database.
10. **Generated shape.** What `cumulus g job <Name>` writes (draft 15).

## Rails analogue / deliberate divergence
ActiveJob + Solid Queue (`perform_later`, `set(wait:)`, `retry_on`,
`config/recurring.yml`). Expected divergences: jobs are Codable structs
whose stored arguments are typed fields, not GlobalID-serialised
positional arguments; the type registry is explicit and checked at boot
where Rails constantizes a string; recurring schedules are Swift
declarations, not YAML.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-queue.md` is accepted and answers the ten
      questions above, each with a rejected alternative.
- [ ] The ADR writes Prose's `SendNewsletterJob`,
      `SendScheduledNewslettersJob`, `PublishScheduledPostsJob` and
      `SendDigestsJob` in the chosen API.
- [ ] The ADR states the claim filter and update as MongoDB documents and
      names the failure each field prevents (double claim, lost job after
      a crash, double recurring enqueue).
- [ ] Anything in PRD §4.5 or ADR 0003 that is rejected is named with its
      reason, and PRD §4.5 is edited to match.
- [ ] `needs-adr` is not on drafts 04–06, 08, 15, 16; the ADR number is
      written into each.

## Tests
None. Design issue; drafts 04–06 and 17 carry the tests.

## Out of scope
- Priorities, named-queue routing beyond what Prose uses (`default`
  only), concurrency limits per job class, a jobs dashboard.
- The cache store (M4).
- Transactions (PRD §8 Q4).
