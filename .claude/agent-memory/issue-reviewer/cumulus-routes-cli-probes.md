---
name: cumulus-routes-cli-probes
description: How PR #154 (issue #114, `cumulus routes` / `App routes`) was reviewed — the `swift test` relinks-products probe that falsified the planner's "stale CLI binary" memory, the nested-build `.build/.lock` deadlock that justifies the `.build/debug/cumulus` path in the gated test, the Vapor execute() sync-over-async merge fact, and the timings for the gated suite and the Linux container
metadata:
  type: project
---

PR #154 (issue #114, 2026-10-06) was clean: no Blocking, every AC met per
ADR 0010 §6 (helper-name clause = "no helper column", ADR L415; the
issue's sample rows `PostsController.index` / `constraint: slug` are
superseded by the ADR table at L111 — grade "met per ADR", say so in the
closing comment, never ask to edit the ADR).

**`swift test` DOES relink executable products.** The planner's versioned
memory `.claude/agent-memory/issue-planner/project_vapor_command_facts.md`
("a test that spawns the CLI binary must `swift build --product cumulus`
first; observed a Sep 28 binary on an Oct 6 tree") is wrong — an unchanged
input is not a stale binary. Probe (scratch copy via `git archive`, cold
`swift build --build-tests` 286 s): `sed` the `Routes` abstract to
`PROBE-ABSTRACT`, run `swift test --filter RoutesCommandTests`, then
`$(swift build --show-bin-path)/cumulus routes --help` prints the new
abstract; same for `swift build --build-tests` and plain `swift build`
(~10 s each). A comment-only edit does *not* move the binary's mtime, so
mtime is not evidence — use a behaviour-visible edit. The only way the
binary is stale is `--skip-build`.

**Why:** the implementer had to contradict that memory anyway:
`NewCommandTests.routesInGeneratedApp` cannot run a nested `swift build`
or `--show-bin-path` against the repo package because the running `swift
test` holds `.build/.lock` and the child waits forever; it uses
`repoRoot/.build/debug/cumulus` instead. On this Mac `.build/debug` is a
symlink to `out/Products/Debug` (swiftbuild), identical to
`--show-bin-path`, so the hardcoded path is sound; it is macOS-only code
(`CumulusCLITests` is `#if !os(Linux)`), so the Linux layout
(`.build/<triple>/debug`) never matters.

**How to apply on any `cumulus <x>` → `App <x>` PR:**

- Vapor registers stock commands on `asyncCommands` only
  (`Application.swift:166` for `routes`); `execute()` merges
  `asyncCommands.commands.merging(self.commands.commands) { $1 }`
  (`Application.swift:236`) — sync `commands` win on a name clash. A
  framework override via `asyncCommands.use(_, as:)` holds only while
  Vapor keeps the stock one async-only; re-check that line on a Vapor
  bump. `use` is a plain dictionary set
  (`console-kit …/Async/AsyncCommands.swift:52–53`).
- Gated suite with Mongo up: `CUMULUS_GENERATOR_BUILD=1 swift test
  --filter CumulusCLITests` = 67 tests, 370 s warm; it locks the worktree
  `.build`, so run scratch-copy probes in the scratchpad meanwhile.
- Linux recipe (git-archive tar, `swift:6.2-noble`, native fs): cold
  `swift build --build-tests` 682 s, then `swift test --skip-build
  --filter "RouteTableCommandTests|RoutesTests"` — 16 tests, <1 s.
  `CapturingConsole` (`final class: Console`, `Mutex`-backed) compiles
  clean under warnings-as-errors on both platforms.
- The core tests' `CommandInput(arguments: ["App"])` (no subcommand
  word) parses an empty `Signature` fine; the plan's `["App", "routes"]`
  is not required.
- `RouteTableFormat` is exact-string pinned for all 12 Prose rows plus a
  column-23/24 alignment check and a no-trailing-space check — a
  discriminating test; mutants were not needed.

Related: [[cumulus-routes-dsl-probes]], [[cumulus-generator-probes]],
[[cumulus-dev-supervisor-probes]], [[cumulus-review-workflow]].
