---
name: cumulus-deploy-readme-probes
description: How PR #272 (issue #257, generated README section on a failed db prepare at container start) was reviewed — busybox compose probes for operator claims, the Linux atomic-write mode trap in stub-script tests, and the section-range exemption overshoot
metadata:
  type: project
---

PR #272 (issue #257, 2026-12-08) had one Blocking, in test code only; the
README and `docs/cli/db-prepare-output.md` claims all held.

**Why:** a docs-and-pins PR is judged by whether an operator can follow the
commands, and by whether its tests hold on Linux, which the macOS gate
cannot see.

**How to apply — on any PR that documents compose/deploy behaviour or adds a
stub-script test:**

- **Atomic rewrite drops the executable bit on Linux.**
  `String.write(to:atomically: true)` over an existing 0755 file keeps 0755
  on macOS and yields 0644 in `swift:6.2-noble`. A test that rewrites a stub
  `App` and runs it again gets `Permission denied`, status 126. Probe: a
  15-line Swift file replaying the test's Foundation calls, compiled with
  `swiftc` inside the container (about one minute, no repo build). Grep new
  tests for a second `.write(to: stub` without a following `setAttributes`.
- **Compose claims are cheap to re-probe with busybox stand-ins** (a failing
  `app` with `sleep ${D}`, a `mongo` with a `true` healthcheck, unique
  `COMPOSE_PROJECT_NAME`, `down -t 0 -v` after). Confirmed on Docker 29.8.2 /
  compose v5.6.0: `up -d --wait` exits 1 on an instant exit and 0 on a
  6-second one; attached `up` prints `app-1 exited with code 1` and keeps
  running; `compose.override.yaml` is loaded with no `-f`.
- **Never wrap `docker compose logs -f` or attached `up` in `perl -e 'alarm'`
  inside a pipeline**: the plugin child outlives the alarm and the call hangs
  to the tool timeout. Background it to a file and end it with `compose down`.
- **A `###` section cut "to the next `## `" exempts everything after it in
  the parent section.** Check what text follows the subsection before
  accepting a scan exemption as exact; moving the subsection to the end of
  its parent fixes it without a test change.
- **README definitions shorter than the contract doc** (conflict = `unique`
  or `sparse` only) are worth one Should Fix when the remedy given differs
  for the omitted cases (declaration conflict, TTL option lost under
  `--force`).
- Plans that say "suggest a follow-up issue" usually leave it unfiled: run
  `gh issue list --search <word> --state all`.

Related: [[cumulus-deploy-template-probes]], [[cumulus-risk-probe-transcript-review]],
[[cumulus-index-force-probes]], [[cumulus-generator-probes]].
