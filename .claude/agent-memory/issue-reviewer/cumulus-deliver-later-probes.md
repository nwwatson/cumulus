---
name: cumulus-deliver-later-probes
description: How PR #343 (issue #300, Mail.deliverLater, framework job registered by the defaultFrom setter) was reviewed — no Blocking; the gaps #307/#303 and later framework jobs inherit
metadata:
  type: project
---

PR #343 (#300, 2026-12-09) had no Blocking; six non-blocking. Graded by
reading plus `swift test --filter "DeliverLaterTests|QueueRegistryTests"`
(12 tests in the `deliverLater` suite, sub-second after a build of a few
minutes; no `cumulus_test_mail_*` databases left behind).

**Why:** the mail job is the first framework job (`registerFrameworkJob`,
`frameworkJobs` in `JobQueue`). Later framework jobs and the #307 magic-link
port meet the same edges.

**How to apply:**

- The plan gate had already approved the hook, the `defaultFrom` trigger,
  `noSender` at enqueue and the internal wrapper. Grade those for bugs only.
- `deliverLater`'s guard asks "is the job registered", not "is there a
  sender": set-then-nil stores a job that fails with `noSender`, and the doc
  said otherwise. The guard also matches by name, not type identity. Check
  whether either was taken.
- `JobRunner` fails an unregistered stored name permanently and tells the
  reader to edit `app.cumulus.queue.jobs`. For a framework job that advice
  is wrong, and a process that sets the trigger conditionally loses the
  mail. Raised as a follow-up to file.
- Docs that still said "`jobs` or `recurring`" after the hook landed:
  `ServeCommandWithWorkers` and `JobQueue.enqueue`. Grep for that phrase on
  any PR that adds a framework job.
- An app test cannot call `enqueued(DeliverMailJob.self)` (package type) and
  cannot name `UndeliverableMail`; it asserts queued mail by draining.
- The fastest proof of the retry split is the run log: "job failed, retrying
  at" against plain "job failed", one line per case.
- `QueueWorker.start` does not read `jobs`, so a mail-only app does get a
  worker under `serve`.
- "headers, metadata" in the criterion is the ADR 0042 decision 5 override
  again: met as amended.

Related: [[cumulus-mail-delivery-probes]], [[cumulus-sendgrid-delivery-probes]],
[[cumulus-queue-test-helper-probes]], [[cumulus-queue-worker-probes]].
