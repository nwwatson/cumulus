---
name: cumulus-off-site-redirect-probes
description: Review notes for PR #519 (issue #482, ADR 0077 FormOutcome.redirect(toExternal:)) — no Blocking; the standalone Foundation URL probe for header-injection claims, and what #459's review should re-check
metadata:
  type: project
---

PR #519 (#482, reviewed 2026-12-16 after merge as dc381ad) had no Blocking.
Two process findings: the manual Turbo browser criterion was unrecorded
while the issue closed and the M5 ledger box was ticked, and the PR body's
two follow-ups (redacting `OffSiteRedirectRefused`'s description; the
conventions-skill sentence) had no issue and no ledger box.

**Why:** #459 (public memberships) is the first caller and carries the real
Stripe test-mode browser check; its review inherits both open items.

**How to apply:**

- **"Foundation cannot put CR/LF into `absoluteString`" is checkable in two
  minutes without the package.** A single-file `swiftc` probe that copies
  the factory's two guards and prints `host` and `absoluteString` for each
  shape runs on macOS and in `swift:6.2-noble` (mount the file read-only,
  compile in `/w`). Cover `URL(string:)`, `relativeTo:`,
  `URL(dataRepresentation:)`, `URLComponents` setters, `queryItems`,
  `appendingPathComponent` and `JSONDecoder`. On 6.2.4 Linux and the macOS
  toolchain all agreed: nil/throw, or percent-encoded. Only NSURL bridging
  differed (nil on Linux).
- `URL.host` returns the percent-decoded host, so `https://%0D%0A/x` passes
  a "non-empty host" guard with host `"\r\n"`. Harmless when the header is
  `absoluteString`; a finding if a later change ever writes `url.host`.
- `https://good.test\@evil.test/` parses with host `evil.test`. Irrelevant
  without a host allow-list (ADR 0077 rejected one); relevant the day one is
  added.
- The suite and compile-fail test run in seconds:
  `--filter 'OffSiteRedirect|offSiteRedirectTakesNoString'` (17 tests).
- When #459 is reviewed: the pricing form and the portal link need
  `data-turbo="false"`, the form needs `{ context.csrfTokenField }`, and the
  PR must record the browser check, including the no-attribute case logging
  the warning.
- A post-merge review should phrase each finding as an issue title plus a
  one-paragraph body; the caller asked for that shape.

Related: [[cumulus-form-token-probes]], [[cumulus-autosave-json-outcome-probes]],
[[cumulus-review-workflow]].
