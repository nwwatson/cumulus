# Cumulus — working agreement

Cumulus is a Rails-style full-stack layer on Vapor: Mongo-native ODM
(MongoKitten, no Fluent), HTML-first templates compiled to Swift, Hotwire,
Mongo-backed jobs/cache, mailers, asset pipeline, CLI. Read docs/PRD.md before
non-trivial work; decisions in docs/adr/ are settled — challenge additions
that violate them, don't relitigate them silently.

## Prime directives

1. **DX before plumbing.** For any new feature, first write the code an app
   developer would write in the Prose port (the API surface), name the Rails
   analogue, and state where Swift's compile-time machinery (macros, result
   builders, KeyPaths, generics) makes the design deliberately different —
   runtime metaprogramming is not available. Use `/design-api`; record the
   result as an ADR. Only then implement.
2. **No speculative features.** Every change serves a named milestone
   (M0–M6, PRD §5) pulled by a real Prose need — or, for M6, by a guide
   that cannot be written honestly without it. No SQL adapters, no i18n,
   no "someone might want" APIs.
3. **Honest about gaps.** If a Swift package for something doesn't exist,
   say so and record the plan; never invent a dependency.
4. **More magic than it's worth** is a valid and expected review verdict.

## Swift conventions

- Swift 6 language mode, strict concurrency, all targets. No `@unchecked
  Sendable` without a comment proving why. Prefer structs + protocols;
  actors only for genuinely shared mutable state.
- Public API is documented with `///` including the Rails analogue where one
  exists. Real types, no stringly-typed APIs; errors are typed structs/enums.
- The dependency graph stays: Vapor, MongoKitten, swift-argument-parser,
  and swift-syntax (only for the CumulusDataMacros target, ADR 0013).
  Adding a dependency requires an ADR.
- CumulusTemplates stays dependency-free (it runs inside the build plugin).
- Formatting is swift-format with the repo's .swift-format; run it, don't
  hand-align.
- Warnings are errors in every target the root `Package.swift` defines
  (`treatAllWarnings(as: .error)`, #62); a warning that cannot be fixed gets
  `treatWarning(_:as: .warning)` for its named group plus an issue — never
  `-suppress-warnings` and never dropping the setting. Generated apps
  (`cumulus new`) do not carry it.

## Testing

- Swift Testing (`@Test`, `#expect`, `@Suite`) — not XCTest.
- Template compiler work is golden-file driven: template in →
  generated Swift + rendered HTML out (`/golden`).
- ODM/queue tests run against a real MongoDB on localhost
  (`CUMULUS_TEST_MONGO_URL`, default mongodb://localhost:27017/cumulus_test);
  never mock the driver. Tests that need Mongo skip cleanly when it's absent.
  The gate does not: `bin/check` and `bin/linux-check` fail when MongoDB is
  unreachable or a Mongo suite skipped (#614); `CUMULUS_TEST_REQUIRE_MONGO=0`
  turns that off, and a PR body that reports such a run says so.
- Generators are tested by generating into a temp dir and building the result.

## Workflow

- Branch + PR even solo; the default branch is `master` (never `main`).
- GitHub Actions CI is disabled (`gh workflow disable CI`, 2026-09-18). The
  local gate replaces it: run `bin/check` before opening or pushing to any
  PR and state the result in the PR body; it gates merges to `master`. When
  the CLI generator changes, also run
  `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. Linux-only
  faults (case-sensitive paths, Glibc) are no longer caught for you — probe
  them with `bin/linux-check` (`--app <dir>` for an app beside a cumulus
  checkout; `-- <command>` replaces the default `swift test --skip-build`),
  which builds and tests in a `swift:6.4-noble` container. It copies the
  working tree onto the container's own case-sensitive filesystem (synced,
  not mounted) and keeps the sources and `.build` in the Docker volume
  `cumulus-linux-<directory name>-<8 hex of the path's checksum>`, so reruns
  rebuild only what changed. The image is the script's one `IMAGE`
  variable (Swift 6.4 since #593); a volume whose `.build` came from
  another toolchain, or whose last build was killed (OOM), drops it before
  building. The container gets 6g (`CUMULUS_LINUX_MEMORY`; a cold 6.4
  build OOMed at 4g even at `-j 1`, swift-syntax compiles from source). A
  cold build runs `-j 1`, a warm one `-j 2`; `CUMULUS_LINUX_JOBS`
  overrides. `bin/linux-check --list`
  shows the volumes; drop one with `bin/linux-check --drop` from the live
  worktree (an app's volume with `--app <dir> --drop`; `--clean` rebuilds
  from scratch). `--drop` resolves the directory, so
  once a worktree is removed only `docker volume rm <name>` works: find the
  name with `--list`. A clean
  container build may print `Internal Error: dataCorrupted … "Corrupted
  JSON"` from the `@Model` macro plugin; that line is harmless, explained
  in ADR 0017. Re-enable with `gh workflow enable CI`.
- Docs-only fast path (2026-12-17, #565): when every path changed
  against `origin/master` (committed since the merge base, staged,
  unstaged and untracked) is under `docs/` or `.claude/`, or is the root
  `CLAUDE.md` or `README.md`, `bin/check` skips lint, build, tests and the
  soak, and prints the paths. `docs/cli/` is not docs-only (tests read it).
  Any other path, an empty diff, a missing `origin/master` or a diff git
  cannot compute runs the full gate; `CUMULUS_FULL_GATE=1` forces it. A PR
  body that reports a fast-path run says so. When the diff also holds paths
  under `guides/` (ADR 0098), the fast path runs `bin/guides check`, which
  compiles the guides' code and builds the site; no test reads `guides/`.
  A test that starts reading a file under `docs/` or `.claude/` adds that
  directory to the carve-out in `bin/check`.
- Before any commit: `/preflight` (swift format lint → swift build →
  swift test).
- Issue flow: `/expand-milestone <n>` turns the CURRENT milestone's epic
  into issues (only the current one — later milestones stay coarse, per
  docs/PLAN.md); `/implement-issue <n>` runs plan → build → review with
  approval gates between stages. `needs-adr` on an issue means
  `/design-api` runs before any code.
- Porting Prose: use `/port`; when the port reveals a framework gap, stop,
  file the gap as an issue/ADR, fix the framework, then continue the port.
  App code never gets pasted into framework targets.
- Progress tracking: `docs/issues/m<n>/README.md` has a checklist per
  milestone. Whenever you complete a task on it (issue closed, draft filed,
  demo run), tick its box in the same PR/commit that completes it; add a
  box for any follow-up issue filed against the milestone. Never leave a
  finished task unticked.
- Commit messages: imperative subject, body says which milestone it serves.

## Layout

Targets: CumulusCore (boot/routing/controllers), CumulusData (ODM),
CumulusView (render runtime), CumulusTemplates (+ CumulusTemplatePlugin),
CumulusQueue, CumulusMail, CumulusAssets, CumulusTesting (test support),
cumulus-cli (Sources/cumulus).
Tests mirror targets. Template language spec: docs/adr/0002.
