# Issue #62: Package.swift: warnings-as-errors now that tools 6.2 allows it

## Understanding

A policy decision with a one-line mechanical consequence. #15 (PR #61)
raised both manifests to `swift-tools-version:6.2`, which makes
`SwiftSetting.treatAllWarnings(as:)` (SE-0480) and `defaultIsolation`
(SE-0466) available. `docs/plans/issue-4.md` declined
`-warnings-as-errors` only because 6.1 had no setting and `unsafeFlags`
was not worth it; `docs/plans/issue-15.md` deferred the decision to this
issue. The gate today catches warnings by a human reading the build log
(`.claude/commands/preflight.md` step 3: "warnings are debt — list them,
don't hide them"; the issue body attributes that line to CLAUDE.md, but
it lives in `preflight.md`). This issue decides whether the compiler
enforces it instead, and records the answer.

**Decisions this plan commits to** (each acceptance criterion, in order):

1. **Inventory.** Probed 2026-09-23 on a `git archive HEAD` copy, cold
   `swift build --build-tests`:
   - macOS, Swift 6.4 (Xcode 26), default `swiftbuild` build system:
     **one** warning —
     `Tests/CumulusCLITests/NewCommandTests.swift:225:17: warning:
     variable 'new' was never mutated; consider changing to 'let'
     constant`. `New.run()` is non-`mutating` (`Sources/cumulus/New.swift:21`),
     so `let` is the fix.
   - `swift:6.2-noble` (Swift 6.2.4), native filesystem: the **same one**
     warning, nothing else.
   - SwiftPM's own manifest/"unhandled file" warnings: none. Plugin tool
     stderr: none.
   So "zero" was almost true; the fix is one word and lands first.
2. **Where the setting goes.** `treatAllWarnings(as: .error)` on **every
   target the root manifest defines that accepts `swiftSettings`** — the
   ten source/executable targets and the seven test targets — via one
   shared constant. There is no package-level default in the manifest
   API (`Package.init` takes no `swiftSettings`), and `.plugin` targets
   take none either, so "per target via a shared `let`" is the only
   spelling; the constant is what makes it read as a package policy.
   Test targets are included: they are code we maintain, and
   `swift build --build-tests` is the gate's build.
3. **The generated app does not adopt it.** `Sources/cumulus/AppTemplate/Package.swift`
   gets a comment recording that and showing the one-line opt-in; no
   `swiftSettings`. Reasoning: an app's inner loop is `cumulus dev`, whose
   failed build keeps the old server running — an unused variable
   mid-edit would silently freeze what the developer sees; Vapor
   deprecations surfacing under a newer toolchain would break an app that
   changed nothing; and Rails has no analogue (Ruby warnings never fail a
   Rails app). A framework repo owns every one of its warnings; an app
   developer chooses when to. The comment makes the choice visible where
   they would flip it.
4. **`defaultIsolation`: not adopted.** Nothing in M0 or the M1 Prose
   need (PRD §5) asks for `MainActor`-by-default, and a server framework
   whose handlers are `Sendable` structs (ADR 0006) wants the opposite.
   Recorded as a Non-Goal here and in the manifest comment; no setting.
5. **No ADR.** Not app-developer-facing API (no type, signature, template
   syntax, CLI flag or dependency). Precedent: #15 recorded the
   golden-mode guard — also gate policy — in `bin/check` comments and its
   plan, no ADR; the issue was filed without `needs-adr` for the same
   reason (`docs/plans/issue-15.md` A3). The decision is recorded in four
   places the affected reader will look: the manifest comment beside the
   constant, one line in CLAUDE.md → Swift conventions, the `preflight.md`
   report wording, and this plan.

**Verified facts the plan relies on** (all probed 2026-09-23; details in
Order of Operations step 0 so the implementer can reproduce them):

- Both toolchains honour the setting: with the strict manifest the
  `NewCommandTests:225` warning becomes `error:` on macOS 6.4/swiftbuild
  and on Linux 6.2.4/native; after the `let` fix both build clean and
  `swift test --skip-build` passes; a planted `let unused = 1` in
  `CumulusCore` fails both builds.
