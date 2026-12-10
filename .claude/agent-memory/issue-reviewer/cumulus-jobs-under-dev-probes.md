---
name: cumulus-jobs-under-dev-probes
description: How PR #333 (issue #304, jobs under `cumulus dev` and the generated compose/README stop timeout) was reviewed — the 20-second bare `docker stop` probe, which recorded-probe lines carry each criterion, and the pins that do not tie the three "15 s" values together
metadata:
  type: project
---

PR #333 (issue #304, 2026-12-09) had no Blocking. `DevRunner.gracePeriod`
5 s → 15 s, `stop_grace_period: 15s` in the generated compose, a `## Jobs`
README section, tests in `DevRunnerTests` / `NewCommandTests`.

**Why:** three of five criteria rest on probe transcripts in the PR body, and
the PR contradicts the AC's own premise ("Docker's default 10 s"). Both had
to be judged without the multi-minute probes.

**How to apply — on any PR that touches stop timeouts or records probes:**

- **"Docker's default stop timeout is 10 s" is false on this machine**
  (Docker Desktop, engine 29.8.2). Re-probe in 20 seconds with a local image,
  no build: `docker run -d --name X --entrypoint sleep swift:6.2-noble 300;
  /usr/bin/time -p docker stop X; docker inspect -f '{{.State.ExitCode}}
  {{.Config.StopTimeout}}' X; docker rm -f X` gave `real 3.14`, exit 137,
  `StopTimeout=<nil>`. No busybox image is cached here; `swift:6.2-noble`,
  `mongo:7`, `mongo:8` are. An AC that offers "the default, or an explicit
  value" is met only by the explicit value.
- **Which transcript lines carry which criterion:** "no other process" = the
  child listing of the `cumulus dev` pid showing one `App serve`; "stopped
  within the grace" = `old server gone N s after 'rebuilt in'` with N ≤ 9 plus
  the `released to run again without using an attempt` warning; "runs again"
  = a second `started` line with the same `job.id` and `job.attempt: 1`;
  compose = exit code 0 (137 means killed) and the stop duration.
- **Values that must agree but are pinned separately.** The tests pin
  DevRunner ≥ grace + 2 s and compose ≥ grace + 2 s, and the README by the
  literal `stop_grace_period: 15s`. Nothing ties README to compose or to
  `DevRunner`. Ask for the README number to be read from the generated
  compose in the same test.
- **Process-driven tests added on macOS are not proven on Linux by a
  container probe of the generated app.** Check which of the two the PR body
  actually ran in `swift:6.2-noble`.
- The planner's memory files were again modified and uncommitted at review
  time; "For the owner" follow-ups (queue success `info` line, ADR premise)
  were again unfiled. The cross-issue note was posted on #314, which is the
  right place for a note about another issue's file.
- Gated `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is
  about seven minutes; run it in the background while reading.

Related: [[cumulus-dev-supervisor-probes]], [[cumulus-deploy-readme-probes]],
[[cumulus-deploy-template-probes]], [[cumulus-queue-worker-probes]],
[[cumulus-risk-probe-transcript-review]].
