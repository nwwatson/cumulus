---
name: cumulus-mongo-gate-probes
description: Review recipe and findings for #624 (#614, gate fails when MongoDB is unreachable) — block-extraction shell probes, stub-swift scenario table, what the tests leave unpinned, and the facts about bundles and skip strings that decide whether a gate hole is real
metadata:
  type: project
---

#624 (#614, `CUMULUS_TEST_REQUIRE_MONGO`, TCP probe + skip-line grep in
`bin/check` and `bin/linux-check`), reviewed 2026-12-21: no Blocking.

Facts worth not re-deriving:

- `bin/check-docker` runs no `swift test` and stops its own compose Mongo
  on purpose; an issue that says "check-docker" for the Linux test gate
  means `bin/linux-check`. Accept that reading (the issue body itself said
  "inside the Linux container" and cited #470's Linux run).
- macOS `.build/debug` holds one `.xctest` bundle per test target (11), each
  its own process, and Swift Testing evaluates `.enabled` conditions when a
  bundle's plan is built. So a Mongo that dies mid-run makes *later bundles*
  skip and pass; inside a running bundle the tests fail instead. An
  output-grep is the only thing that sees the first case.
- Skip reason strings: cumulus `"MongoDB unreachable at
  CUMULUS_TEST_MONGO_URL"` (52 sites, plus the CumulusFixtures notice log
  `…; booting without a database`), prose-swift `"MongoDB unreachable
  (CUMULUS_TEST_MONGO_URL)"`. Re-grep `grep -rhoE '"MongoDB[^"]*"'` on any
  PR that matches on the string.
- Silent holes no string match can see: the four opt-in generator tests
  (`NewCommandTests`, `GenerateScaffold…`, `GenerateAuth…`,
  `GeneratedJobAndMailerBuildTests`) do `guard databaseReachable else {
  return }` and pass without running the generated app's tests.
- macOS `/bin/bash` 3.2 `/dev/tcp` tries every address of a name: `localhost`
  passes against a `::1`-only listener. Unroutable host = 5.4 s (the
  script's own cap).

Probe recipe (all under 1 minute, no Docker, no Mongo):

- `sed -n '/^# >>> mongo gate/,/^# <<< mongo gate/p' bin/check > block.sh`,
  source it from a scratch script, and call `mongo_endpoint` /
  `mongo_shown` / `mongo_listening` over a URL table (replica list, IPv6
  brackets, `+srv`, bad port, creds, `/` in a password).
- Scratch git repo + stub `swift` (same shape as `GateScriptTests.Fixture`)
  for: fail+skip, skip on stderr only, fixture log line, `REQUIRE_MONGO`
  `false`/empty/`0`, reworded skip, soak failure, leftover temp files.
- `bin/linux-check`'s in-container tail: cat the block plus the `== test ==`
  lines into a scratch script with the log path rewritten and run it with
  `sh -c` stand-ins for the test command.
- `CUMULUS_FULL_GATE=1 CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/x
  bin/check` is safe to run for real: 0.12 s, exits before lint.

What the PR's tests leave unpinned (raise again if touched):

- every stub prints the skip line on stdout, so dropping `2>&1` from the
  `tee` pipelines survives. Measured on macOS (2026-12-21): `swift test`
  put all Swift Testing output on stdout and nothing on stderr, so do not
  claim the skip lines arrive on stderr; Linux was not measured;
- nothing outside the marked block in `bin/linux-check` is tested (the
  `PIPESTATUS` line, the probe call, the env pass-through) — PR-body
  transcripts are the only evidence;
- `bin/check` under `pipefail` exits on a failing test step before
  `mongo_skips`, so "tests failed and Mongo skipped" prints no Mongo
  message there, while `bin/linux-check` prints it.

Update, same day: the last two bullets were fixed in #624 before merge
(plan Amendment 1). The Linux run then found what review missed: the probe's
watchdog sent SIGTERM and hung when the caller ignores it; it is SIGKILL now.

**Why:** the gate is the only merge check (CI disabled), so a false green
is the expensive failure; a false red from an unmemoized `isReachable()`
under load is the cost the PR accepted.

**How to apply:** any PR touching `bin/check`, `bin/linux-check`, or the
Mongo skip wording. Both gate slots are often busy; do the shell probes
first and queue the one targeted `swift test --skip-build --filter
GateScriptTests` in the background. Related:
[[cumulus-gate-and-golden-mode-probes]], [[cumulus-bench-script-probes]],
[[cumulus-database-boot-probes]].