- **Dependencies are not affected — with one important exception.**
  SE-0480 ("Remote targets behavior") says SwiftPM strips warning-control
  flags from *remote* targets and passes `-suppress-warnings` instead.
  Verified in a consumer app built against the strict cumulus:
  Vapor/VaporTesting compile with `-suppress-warnings`; the app's own
  `App` target gets neither flag. **But a `.package(path:)` dependency
  is not "remote":** cumulus's targets compile with `-warnings-as-errors`
  inside the app build, and the planted `CumulusCore` warning failed the
  *app's* build. Consequence: an app that consumes cumulus by path (the
  Prose port, every `cumulus new --path` app) fails to build whenever
  cumulus itself would fail its own gate — consistent, but it must be
  written down. An app on `branch: "master"` (remote) gets cumulus's
  warnings suppressed.
- Generated template Swift compiles inside `CumulusFixtures` with the
  target's flags, so any warning the plugin's output produces becomes a
  build error there. The `#sourceLocation`/`#fileID` collision warning
  (`docs/plans/issue-10.md`, `PragmaFileName.swift`) is ungroupable and
  would be fatal — which is the right outcome; `SourceLocationTests`
  already guards it with `swiftc -c`, and the fixture build becomes a
  second tripwire. Today's three fixture views and the compiled golden
  corpus (`Tests/CumulusViewTests/CompiledGoldens/`) produce no warnings
  (they are in the inventory above).
- SE-0480 states that `-Xswiftc -suppress-warnings` then errors with
  "conflicting options" (stated by the proposal, not probed here).
  Nothing in the repo passes it (`bin/`, `Sources/cumulus`, `ci.yml`
  grep clean).

**Unrelated defect found while probing (not this issue's; see Risks):**
`cumulus new` writes a *flat* tree when the cumulus checkout lives under
`/private/tmp` (or any `/private/*` path). `Bundle.module.url(forResource:)`
reports the resource root as `/tmp/...` while `FileManager.enumerator`
yields `/private/tmp/...`, so `AppGenerator.swift:216`'s
`source.path.hasPrefix(root.path + "/")` fails and every entry falls
back to `lastPathComponent`. `NewCommandTests` cannot see it (the test
root is the checkout under `/Users/...`). File as a follow-up; do not fix
here.

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). Listed under
"Follow-ups filed during M0" in `docs/issues/m0/README.md` (`#62 … from
#15; deferred Non-Goal`). The Prose need is the same indirect one #15
named: every milestone merges through `bin/check`, and M1's port will be
the first path-dependency consumer of this manifest — the path-dep
finding above is exactly what the port needs to know before it starts.
PRD §7 locks "strict concurrency in all targets"; warnings-as-errors is
the same posture applied to the rest of the compiler's output.

## ADR Coverage

