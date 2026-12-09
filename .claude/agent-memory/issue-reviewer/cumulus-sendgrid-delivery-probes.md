---
name: cumulus-sendgrid-delivery-probes
description: How PR #327 (issue #299, SendGrid HTTP delivery, ADR 0042 d7) was reviewed — no Blocking; which AC overrides the mail ADRs really back, and the gaps #300/#298/#324 inherit
metadata:
  type: project
---

PR #327 (#299, 2026-12-09) had no Blocking; six non-blocking. Graded by
reading plus `swift test --filter SendGrid` (14 tests, about 4 s warm; it
also picks up the one ungated CLI test with "SendGrid" in its name).

**Why:** the mail issues (#298, #299, #300) were written before ADR 0042 and
0043, so their criteria still name a headers dictionary, metadata and
reserved-header refusal. The same overrides will be claimed on #300 and #298.

**How to apply:**

- The overrides that the ADR text does back: no app-named headers (0042
  decision 5 "Rejected: `headers: [String: String]`"; 0043 decision 4 "an app
  cannot name a header"), no `custom_args` until M5 (0042 decision 5 "No
  metadata"), both parts required (0042 decision 2), queue retry mapping is
  #300's (0042 decision 6, 0043 decision 5). Grade these "met as amended",
  not deviations. #300's body still says "headers, metadata".
- "The ADR lists them" (reserved headers) points at nothing: neither ADR
  has such a list.
- The generated app's SendGrid block ships commented; the gated
  `sendGridBootInGeneratedApp` uncomments it. The block is ADR 0042's sample
  verbatim, so its weaknesses are the ADR's: `MAIL_FROM` falls back to
  `noreply@localhost` and was documented nowhere in the template, and an
  empty `SENDGRID_API_KEY` passes `guard let`. Check whether these were taken.
- "Notes for #N" in a PR body were not posted on the issue (#300 had zero
  comments). Same pattern as unfiled follow-ups in
  [[cumulus-review-workflow]].
- `withSendGrid`'s success path used `try await sendingApp?.asyncShutdown()`
  before shutting the stub: a throw there leaks the stub. Look for the same
  shape in #298's test support.
- Vapor facts used: `ClientRequest.timeout` becomes a whole-request deadline
  in `EventLoopHTTPClient`; `Vapor/Exports.swift` re-exports Foundation, so a
  file importing only Vapor may call Foundation string API on Linux.
- Template-declared types (`ConfigurationMissing`) are exempt from
  `GeneratorNames.reservedTypes` by the list's own rule; do not raise it.
- Unverified by anyone: the live sandbox test (needs #306's key) and whether
  sandbox mode requires a verified sender.

Related: [[cumulus-signed-message-probes]], [[cumulus-queue-worker-probes]],
[[cumulus-scaffold-generator-probes]].
