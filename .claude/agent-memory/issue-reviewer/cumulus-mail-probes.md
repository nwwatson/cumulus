---
name: cumulus-mail-probes
description: Review notes for CumulusMail PRs (ADR 0042/0043; #297 reviewed as PR #323, #298–#300 to come) — AC-vs-ADR deviations, the boot-refusal doc sweep, what was left unprobed
metadata:
  type: project
---

PR #323 (#297: `Mail`, `MailService`, `deliverNow`, `BaseURL`) reviewed
2026-12-09: no Blocking. Filter that covers it:
`swift test --filter 'CumulusMailTests|BaseURLTests|FixtureMailerTests|PublicTypeNameTests'`
(42 tests, 5 suites).

**AC vs ADR.** The M3 mail issues (#297–#300) were drafted before ADR 0042
and their criteria still carry ideas the ADR decided against (headers
dictionary, `from` on the mail, absolute `assetPath`, a refusal for
request-only context members, an inline test mode). Grade those "not met as
written, accepted deviation" and ask for the decision in the closing
comment, as in [[cumulus-review-workflow]].

**A new boot refusal needs a doc sweep of every production invocation.**
`BaseURLBootHandler` is installed from `app.cumulus.routes(_:)`, so every
production command except `assets build` needs `APP_URL`. #323 updated
compose, `.env.example` and the compose README paragraph but missed the
AppTemplate README's bare `docker run -e MONGO_URL=…` recipe.
**How to apply:** for any new required production setting, grep
`Sources/cumulus/AppTemplate` (README, Dockerfile, compose, bin/setup) and
`bin/check-docker` for `docker run`, `--env production` and `VAPOR_ENV`;
`bin/check-docker` only runs the bare image in its failing `MONGO_URL=` case,
so a broken success recipe is caught by nobody.

**How a boot refusal surfaces.** The generated `entrypoint.swift` catches
only `configure` errors; a `LifecycleHandler.didBoot` throw escapes `main`.
Probed with a scratch `swiftc` file: the top-level trap prints the error's
`description` (`Fatal error: Error raised at top level: <description>`), so
"boot fails naming the setting" holds when the description names it.

**Owed after #323:** the production refusal of `.log` delivery (ADR 0042
decision 7) had no issue and no m3 README box; check whether #298/#299
picked it up. `Mail.headers` wraps `listUnsubscribe` in `<…>` verbatim, so
adapters must cope with `>` or spaces. #300 owns the enqueue-time scan and
the unretryable mapping (ADR 0043 decision 5).

**Not probed on #323:** no source mutants (reading only); `BaseURL` host
oddities (`https://.`, port `080`) read from code, not run.

Related: [[cumulus-deploy-template-probes]], [[cumulus-deploy-readme-probes]],
[[cumulus-queue-worker-probes]].
