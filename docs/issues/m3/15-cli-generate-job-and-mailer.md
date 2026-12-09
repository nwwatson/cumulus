---
title: "CLI: cumulus g job and cumulus g mailer"
labels: [complexity:medium, area:cli, kind:feature]
depends_on: [01-design-queue, 02-design-mail, 04-queue-enqueue-claim-retry, 09-mail-mailers-and-rendering, 10-mail-file-log-and-test-delivery]
---
## Milestone & why now
M3. Epic #20 seeds `cumulus g job|mailer`; ADR 0033 left both "not
decided here (M3)". The port writes at least five jobs and five mailers;
the first of each is hand-written to find the shape (drafts 19, 22) and
the rest are generated. The file shapes are question 10 of the queue ADR
and of the mail ADR, so this issue needs no ADR of its own.

## App-developer API
```
cumulus g job SendNewsletter newsletterID:ObjectID
  create  app/jobs/SendNewsletterJob.swift
  create  Tests/AppTests/SendNewsletterJobTests.swift
  next    register SendNewsletterJob.self in app/config/configure.swift

cumulus g mailer Subscriber confirmation magicLink
  create  app/mailers/SubscriberMailer.swift
  create  app/views/subscriber_mailer/confirmation.html
  create  app/views/subscriber_mailer/confirmation.txt
  create  app/views/subscriber_mailer/magic_link.html
  create  app/views/subscriber_mailer/magic_link.txt
  create  Tests/AppTests/SubscriberMailerTests.swift
```

## Rails analogue / deliberate divergence
`rails g job`, `rails g mailer`. Divergence: the job generator takes
typed fields (the same `name:Type` grammar as `g model`, ADR 0033),
because a job's arguments are stored properties; the mailer generator
emits both parts because a missing part is a compile error.

## Acceptance Criteria
- [ ] `g job` and `g mailer` output builds and its generated tests pass
      in a fresh `cumulus new` app; generator-builds-output tests
      `generatedJobBuilds`, `generatedMailerBuilds`.
- [ ] File and type names follow ADR 0034 and ADR 0020; a name given
      with or without the `Job` / `Mailer` suffix yields the same files.
- [ ] `g job` with a field type outside ADR 0033's grammar is refused
      naming the field, and writes nothing.
- [ ] `g mailer` with no actions is refused with usage; an action that
      is not a valid Swift identifier is refused naming it.
- [ ] Re-running either refuses to overwrite and lists the files that
      exist, matching `g model`'s behaviour (`--force`/`--skip` as ADR
      0033 defines them).
- [ ] The job registration step is done or printed as the queue ADR
      says; if it is printed, the text names the exact line and file.
- [ ] If `cumulus new` does not already create a mailer layout pair
      (`layouts/mailer.html`, `layouts/mailer.txt`), `g mailer` creates
      them once and skips them thereafter.
- [ ] `cumulus g --help` lists both.

## Tests
Generator tests: generate into a temp dir and build the result
(`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`).

## Out of scope
- `g migration`. A mailer preview generator. Recurring-schedule
  scaffolding.
