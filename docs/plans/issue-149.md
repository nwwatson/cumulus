# Issue #149: Document the harmless "Internal Error … Corrupted JSON" build line from the swift-syntax 602.0.0 macro plugin; keep the prebuilt pin

## Understanding

A clean `swift build` in `swift:6.2-noble` (Swift 6.2.4) prints, interleaved
with the compile jobs of any module that expands `@Model`:

```
Internal Error: dataCorrupted(Swift.DecodingError.Context(codingPath: [], debugDescription: "Corrupted JSON", underlyingError: Optional(unexpected end of file)))
```

and exits 0. The emitter is the `CumulusDataMacros` plugin executable
(swift-syntax's `CompilerPluginMessageHandler.handleNextMessage()`). The
trigger is swift-frontend's teardown: since swiftlang/swift `f735928597`
(6.2.1+, also on 6.4) `~LoadedExecutablePlugin` sends an empty message — an
8-byte zero header — as a termination signal before closing the pipes and
sending `SIGTERM`. swift-syntax 602.0.0 hands the zero-length frame to its
JSON scanner and fails; the plugin-side fix (`if count == 0 { return nil }`,
swiftlang/swift-syntax#3164) first shipped in 603.0.0, and there is no
602.0.x patch. It prints only when the plugin reads the frame before
`SIGTERM` lands, which a busy parallel clean build makes likely. The issue's
diagnosis is sound and was re-confirmed here (below).

**The decision (owner, 2026-10-05): option C — keep `exact: "602.0.0"` and
document the line.** The originally proposed bump to 603.0.1 was dropped
because its premise was wrong, as this planner verified in scratch copies
of 5be34cb:

| | 602.0.0 (today's pin) | 603.0.1 (was proposed) | 603.0.2 |
|---|---|---|---|
| macOS, `swiftlang-6.4.0.34.1`: CDN manifest `prebuilts/swift-syntax/<v>/swiftlang-6.4.0.34.1-macosx27.0.json` | **200** (cached bundle `…-MacroSupport/{Modules,lib}`, zero `.o`) | **404** | 200 |
| Linux, `swift-6.2.4-RELEASE`: CDN manifest `prebuilts/swift-syntax/<v>/swift-6.2.4-RELEASE-manifest.json` | **200** (tarball `…-MacroSupport-ubuntu_noble_aarch64.tar.gz`, 13 MB) | **404** | **404** |
| `swift package resolve` + `swift build -v`, macOS 6.4 | prebuilt (no `SwiftSyntax*.o` in products) | `.build/prebuilts/swift-syntax/603.0.1/` created **empty**, no cache entry, `SwiftSyntax.o`/`SwiftParser.o`/`SwiftSyntax509.o`… in `.build/out/Products/Debug` — **from source** | not run |
| `swift package resolve` + `swift build -v`, `swift:6.2-noble`, native fs | prebuilt; **4** `Internal Error` lines in the clean log; plugin prints the error on `head -c 8 /dev/zero \| CumulusDataMacros-tool` | `…/603.0.1/swift-6.2.4-RELEASE-manifest.json` written as **`{"libraries":[],"version":1}`**; **269** compile jobs reference `checkouts/swift-syntax/Sources`; `SwiftSyntax.build`/`SwiftSyntax-tool.build` exist; 0 `Internal Error` lines; plugin exits 0 silently | not run |
| Clean `swift build -v` wall time, same Docker VM, back-to-back single runs | **3 m 47 s** (SwiftPM "226 s") | **4 m 15 s** (SwiftPM "254 s") — **≈ +28 s, +12 %** | — |

603.0.0 has no prebuilt for either toolchain; only 601.0.1 and 602.0.0 have
a `swift-6.2.4-RELEASE` manifest. So no 603.x is prebuilt for the Linux
toolchain the deploy image (#119) and CLAUDE.md's Linux probe use, and the
"prebuilt 603.0.1" the issue reported was the empty directory SwiftPM
creates regardless. ADR 0013 §1 pinned exact *because* the prebuilt
resolves; reversing that for a cosmetic line was the owner's call, and the
owner declined.

What this issue therefore delivers: (1) a truthful comment at the pin, for
whoever next thinks of bumping it; (2) a new `extends 0013 §1` record with
the root cause, the outputs-unaffected evidence, the options and their
measured costs, the revisit trigger, and the correct way to verify a
prebuilt is in use; (3) one-sentence pointers to that record wherever the
repo documents Linux/container builds or deployment; (4) the agent-memory
correction; (5) the m1 ledger tick. **No change to `Package.resolved`, no
Swift source change, nothing filtered or suppressed anywhere.**

Where the repo documents Linux/container builds or deployment today
(audited by grep for `6.2-noble`/`docker`/`container`/`deploy` outside
`docs/plans/`, `docs/issues/*/NN-*.md` drafts, `docs/reviews/` and
`.build/`):

- `CLAUDE.md` Workflow bullet, lines 60-63 ("probe them in a
  `swift:6.2-noble` container on its native filesystem").
- `docs/demos/m0.md` "## On Linux" (the `git archive | docker run …
  swift:6.2-noble` recipe, lines 278-297).
- `docs/perf/inner-loop.md` § M1 `@Model` macro cost → Method → the
  "**Prebuilts honoured (evidence).**" bullet (lines 337-344), which cites
  `prebuilts/swift-syntax/602.0.0/… present` as evidence — the very
  heuristic the ADR corrects — alongside the `.o` counts that are the real
  evidence. Historical text stays; it gets a forward pointer.
- `Sources/cumulus/AppTemplate/Dockerfile` (`FROM swift:6.2-noble AS build`
  → `RUN swift build -c release …`): the deploy build whose log every
  generated app's operator reads. The pin is transitive, so the line shows
  there.
- `.github/workflows/ci.yml` (disabled, but kept in sync per `bin/check`'s
  header) and `Sources/cumulus/AppTemplate/.github/workflows/ci.yml` — the
  jobs with `container: swift:6.2-noble`.
- **No standalone deploy doc exists yet.** #119 (production deploy
  template) is unimplemented; `docs/cli/db-prepare-output.md` § "Container
  start (#119)" is about the entrypoint, not the build, and gets nothing.
  The plan does not invent a deploy README; when #119 writes one, its
  Dockerfile comment is the thing it will carry forward.

## Milestone

**M1 — Public Prose, read-only** (PRD §5). The pull is #119's production
deploy template: its image builds in `swift:6.2-noble`, and the line was
misread as a fault in exactly that context during #148's review. M1's
"deployable artifact" criterion (PRD §5) is served by a deploy log whose
one alarming line is explained where the reader stands.

## ADR Coverage

**No new app-developer-facing API.** No `/design-api`.

The decision touches an accepted record's rationale (ADR 0013 §1, "pinned
to an exact release so SwiftPM's prebuilt swift-syntax resolves"), and the
issue asks for a record. `docs/adr/README.md`: records are "never edited
after acceptance — superseding decisions get new records", so this is a
**new record, `docs/adr/0017-swift-syntax-602-termination-noise.md`**,
status `accepted · <merge date> · extends 0013 §1 (does not supersede it)`.
0017 is the next free number (`ls docs/adr/` ends at 0016 today; re-check
on the day). Body, to be transcribed verbatim with the date filled in:

```markdown
# 0017 — swift-syntax stays at 602.0.0: the plugin's "Internal Error … Corrupted JSON" line is known, harmless noise

**Status:** accepted · <YYYY-MM-DD> · extends 0013 §1 (does not supersede it)

ADR 0013 §1 pinned swift-syntax to an exact release so SwiftPM serves its
prebuilt swift-syntax instead of compiling it from source, and measured the
from-source cost as the case to avoid. This record keeps that pin at
602.0.0, explains the one line of noise it produces, records why the obvious
fix was declined, and says how to tell whether a prebuilt is actually in
use. Issue #149.

## The symptom

A clean `swift build` in `swift:6.2-noble` (Swift 6.2.4) can print, among
the compile jobs of a module that expands `@Model`:

    Internal Error: dataCorrupted(Swift.DecodingError.Context(codingPath: [], debugDescription: "Corrupted JSON", underlyingError: Optional(unexpected end of file)))

The build exits 0 and prints `Build complete!`. First seen 2026-10-05 in
#148's Linux proof; it reproduces on trees that predate #148. It has not
been seen in a real macOS build, though the plugin-level fault is identical
there.

## Root cause

- **Emitter:** the `CumulusDataMacros` plugin executable
  (`CumulusDataMacros-tool`), from swift-syntax's
  `CompilerPluginMessageHandler.handleNextMessage()`: `fputs("Internal
  Error: \(error)")`, then `exit(1)`. Not SwiftPM, not swift-driver, not
  `CumulusTemplatePlugin`.
- **Trigger:** swift-frontend's teardown. Since swiftlang/swift
  `f735928597` ("[Macros] Send termination signal to macro plugin",
  cherry-picked to `release/6.2`, so 6.2.1+, and on 6.4)
  `~LoadedExecutablePlugin` calls `sendMessage("")` — an 8-byte header of
  zero — then closes the pipes, sends `SIGTERM` and waits up to 1 s.
- **Skew:** swift-syntax 602.0.0 passes the zero-length frame to its JSON
  scanner, which fails with "unexpected end of file" (plain EOF is handled
  cleanly). The plugin side was fixed in swiftlang/swift-syntax#3164
  (`7cee8ba40d`, `if count == 0 { return nil }`), first shipped in
  **603.0.0**. There is no 602.0.x patch release.
- **Intermittent** because the line prints only if the plugin reads the
  frame before `SIGTERM` arrives; a busy parallel clean build lets it win.

Deterministic repro, no compiler needed (both platforms, 602.0.0):

    head -c 8 /dev/zero | <bin>/CumulusDataMacros-tool   # Internal Error …, exit 1
    <bin>/CumulusDataMacros-tool </dev/null              # silent, exit 0

## The outputs are unaffected

The frame arrives only after every `expandAttachedMacro` reply (captured
plugin stdin: 12 of 12 sessions end `getCapability`, expansions…, then
`00 00 00 00 00 00 00 00`). `Note.swift.o` and `CumulusFixtures.swiftmodule`
are byte-identical (sha256) between a replay that printed the line and one
that did not. swift-frontend never checks the plugin's exit status, and
nothing truncated is left for an incremental build to read. A clean
`swift:6.2-noble` build of 5be34cb printed the line 4 times and exited 0;
`swift test` in the same container passed every non-Mongo suite.

## Options and their costs (measured 2026-10-05)

Same Docker VM, `swift build -v`, native container filesystem, single
back-to-back runs; macOS from ADR 0013 §1's spike.

| Option | Line | Clean build, `swift:6.2-noble` | macOS 6.4 |
|---|---|---|---|
| **Keep 602.0.0 (chosen)** | printed on busy clean Linux builds | 3 m 47 s (prebuilt; SwiftPM "226 s") | prebuilt |
| Bump to 603.0.1 | gone | 4 m 15 s (**from source**; SwiftPM "254 s"; 269 swift-syntax compile jobs) — ≈ **+28 s, +12 %** | **from source** (no prebuilt for `swiftlang-6.4.0.34.1`), ≈ +16 s per 0013 §1 |
| Bump to 603.0.2 | gone | from source, same cost | prebuilt |
| Filter the line | hidden | — | — |

On 2026-10-05 swift.org publishes no prebuilt swift-syntax 603.0.0 or
603.0.1 for either toolchain, and no 603.x at all for `swift-6.2.4-RELEASE`
(only 601.0.1 and 602.0.0 have `…/<v>/swift-6.2.4-RELEASE-manifest.json`).
603.0.2 is prebuilt for `swiftlang-6.4.0.34.1` (macOS) only. Linux is where
the line shows and where the deploy image (#119) builds, so every bump
trades a permanent clean-build cost in the deploy image for a cosmetic line.
Filtering is forbidden by CLAUDE.md ("never `-suppress-warnings`", and the
issue's own "must not be filtered or suppressed").

## Decision

- The pin stays `exact: "602.0.0"`. The comment at the pin names the line,
  says it is harmless, and names the revisit trigger.
- **Revisit trigger:** a swift-syntax release ≥ 603.0.0 with a prebuilt for
  the toolchain the deploy image uses (today `swift-6.2.4-RELEASE` in
  `swift:6.2-noble`), or a move of that image to a toolchain that has one.
  Either is its own issue; the second also touches CLAUDE.md's probe line
  and the generated `ci.yml`.
- Where the repo documents Linux/container builds or deployment, a
  one-sentence note points readers who see the line here.

## How to verify a prebuilt is actually used

`.build/prebuilts/swift-syntax/<version>/` **exists whether or not a
prebuilt was found**: SwiftPM 6.4 leaves it empty, and SwiftPM 6.2.4 writes
a placeholder `swift-<toolchain>-manifest.json` whose content is
`{"libraries":[],"version":1}`. Its presence proves nothing. Evidence that
a prebuilt is in use:

- the bundle is populated: `.build/prebuilts/swift-syntax/<version>/
  <toolchain>-MacroSupport*/` with `Modules/` and `lib/` (macOS caches it
  under `~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/
  <version>/`) and **no** `.o` files inside; and
- `swift build -v` shows no compile jobs referencing
  `checkouts/swift-syntax/Sources` (the `_SwiftSyntaxCShims` C target may
  still appear — a handful of jobs, not hundreds), and no
  `SwiftSyntax.o`/`SwiftParser.o` in the products directory
  (`.build/out/Products/Debug/` on 6.4's swiftbuild layout) or
  `SwiftSyntax*.build` directories with `.o` files under
  `.build/<triple>/debug/`.

Before trusting a CDN probe, use the file names SwiftPM uses: macOS 6.4
`https://download.swift.org/prebuilts/swift-syntax/<v>/swiftlang-6.4.0.34.1-macosx27.0.json`;
Linux 6.2.4 `…/<v>/swift-6.2.4-RELEASE-manifest.json`. A 200 is a prebuilt;
a redirect to `swift.org/404.html` is not.

## Rejected

Bumping to 603.0.1 or 603.0.2 (table above). Moving the Linux toolchain
now (a #119-sized change for a log line). Any `grep -v`, `2>/dev/null`, or
wrapper around build output.
```

## Files to Touch

- `Package.swift` — **lines 33-34 only**: replace the two-line comment above
  the swift-syntax `.package` with the comment below. The `.package(…
  exact: "602.0.0")` line is untouched.

  ```swift
        // Exact, so SwiftPM serves its prebuilt swift-syntax for the toolchain
        // instead of compiling it from source (ADR 0013 §1). Known noise: a
        // clean build may print `Internal Error: dataCorrupted(… "Corrupted
        // JSON" …)` from the CumulusDataMacros plugin. It is harmless — the
        // compiler's empty termination message, which swift-syntax handles
        // only from 603.0.0 (swiftlang/swift-syntax#3164) — and no 603+
        // release is prebuilt for our toolchains. Bump only when a 603+
        // prebuilt exists for the deployed toolchain (ADR 0017, #149).
  ```
- `Package.resolved` — **not touched** (criterion 1). Do not run `swift
  package update`; `swift build` alone will not rewrite it.
- `docs/adr/0017-swift-syntax-602-termination-noise.md` (new) — the record
  above, verbatim, date filled in.
- ~~`CLAUDE.md`~~ (dropped; see Non-Goals) — Workflow bullet, after "…probe them in a `swift:6.2-noble`
  container on its native filesystem." insert: "A clean container build may
  print `Internal Error: dataCorrupted … "Corrupted JSON"` from the `@Model`
  macro plugin; that line is harmless, explained in ADR 0017." (Keeps the
  bullet's wrap width.)
- `docs/demos/m0.md` — "## On Linux", a new one-sentence paragraph after
  the "This runs on the container's native filesystem…" paragraph: "If the
  build prints `Internal Error: dataCorrupted … "Corrupted JSON"`, that is
  the swift-syntax 602.0.0 macro plugin reacting to the compiler's
  termination message; it is harmless and the build's outputs are unaffected
  — see [ADR 0017](../adr/0017-swift-syntax-602-termination-noise.md)."
- `docs/perf/inner-loop.md` — the "**Prebuilts honoured (evidence).**"
  bullet (line 337): append one sentence, leaving the measurements as
  written: "(The `prebuilts/…` directory alone is not proof — SwiftPM
  creates it even when no prebuilt exists; the `.o` counts are the evidence.
  ADR 0017 § How to verify a prebuilt is actually used.)"
- `Sources/cumulus/AppTemplate/Dockerfile` — two comment lines above `RUN
  swift build -c release --static-swift-stdlib --product App`:
  "# A clean build may print `Internal Error: dataCorrupted … "Corrupted
  JSON"` from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017."
  No instruction changes.
- `.github/workflows/ci.yml` and
  `Sources/cumulus/AppTemplate/.github/workflows/ci.yml` — one YAML comment
  above the first `container: swift:6.2-noble` in each: "# Linux build logs
  may show `Internal Error: dataCorrupted … "Corrupted JSON"` from the
  model-macro plugin; harmless, Cumulus ADR 0017." Nothing else; the root
  workflow stays disabled.
- `.claude/agent-memory/issue-planner/project_macro_and_bson_facts.md`,
  `.claude/agent-memory/issue-planner/MEMORY.md`,
  `.claude/agent-memory/issue-planner/feedback_reprobe_issue_claims.md`
  (new) — **already edited in this worktree by the planning session**
  (uncommitted): the 603.x facts (no prebuilt for 6.2.4; 603.0.0/.1 none for
  6.4; 603.0.2 macOS-only), the "directory is not proof / populated bundle +
  zero compile jobs" rule, the CDN probe URLs, and the measured costs. The
  implementer reviews them against criterion 6 and stages them explicitly
  (agent memory is versioned on purpose; never gitignore it). They already
  satisfy the criterion; the only edit to consider is none.
- `docs/issues/m1/README.md` — under "### Follow-ups filed during M1" add
  `- [x] #149 — Chore: document the harmless swift-syntax 602.0.0
  "Internal Error … Corrupted JSON" build line; keep the prebuilt pin →
  ADR 0017`.
- **Not touched:** `docs/adr/0013-odm-surface.md` (accepted; its 602.0.0
  measurement table is history and still true); `docs/issues/m1/
  10-risk-macro-build-cost.md`, `19-production-deploy-template.md`,
  `27-m1-demo-production-deploy.md` (filed drafts, not docs); `docs/cli/
  db-prepare-output.md` (entrypoint, not build); `bin/check`, `bin/setup`,
  `bin/demo-m0`, `bin/bench-rebuild` (they do not document the container
  build and must not touch output); `Sources/**/*.swift`, `Tests/**`,
  `Package.resolved`.

## Order of Operations

1. `git fetch origin && git rebase origin/master` (branch cut from 5be34cb =
   master; expect a no-op).
2. Edit the `Package.swift` comment (verbatim above). `git diff` must show
   only comment lines; `swift package describe >/dev/null` must leave
   `Package.resolved` unchanged (`git status --short Package.resolved`
   empty). Note `bin/check`'s lint covers `Sources Tests Plugins`, not
   `Package.swift`, so keep the comment hand-wrapped at the existing width.
3. Write `docs/adr/0017-swift-syntax-602-termination-noise.md` (verbatim
   body, today's date). `ls docs/adr/` confirms 0017 is free.
4. Add the pointer notes (not `CLAUDE.md`; see Non-Goals): `docs/demos/m0.md`,
   `docs/perf/inner-loop.md`, the AppTemplate `Dockerfile`, both `ci.yml`.
   Each is one or two comment/prose lines with no behavioural change.
5. Review the three agent-memory files already modified in the worktree
   against criterion 6; stage them explicitly by path.
6. Tick the m1 ledger.
7. Honesty check for criterion 5: `grep -rn "Internal Error" bin
   Sources/cumulus/AppTemplate .github Package.swift docs/adr/0017-*`
   must hit only comments/prose; `grep -rn "grep -v\|2>/dev/null" bin
   Sources/cumulus/AppTemplate/bin Sources/cumulus/AppTemplate/Dockerfile`
   must show no new hits compared with `origin/master`.
8. `bin/check` on macOS with Mongo up. Then, because a generator resource
   (`AppTemplate/Dockerfile`, `AppTemplate/.github/workflows/ci.yml`)
   changed, `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (CLAUDE.md: run it when the CLI generator changes; `NewCommandTests`
   `generatedTree` lists files, not contents, so no test edit is expected).
9. Optional but cheap proof for the PR body: `git archive --format=tar
   "$(git write-tree)" | docker run --rm -i swift:6.2-noble bash -c 'mkdir
   /w && cd /w && tar -x && swift build 2>&1 | grep -c "Internal Error"'`
   — any non-zero count simply re-demonstrates the line the ADR documents
   (it printed 4 times on 5be34cb in this session). It is not a gate.
10. PR body: `bin/check` result, generator-build result, the grep from
    step 7, the line count from step 9 if run, and a sentence that
    `Package.resolved` is byte-identical to master. Commit body: "Serves M1
    (#119's deploy log; ADR 0017)". Comment on #119 that its Dockerfile
    already carries the note, so the deploy template inherits it.

## Test Strategy

No new tests: this change is comments and prose. The repo's idioms give
nothing to pin — there is no template-compiler behaviour (no goldens), no
ODM/queue behaviour (no Mongo suite), and the generator's resource change
is comment-only.

What must pass unchanged, and why that is not a regression:

- `bin/check` (format lint of `Sources Tests Plugins`, `swift build
  --build-tests`, `swift test --skip-build` with Mongo up) — nothing
  compiled changes; `Package.resolved` is untouched, so the dependency graph
  and prebuilt resolution are exactly master's.
- `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
  (`NewCommandTests.generatedAppBuildsAndServesThePage` and the
  placeholder/tree cases) — `Dockerfile` and `ci.yml` gain comments only;
  `generatedTree` compares the file list (`"Dockerfile"`, `"README.md"`
  entries at `NewCommandTests.swift:17-22`), not contents, and the nested
  build does not run the Dockerfile.
- `CumulusDataMacrosTests` — untouched; the plugin binary is the same
  602.0.0 build.
- No golden changes; no existing test changes.

The acceptance evidence is documentary and goes in the PR body (step 7's
grep for criterion 5, `git diff --stat` showing no `Package.resolved` and
no `Sources/**/*.swift`).

## Non-Goals

- **Do not edit `CLAUDE.md`** (orchestrator amendment, 2026-10-05). The
  pointer sentence proposed above for its Workflow bullet is out of scope:
  no acceptance criterion asks for it, and the project instruction file is
  the owner's to change. The other pointer notes cover readers who hit the
  line; the PR body offers the sentence for the owner to add if wanted.
- **Do not bump swift-syntax** to 603.0.1, 603.0.2, 604.x or a prerelease,
  and do not touch `Package.resolved` for any reason. The decision is
  recorded; a future bump is a new issue with a re-probe.
- **Do not edit ADR 0013** (`docs/adr/README.md`); the record is the new
  0017. Do not "correct" 0013 §1's measurement table or
  `docs/perf/inner-loop.md`'s historical numbers.
- **Do not filter, grep away, redirect, or wrap build output** in
  `bin/check`, `bin/setup`, `bin/demo-m0`, `bin/bench-rebuild`, the
  Dockerfile, either `ci.yml`, or the generator — the line stays visible by
  design (CLAUDE.md; criterion 5).
- **Do not add `--disable-experimental-prebuilts`** anywhere to "make the
  behaviour consistent"; the point of the pin is the prebuilt.
- **Do not change the Linux image** (`swift:6.2-noble`) in the Dockerfile,
  CLAUDE.md or `ci.yml`; a toolchain move is its own issue (and the Linux
  6.4 prebuilt URL scheme was not probed — claim nothing about it).
- **Do not invent a deploy README** or a `docs/deploy/` page for the note;
  #119 owns the production template's docs and will inherit the Dockerfile
  comment.
- **Do not add a test** that execs `CumulusDataMacros-tool` with a zero
  frame to pin the symptom; a Linux test target depending on the `.macro`
  target breaks `CumulusCLITests` (`Package.swift` trailing comment), and
  pinning noise we have chosen to keep buys nothing.
- **Do not touch `Sources/CumulusDataMacros`** or its tests.
- **Do not reword the `Package.swift` comment beyond the verbatim text**
  unless a reviewer asks; it is deliberately the shortest text that carries
  the four facts criterion 2 names.
- **Do not edit `docs/cli/db-prepare-output.md`**, `bin/` help text, or the
  m1 issue drafts — they do not document the container *build*.

## Risks

- **swift-format and `Package.swift`:** `bin/check` lints `Sources Tests
  Plugins`, so the comment is not auto-formatted; keep the 80-column wrap
  by hand (the existing comment is the width reference).
- **CLAUDE.md edit:** one sentence in a project instruction file. Keep it
  to the Workflow bullet and the pointer; a reviewer may prefer it shorter
  — the ADR carries the detail.
- **Generator resource edits trigger the 3-minute generator build** (step
  8); comment-only, but CLAUDE.md's rule is unconditional.
- **The disabled root `ci.yml`:** editing it does not re-enable CI
  (`gh workflow disable` state is per-workflow and sticky — verified in
  earlier M0 work); confirm with `gh workflow list` after merge if in doubt.
- **The line count in step 9 is a race**, not a constant (4 on 5be34cb in
  one run; the issue saw 1). Report whatever it prints; do not loop for a
  "stable" number.
- **Agent-memory files are already dirty in this worktree**; a `git add -A`
  would also pick up nothing else today, but stage by path anyway (the
  repo's rule for memory edits).

## Complexity Assessment

**low — agrees with `complexity:low`.** Every edit is a comment or a
paragraph: one manifest comment, one new ADR whose body is written here,
six one-line pointers, a ledger tick and memory files already edited. No
Swift, no lockfile, no tests change; `bin/check` and the generator build
are the only gates, and both exercise unchanged code. The only effort above
"trivial" is the ADR's accuracy, and its numbers were measured in this
session rather than recalled. Nothing disagrees with the label.

## Amendment 1 — PR #150 review (2026-10-05)

The build round is **committed on this branch** (`04b5559` "Document the
swift-syntax 602.0.0 termination-signal noise"): the `Package.swift`
comment, ADR 0017, the pointer notes in `CLAUDE.md`, `docs/demos/m0.md`,
`docs/perf/inner-loop.md` (evidence bullet), the AppTemplate `Dockerfile`
and both `ci.yml`, the memory correction and the m1 tick all exist, and the
review (`gh pr view 150 --comments`) found criteria 1, 2, 5, 6, 7, 8 met.
**Do not redo them.** This amendment is a delta on that commit: one
Blocking fix, two Should-fixes and one Nit. Everything above stays as the
record of round 1; where this section restates an earlier one, the
amendment wins. In particular the plan's own "6.2.1+" (Understanding, and
the ADR draft's Trigger bullet) is superseded by item 1 — leave the round-1
text as written; the ADR file is what gets fixed. The commit body, PR body
and issue body also say "6.2.1" — the orchestrator fixes those; they are
not in this plan. A new commit, no history rewrite.

### Understanding (delta)

**Blocking.** ADR 0017's Trigger bullet says swiftlang/swift `f735928597`
was "cherry-picked to `release/6.2`, so 6.2.1+". The reviewer and the
orchestrator checked per tag: `gh api repos/swiftlang/swift/compare/
swift-6.2.N-RELEASE...f735928597 --jq .status` is `diverged` for 6.2.1 and
6.2.2 (the tag does not contain the commit) and `behind` for 6.2.3 and
6.2.4 (it does); `lib/AST/PluginRegistry.cpp` has `sendMessage("")` only
from `swift-6.2.3-RELEASE`. The first compiler that sends the frame is
**6.2.3**. The issue body carried the same error and the ADR copied it.
`docs/adr/README.md` forbids editing accepted records, and 0017 is not
merged, so it is edited in this PR. A grep of the ADR, the three planner
memory files, `Package.swift`, `CLAUDE.md`, `docs/demos/m0.md` and
`docs/perf/inner-loop.md` for `6.2.1` finds **only** ADR 0017 line 33 (the
`inner-loop.md:1246` hit is a benchmark figure `6.281`, not a version); the
`Package.swift` comment names no compiler version. One edit.

**Should-fix 1.** Both `ci.yml` notes were placed on the `lint` job
(`.github/workflows/ci.yml:20-21`, `Sources/cumulus/AppTemplate/.github/
workflows/ci.yml:19-20`), which runs `swift format lint` only and never
builds. The note belongs on the jobs whose logs can show the line: root
`test-linux` (line 28) and `generator-linux` (the job after the `cumulus
new` comment block, ~line 101 after this edit); template `test-linux`
(line 27). The root workflow is disabled; the generated one goes live on a
user's first push, so the template placement is the one that matters.

**Should-fix 2.** `docs/perf/inner-loop.md` "## How to reproduce"
(line 1438) documents the `swift:6.2-noble` recipe twice (clone, then
`git archive`) with no pointer; round 1 only annotated the evidence bullet
at line 337. One sentence after the `git archive` block, mirroring
`docs/demos/m0.md`'s committed note.

**Nit.** ADR 0017 "How to verify" says the macOS cache holds the extracted
`Modules/` + `lib/` bundle. It holds the `.zip` and `.json`
(`~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/602.0.0/` →
`swiftlang-6.4.0.34.1-macosx27.0-MacroSupport.zip` + `….json`, verified in
this session); the extracted tree is under the package's `.build/prebuilts/
swift-syntax/<v>/<toolchain>-MacroSupport/` (main checkout: `Modules/`,
`lib/`). Wording only.

### Files to Touch (delta) — exact edits

- `docs/adr/0017-swift-syntax-602-termination-noise.md`
  - line 33: `cherry-picked to \`release/6.2\`, so 6.2.1+, and on 6.4)` →
    `cherry-picked to \`release/6.2\`, so 6.2.3+, and on 6.4)`.
  - lines 101-104, the first "Evidence that a prebuilt is in use" bullet,
    becomes verbatim:

    ```
    - the bundle is populated: `.build/prebuilts/swift-syntax/<version>/
      <toolchain>-MacroSupport*/` with `Modules/` and `lib/` and **no** `.o`
      files inside (on macOS the downloaded `.zip` and its `.json` manifest
      are cached under `~/Library/Caches/org.swift.swiftpm/prebuilts/
      swift-syntax/<version>/`; the extracted tree is always under
      `.build/prebuilts`); and
    ```
  - Nothing else in the ADR changes (the "6.2.4"/"swift-6.2.4-RELEASE"
    mentions are toolchain names, correct as written).
- `.github/workflows/ci.yml` — delete the two comment lines 20-21 from
  `lint`; insert the same two lines, verbatim, directly above
  `    container: swift:6.2-noble` in **`test-linux`** (currently line 31)
  and in **`generator-linux`** (currently line 104 before the deletion):

  ```
      # Linux build logs may show `Internal Error: dataCorrupted … "Corrupted
      # JSON"` from the model-macro plugin; harmless, Cumulus ADR 0017.
  ```
- `Sources/cumulus/AppTemplate/.github/workflows/ci.yml` — delete lines
  19-20 from `lint`; insert the same two lines directly above
  `    container: swift:6.2-noble` in **`test-linux`** (currently line 30).
  `lint` ends up exactly as on `master`.
- `docs/perf/inner-loop.md` — in "## How to reproduce", after the
  `git archive … bin/bench-rebuild` fenced block (ends line 1459) and
  before the paragraph "This archives `HEAD`, so uncommitted edits are not
  benched…", insert a new paragraph:

  ```
  If either container build prints `Internal Error: dataCorrupted …
  "Corrupted JSON"`, that is the swift-syntax 602.0.0 macro plugin reacting
  to the compiler's termination message; it is harmless and the build's
  outputs — and these timings — are unaffected. See
  [ADR 0017](../adr/0017-swift-syntax-602-termination-noise.md).
  ```
  (Mirrors `docs/demos/m0.md`; "either" because the recipe shows the clone
  and the `git archive` forms.) The evidence-bullet note at line 337 stays.
- **Not touched:** `Package.swift` (no compiler version in its comment),
  `CLAUDE.md`, `docs/demos/m0.md`, the AppTemplate `Dockerfile`, the three
  agent-memory files (no "6.2.1" phrasing; verified by grep), `docs/issues/
  m1/README.md`, `Package.resolved`, any Swift source. The plan's own
  "6.2.1+" wording above is left as the round-1 record.

### Order of Operations (re-run)

1. `git fetch origin`; confirm the branch is at `04b5559` on top of
   `origin/master` (5be34cb). No rebase needed unless master moved.
2. ADR 0017: the two edits above. `grep -n "6\.2\.1" docs/adr/0017-*.md`
   → no hits; `grep -rn "6\.2\.1" .claude/agent-memory/issue-planner/` →
   no hits (sanity, expected already clean).
3. Both `ci.yml`: move the comments. Verify with `git diff master -- .github
   Sources/cumulus/AppTemplate/.github`: the `lint` jobs show no change
   against master; the comment pair appears once in the template file and
   twice in the root file, each immediately above a `container:
   swift:6.2-noble` line of a building job. YAML comments are
   indentation-free syntactically, but keep the four-space indent of the
   neighbouring keys.
4. `docs/perf/inner-loop.md`: insert the paragraph. `grep -c "ADR 0017"
   docs/perf/inner-loop.md` → 2 (evidence bullet + reproduce recipe).
5. Criterion-5 recheck: `git diff master --stat` touches only `docs/`,
   `.github/`, `Sources/cumulus/AppTemplate/.github/`,
   `Sources/cumulus/AppTemplate/Dockerfile`, `Package.swift`, `CLAUDE.md`,
   `.claude/agent-memory/`; no `grep -v`/`2>/dev/null`/wrapper around any
   build command is added (comments only).
6. `bin/check` on macOS with Mongo up.
7. `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` — the
   AppTemplate `ci.yml` changed again (CLAUDE.md's generator rule;
   `NewCommandTests.generatedTree` compares the file list, so no test edit
   is expected).
8. Commit (imperative subject, body names M1 and "review round 1 of
   PR #150"); the orchestrator updates the PR body/issue body and the
   "6.2.1" there.

### Test Strategy (re-run)

Unchanged in kind: comments and prose only, nothing compiled changes. Gates
are `bin/check` (lint of `Sources Tests Plugins`, build with tests, tests
with Mongo) and the generator build, both exercising unchanged code; both
passed on `04b5559` (671 tests) and must pass again. Evidence for the PR
body: the `6.2.1` grep (step 2) returning nothing, the `git diff master --
.github …` showing `lint` unchanged (step 3), the `ADR 0017` count of 2 in
`inner-loop.md` (step 4), and the diff stat (step 5). No goldens, no Mongo
suites, no test files change.

### Non-Goals (delta)

- Do not touch ADR 0017 beyond the two edits; in particular do not restate
  the compiler-side history ("6.2.3+") elsewhere in the record or add a
  per-tag table — the Trigger bullet is the one place it is stated.
- Do not re-place the pointer on `lint` "as well"; the job never builds.
- Do not add the note to `test-macos` jobs (the line has not been seen in a
  real macOS build) or to the `bin/bench-rebuild` script's output.
- Do not rewrite the plan's round-1 text to say 6.2.3; this amendment is
  the record of the correction.
- Do not amend the commit `04b5559`; a second commit is what the owner
  asked for.

### Complexity (delta)

Still **low**: four small text edits in three doc/YAML files plus the
ADR, no code, the same two gates.