**No new API surface.** A `SwiftSetting` in the root manifest and a
comment in the generated manifest change no type, signature, template
syntax, CLI flag or dependency, so no accepted ADR is engaged and no
`/design-api` is needed. The policy is recorded in CLAUDE.md (the
constitution for conventions of this kind — it already holds "no
`@unchecked Sendable` without a comment"), not as an ADR; `docs/adr/`
records product/architecture decisions (ODM, templates, jobs, bridge,
naming), and #15 set the precedent that gate policy lives in the gate
and its docs. If a reviewer wants an ADR anyway, the answer is a new
record, never an edit to an accepted one (docs/adr/README.md).

## Files to Touch

- `Tests/CumulusCLITests/NewCommandTests.swift` — line 225: `var new` → `let new`. The only warning either toolchain prints; must land before the switch flips.
- `Package.swift` — top-level `let strictWarnings: [SwiftSetting] = [.treatAllWarnings(as: .error)]` with a comment recording the policy, the path-dependency consequence, `defaultIsolation` not adopted, and that plugin targets take no settings; `swiftSettings: strictWarnings` on all 17 non-plugin targets (`CumulusCore`, `CumulusData`, `CumulusView`, `CumulusTemplates`, `cumulus-template-compiler`, `CumulusQueue`, `CumulusMail`, `CumulusAssets`, `CumulusFixtures`, `cumulus-cli`, and the seven test targets). `CumulusTemplatePlugin` untouched (no such parameter).
- `Sources/cumulus/AppTemplate/Package.swift` — a comment on the `App` target: warnings stay warnings in a generated app on purpose (inner loop, toolchain drift), with the one-line opt-in `swiftSettings: [.treatAllWarnings(as: .error)]`; note that a `--path` checkout of cumulus keeps its own setting. No setting added. Counts as a generator change (CLAUDE.md → Workflow: the gated generator test must run).
- `CLAUDE.md` — Swift conventions: one bullet stating warnings are errors in every root target, that the fix for an unfixable warning is `treatWarning(_:as: .warning)` for its named group plus an issue (never `-suppress-warnings`, never dropping the setting), and that generated apps do not carry it.
- `.claude/commands/preflight.md` — step 3: the "warnings introduced by the change" report line now says compiler warnings in the package's own targets are build errors, so what is left to list is SwiftPM's own output (unhandled files, manifest) and template-compiler stderr.
- `.claude/skills/cumulus-conventions/SKILL.md` — "App layout" section: one bullet — a `--path` app inherits cumulus's `-warnings-as-errors` for cumulus's targets (path deps are not "remote" to SE-0480); a `branch:` app gets them suppressed; the app's own targets carry no setting unless the developer adds one.
- `docs/issues/m0/README.md` — tick `#62`; add a box for the `/private/*` generator follow-up once filed.

Not touched: `.github/workflows/ci.yml` and `bin/check` (the flag lives
in the manifest; no gate step changes, so the twin rule is unaffected),
`Package.resolved` (a setting does not resolve anything — verify the
diff is empty), `Plugins/`, `Sources/cumulus/AppTemplate/bin/check` /
`ci.yml` / `README.md` (no behaviour change in the generated app), any
golden, `docs/perf/inner-loop.md` (see Non-Goals).

## Order of Operations

0. **Reproduce the probes (optional but cheap; needed if the toolchain
   moved since 2026-09-23).** From the worktree:
   `git archive HEAD | tar -x -C <scratch>/inv`, then in `<scratch>/inv`
   `swift build --build-tests 2>&1 | grep -c 'warning:'` → expect `2`
   (one diagnostic, echoed twice). Linux:
   `git archive --format=tar HEAD | docker run --rm -i -w /tmp
   swift:6.2-noble bash -c 'mkdir cumulus && tar -x -C cumulus && cd
   cumulus && swift build --build-tests 2>&1 | grep -i warning:'` —
   `git clone` fails from a linked worktree; `git archive` is the recipe
   (`docs/perf/inner-loop.md`). Do **not** run `cumulus new` from a
   scratch checkout under `/private/tmp` for the consumer probe (flat
   tree, see Understanding); copy `Sources/cumulus/AppTemplate` by hand
   and `sed` the two placeholders instead.
1. **Fix the one warning.** `NewCommandTests.swift:225` → `let new`.
   Verifiable: `swift build --build-tests 2>&1 | grep -c 'warning:'` →
   `0`; `swift test --skip-build --filter CumulusCLITests` green.
2. **Root manifest.** Add the constant and comment above `let package`;
   add `swiftSettings: strictWarnings` to the 17 targets (parameter
   position verified on both toolchains: after `resources:`/`exclude:`,
   before `plugins:` on `CumulusFixtures`; `.plugin(...)` rejects the
   parameter with `extra argument 'swiftSettings' in call`).
   Suggested comment text for the constant:
   ```swift
   // Warnings are errors in every target this manifest defines (SE-0480,
   // tools 6.2; decided in #62). SwiftPM strips the flag and passes
   // -suppress-warnings for *remote* dependencies, but a `.package(path:)`
   // consumer (a `cumulus new --path` app, the Prose port) compiles these
   // targets with the flag intact — cumulus must build warning-free
   // wherever it is built. Plugin targets take no swiftSettings.
   // `defaultIsolation` (SE-0466) is deliberately not set: no M0/M1 need.
   let strictWarnings: [SwiftSetting] = [.treatAllWarnings(as: .error)]
   ```
   Verifiable: `swift package dump-package | grep -c treatAllWarnings`
   → `17`; `swift build --build-tests` clean; `git diff Package.resolved`
   empty. Negative check for the PR body: add a file containing
   `func probe() { let unused = 1 }` to `Sources/CumulusCore/`, build,
   observe `error: initialization of immutable value 'unused' was never
   used`, delete the file. Do not commit the probe.
3. **Generated-app manifest comment.** In `AppTemplate/Package.swift`,
   above `.executableTarget(name: "App", …)`:
   ```swift
       // Warnings stay warnings here on purpose: `cumulus dev` keeps the
       // previous server when a build fails, so a warning-as-error mid-edit
       // would freeze what you see, and a toolchain update could break an
       // app that changed nothing. To make the gate enforce it, add
       // `swiftSettings: [.treatAllWarnings(as: .error)]` to the targets
       // below. (A `--path` Cumulus checkout keeps its own setting.)
   ```
   Keep it inside the `Package(` literal so `swift format lint` (which
   lints resource `.swift` files, `docs/plans/issue-12.md`) stays happy;
   `swift format lint --strict --recursive Sources` after editing.
   Verifiable: `NewCommandTests` still passes (it asserts on `name:` and
   the `.package(` line, not on comments).
4. **Docs.** CLAUDE.md bullet, `preflight.md` step 3, SKILL.md App
   layout bullet. Verifiable: `grep -n "warnings are debt" .claude` →
   the new wording; `grep -n treatAllWarnings CLAUDE.md
   .claude/skills/cumulus-conventions/SKILL.md` → one hit each.
5. **Ledger and follow-up.** File the `/private/*` generator bug
   (`gh issue create`, `area:cli`, `kind:bug`; body: the two paths and
   `AppGenerator.swift:216`; fix sketch: compare
   `resolvingSymlinksInPath()`-canonicalised paths or derive the relative
   path from the enumerator's own `URL` relative to a canonicalised root;
   test: a `NewCommandTests` case that copies the template under
   `/private/tmp` — or, simpler, a unit test of the relative-path
   computation with a `/tmp` root and `/private/tmp` child). Tick `#62`
   and add the new box in `docs/issues/m0/README.md`, same commit.
6. **Gates, in this order, results in the PR body.**
   `bin/check`; then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` (required: the AppTemplate manifest changed, ~3 min;
   it nests a full build of a generated `--path` app against this
   checkout, which is precisely the path-dependency case above);
   then the container: `git archive --format=tar HEAD | docker run --rm
   -i -w /tmp swift:6.2-noble bash -c 'mkdir cumulus && tar -x -C
   cumulus && cd cumulus && swift build --build-tests && swift test
   --skip-build'` (archives `HEAD`, so commit first; Mongo suites skip).
   Record the inventory (step 0 or the 2026-09-23 numbers above), the
   negative check from step 2, and the three gate results.

Steps 1 and 3–4 are independent; 2 depends on 1 (the build would fail
otherwise — a useful thing to see once, but not to commit); 6 depends on
all.

## Test Strategy

- **The build is the test.** `swift build --build-tests` inside
  `bin/check` on macOS and the container run on Linux prove the
  positive case (clean under the flag on both toolchains); the existing
  suites prove no behaviour changed (`swift test --skip-build`, all
  targets — no test file changes beyond the one-word fix in
  `NewCommandTests`, whose assertions are untouched).
- **The negative case is a documented manual probe, not a committed
  test.** Proving "a warning fails the build" in Swift Testing would need
  a nested `swift build` of a scratch package with a planted warning —
  minutes per run to check what is SwiftPM's contract (SE-0480), not
  ours. Record the step-2 probe output in the PR body instead; the
  `#fileID` collision already has a real test
  (`SourceLocationTests`, "two views with one basename produce no
  #fileID warning") that guards the one warning class the fixture build
  would otherwise be the only tripwire for.
- **Generator:** `CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests` builds and tests a generated app against this
  checkout by path — the case where cumulus's flag survives into the
  app build. It must pass unchanged; a failure there is a warning in
  cumulus under the app's build configuration, which is a real finding.
- **No goldens move.** The compiler, its output and the harness are
  untouched; `GoldenTests` and `CompiledGoldenTests` run in check mode
  under the gate as always. A golden diff here is a regression, not a
  refresh.
- **No Mongo-dependent behaviour changes**; `CumulusDataTests` /
  `CumulusFixturesTests` skip or run exactly as before.

## Non-Goals

- **Do not put `treatAllWarnings(as: .error)` in the AppTemplate
  manifest** — decided above; the comment is the deliverable. Do not add
  it to the generated app's `bin/check` or `ci.yml` via `-Xswiftc
  -warnings-as-errors` either: SE-0480 says `-Xswiftc` flags are
  appended after the manifest's for every target, dependencies
  included, so it would either make Vapor's warnings fatal or collide
  with the `-suppress-warnings` SwiftPM adds for remote deps — not
  probed, and not worth probing for a path the plan rejects anyway.
- **Do not adopt `defaultIsolation`** or any other 6.2 manifest feature
  (`treatWarning(_:as:)` for named groups included — nothing needs one
  today; it is the escape hatch CLAUDE.md names for a warning that
  cannot be fixed, to be used only with an issue).
- **Do not use `-suppress-warnings`, `unsafeFlags`, or drop the setting
  on one target to get to green.** If a target cannot be made clean,
  stop and report; that is a finding, not a formatting problem.
- **Do not touch `Plugins/CumulusTemplatePlugin`** to compensate for
  `.plugin` having no `swiftSettings`; its two source files are read by
  every build and any warning there shows in the log as before.
- **Do not fix the `/private/*` generator bug here** — file it (step 5).
  It is a `cumulus new` defect with its own test shape and touches
  `AppGenerator.swift`, which this issue has no reason to open.
- **Do not re-bench** (`bin/bench-rebuild`, `docs/perf/inner-loop.md`):
  `-warnings-as-errors` changes what a diagnostic *does*, not the work
  the compiler performs; the § Baseline numbers stand.
- **Do not edit `ci.yml`** "for the twin rule": no gate step changes.
  Do not re-enable CI to prove Linux; the container run is the
  CLAUDE.md-prescribed substitute.
- **Do not write an ADR.** Reasoned in ADR Coverage; if the reviewer
  disagrees, that is a new record, not a rewrite of this plan's edits.

## Risks

- **Toolchain upgrades now turn new warnings into red gates.** That is
  the policy's point, but say it in the commit body: the fix on an
  upgrade is to fix the warning, or `treatWarning("<Group>", as:
  .warning)` with an issue — never a global suppression. Xcode 26 /
  Swift 6.4 and 6.2.4 are both clean today.
- **Path-dependency coupling.** The Prose port (M1) will consume cumulus
  by `--path`; a warning in cumulus under the *app's* toolchain breaks
  the app build even if cumulus's own gate was run on a different
  machine. Both ends are the same developer and the same toolchain
  floor, so this is a documentation obligation (manifest comment,
  SKILL.md bullet), not a blocker. Note it in the PR body for the
  `/port` command's benefit.
- **Template-authored warnings become fixture build errors.** A view
  with an unused `@for` variable, or any construct whose generated Swift
  warns, now fails `CumulusFixtures` with swiftc's wording pointed at the
  template line via `#sourceLocation`. Today's fixtures are clean; a
  future fixture that trips this is a real gap in codegen or diagnostics
  (#8's territory), not a reason to weaken the fixture target.
- **The `#fileID` collision warning is fatal now.** Only if two
  `PragmaFileName`s share a last component, which `TemplateTypeName` /
  `PragmaFileName` prevent by construction and `SourceLocationTests`
  checks. Fine — but if someone regresses it, the failure shows up as a
  wall of errors in `CumulusFixtures`; the test's message names the
  cause.
- **Test targets under the flag** could surface warnings only certain
  toolchains emit (e.g. a `#expect` on an always-true literal). None do
  today on either toolchain; if one appears on a future toolchain the
  fix is in the test.
- **Generator test environment.** Run it from the worktree (under
  `/Users/...`), not from a scratch copy under `/private/tmp`, or the
  unrelated flat-tree bug will masquerade as a failure of this change.
- **`swift format` on `Package.swift`.** The root manifest is outside
  the lint paths (`Sources Tests Plugins`), so formatting there cannot
  fail the gate; still run `swift format --in-place Package.swift` so the
  17 edits are not hand-aligned. The AppTemplate manifest *is* linted.

## Complexity Assessment

**low** — agrees with the label. One-word test fix, one constant plus
17 identical parameters, three comments/doc lines, and a ledger tick;
every claim the plan makes was probed on both toolchains and the only
non-obvious fact (path dependencies keep the flag) is recorded where the
port will read it. The time cost is the mandatory generator run and the
container build.
