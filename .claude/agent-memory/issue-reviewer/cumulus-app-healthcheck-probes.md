---
name: cumulus-app-healthcheck-probes
description: How PR #280 (issue #275, generated app healthcheck on /up so `compose up -d --wait` catches a late db prepare failure) was reviewed — no Blocking; the "however long" reading, probed-tree diff, the Linux socket-helper probe, and the README overclaim pattern
metadata:
  type: project
---

PR #280 (issue #275, 2026-12-08) had no Blocking: `bin/docker-healthcheck`
(bash `/dev/tcp`), a compose `healthcheck` on `app` with `start_period: 10m`,
README and `docs/cli/db-prepare-output.md` rewrites, a real-image probe
under `docs/demos/m2/compose-wait-healthcheck/`.

**Why:** the AC said "exits non-zero when prepare fails, however long it
takes, and exits 0 once /up answers"; a finite start period cannot give both
halves without a bound.

**How to apply:**

- **Grade the two halves separately.** A failing prepare never yields exit 0
  (`exited (1)` inside the budget, `is unhealthy` already reported past it),
  so the failure half is unbounded and met. The success half is bounded by
  `start_period` + retries: a false failure, never a false success. That is
  "met with a documented limit", not Blocking, provided README, CLI doc and
  PR body all state it.
- **The overclaim hides in the second mention.** The "Deploy" paragraph was
  exact; the failure subsection and the compose comment kept "exits 1 with
  `exited (1)` ... however long" and "the commands above show why", both
  false past the budget (container still `Up (unhealthy)`, no error line
  yet). Read every place a claim is repeated.
- **Failed probes do not count until one passes or the start period ends**,
  so "answers 503" at start also waits the whole period. Check any sentence
  that lists unhealthy causes for an implied "at once".
- **Probed tree vs committed tree:** the transcript header prints the index
  tree SHA; `git cat-file -t <sha>` then
  `git diff --stat <tree> HEAD -- Sources/cumulus/AppTemplate` shows whether
  the image that was probed is the one shipped (here: README lines only).
- **Linux check of a POSIX-socket test helper, about two seconds:** `awk`
  the helper class out of the test file into the scratchpad, drop `private`
  (top-level `let`s of a private type do not compile in `main.swift`), add a
  driver, `docker run -v <dir>:/p:ro swift:6.2-noble`, `swiftc
  -swift-version 6`, run as root and via `su ubuntu`. `Foundation.close` and
  `SOCK_STREAM.rawValue` under `canImport(Glibc)` compile clean.
- The script answers 1 to an `HTTP/1.0 200` line and has no `read` timeout;
  both fine under compose (Vapor answers 1.1; `timeout: 15s`), worth a nit
  if a non-compose caller appears (Kamal, M5).
- prose-swift is never regenerated: every template fix needs a port
  follow-up, and it is usually "not filed yet".

Related: [[cumulus-deploy-readme-probes]], [[cumulus-deploy-template-probes]],
[[cumulus-risk-probe-transcript-review]].
