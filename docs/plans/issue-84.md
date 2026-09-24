# Issue #84: cumulus new: flat tree when the checkout lives under /private/tmp

## Understanding

`AppGenerator.generate()` (`Sources/cumulus/AppGenerator.swift:214-218`)
walks the `AppTemplate` resource tree with `FileManager.enumerator(at:)`
and derives each entry's destination-relative path by string-prefix
matching against `root.path`:

```swift
let relative =
    source.path.hasPrefix(root.path + "/")
    ? String(source.path.dropFirst(root.path.count + 1)) : source.lastPathComponent
```

When the two strings disagree only by symlink resolution, the prefix test
fails for every entry and the silent `lastPathComponent` fallback flattens
the whole tree. The issue's diagnosis is correct and I reproduced the
mechanism with scratch probes on Swift 6.4/macOS 26 and in
`swift:6.2-noble` (2026-09-24):

| Probe | macOS (Darwin Foundation) | Linux (swift-corelibs-foundation) |
|---|---|---|
| `enumerator(at: /tmp/x/root)` entries | `/private/tmp/x/root/…` — **realpath-resolved**, for any symlinked *ancestor* (also `/var/folders/…` → `/private/var/…`, and a generic `link → real` dir) | under the **unresolved** root as given (`…/link/root/app`) |
| `URL(/tmp/x).resolvingSymlinksInPath()` | `/tmp/x` — and `/private/tmp/x` → **`/tmp/x`**: it *strips* `/private`, it never adds it | `/tmp/x` (no symlink; `/private` does not exist) |
| `URL(/private/tmp/x).standardizedFileURL` | `/tmp/x` — also strips `/private` | unchanged |
| `realpath(3)` | `/private/tmp/x` on both spellings | `…/real/root` on both spellings |
| `enumerator(at:)` when the root's **leaf** is itself a symlink | **zero entries** | **zero entries** |

Consequences for the plan:

- The flat tree is a **macOS-only** symptom today (Linux's enumerator
  echoes the root spelling back, so `hasPrefix` holds), but the fix must be
  platform-neutral and must not depend on which side the enumerator
  resolves.
- The issue's first fix sketch (`resolvingSymlinksInPath()` on both sides)
  would *work* on macOS only because both sides collapse to the `/tmp`
  form; it is the wrong primitive to name in the code because on Darwin it
  is documented to leave `/tmp`, `/var`, `/etc` unresolved — the comment on
  `AppGenerator.resolvingExistingAncestor` already explains this for the
  `--path` computation and the file already has a `realpath(3)`-backed
  `canonicalPath(_:)`. **Canonicalise both sides with that existing
  `canonicalPath` helper.** `realpath` makes both spellings agree on both
  platforms (table above); both the root and every enumerator entry exist
  on disk, so the "nearest existing ancestor" dance is unnecessary here.
- The requested unit test cannot be an end-to-end `generate()` run on
  Linux (no mismatch reproduces there) and cannot put a symlink at the
  root's leaf (the enumerator yields nothing). It must call the extracted
  relative-path function directly with hand-built URLs — root spelled
  through a symlinked *ancestor*, entry spelled resolved. That reproduces
  the exact Darwin mismatch on both platforms and fails on the current
  code (`hasPrefix` false → `"config"` instead of `"app/config"`).
- The silent fallback goes away. An enumerator rooted at `root` cannot
  yield an entry outside `root`, so a `nil` relative path is a programming
  error worth a typed throw, not a quiet `lastPathComponent`.

Interpretation flagged: the acceptance criterion "with a `/tmp` root and a
`/private/tmp` child path" is satisfied literally by a macOS-gated case
(condition: `/private/tmp` exists), and by a portable sibling using a
symlink the test creates, which is the case that runs in the Linux
container. Both are specified below.

## Milestone

**M0 — Compiler + skeleton** (docs/PRD.md §5, line 183): "`cumulus new
hello` builds and serves a compiled-template page… *Accept: clone →
bin/setup → cumulus dev → …*". `cumulus new` is M0's deliverable (#12);
a generator that flattens the tree from any `/private/*` checkout — which
is where every scratch/consumer probe in this repo lives (the #62 plan had
to work around it by hand-copying the template) — is an M0 defect. The
Prose need is the same one that pulled #12: the port begins with
`cumulus new prose --path <checkout>` and the tree must be the nested
`app/{config,controllers,models,views}` Rails shape. Checklist box:
`docs/issues/m0/README.md` line 142 (`- [ ] #84 — …`, under "Follow-ups
filed during M0") — **tick it**, do not add another.

## ADR Coverage

No new API surface. `AppGenerator` is CLI-internal (`Sources/cumulus`, not
a library product); the new static helper and error case are `internal`.
No ADR needed.

## Files to Touch

- `Sources/cumulus/AppGenerator.swift` — add `static func relativePath(of entry: URL, under root: URL) -> String?` that canonicalises both URLs with the existing private `canonicalPath(_:)` (`realpath(3)`) before the prefix test; add `GeneratorError.templateEntryOutsideRoot(entry: String, root: String)` with a description; replace lines 215-217 in `generate()` with a `guard let relative = Self.relativePath(of: source, under: root) else { throw … }`. Extend the `canonicalPath` doc comment to say it is used by both the `--path` computation and the template walk.
- `Tests/CumulusCLITests/NewCommandTests.swift` — three new `@Test` cases (below) in the existing `@Suite("cumulus new")`; no existing case changes.
- `docs/issues/m0/README.md` — tick line 142.

Nothing else. `New.swift` (prints `created`), `CLI.swift`, the
`AppTemplate` tree and `bin/check` are untouched.

## Order of Operations

1. **Reproduce before touching code** (5 minutes, macOS only — this is
   the only platform where it shows): from the worktree,
   `git archive --format=tar HEAD | (mkdir -p /private/tmp/c84 && tar -x -C /private/tmp/c84)`,
   then `cd /private/tmp/c84 && swift build --product cumulus && .build/debug/cumulus new /private/tmp/c84-app --path /private/tmp/c84`
   and `ls /private/tmp/c84-app` — expect a flat directory (`configure.swift`,
   `routes.swift`, `home.html` … at top level, no `app/`). Delete both
   afterwards. This is the "fails without the fix" evidence for the PR
   body alongside the unit test.
2. **Extract the relative-path computation.** In `AppGenerator`, add:

   ```swift
   /// `entry`'s path relative to `root`, with both canonicalised by
   /// `realpath(3)` first. `FileManager.enumerator(at:)` on Darwin
   /// reports entries symlink-resolved (`/tmp/…` becomes
   /// `/private/tmp/…`) while `Bundle.module` reports the root as
   /// typed, and Linux Foundation does neither — so a plain string
   /// prefix test on the two spellings is false on macOS for every
   /// entry under `/private/*` (#84). `nil` when `entry` is not under
   /// `root` at all, which an enumerator rooted at `root` never produces.
   static func relativePath(of entry: URL, under root: URL) -> String?
   ```

   Body: `let rootPath = canonicalPath(root.path)`,
   `let entryPath = canonicalPath(entry.path)`, prefix test on
   `rootPath + "/"`, `String(entryPath.dropFirst(rootPath.count + 1))`,
   else `nil`. Use `.path` (no trailing slash — verified `URL(…, isDirectory: true).path` drops it) and the existing `canonicalPath`; do
   **not** use `resolvingSymlinksInPath()` or `standardizedFileURL`
   (Understanding table). Verifiable: the file compiles; the three new
   tests in step 4 pass.
3. **Remove the fallback.** Add
   `case templateEntryOutsideRoot(entry: String, root: String)` to
   `GeneratorError` (description:
   `"template entry \(entry) is outside the template root \(root)"`;
   `Equatable` synthesises). In `generate()` replace the ternary with
   `guard let relative = Self.relativePath(of: source, under: root) else { throw GeneratorError.templateEntryOutsideRoot(entry: source.path, root: root.path) }`.
   `created.append(relative)` and the `bin/` permission check stay as
   they are. Verifiable: `swift test --filter NewCommandTests` — the
   existing `generatesTheTree`, `substitutesEveryPlaceholder`,
   `pinsTheGitBranchWithoutPath` still pass (root under `/Users`, no
   symlink; `canonicalPath` is the identity there).
4. **Add the tests** (Test Strategy). Run
   `swift test --filter NewCommandTests` on the fixed code (green), then
   `git stash`-free check that they fail without the fix: temporarily
   revert step 2's body to the old ternary (or `git diff` → apply the test
   hunk alone on a scratch copy via `git archive`) and observe
   `relativizesTemplateEntriesThroughASymlinkedRoot` fail with
   `"config"` — record that in the PR body.
5. **Re-run step 1's reproduction on the fixed binary** — expect
   `app/config/configure.swift` etc. nested. Delete the scratch dirs.
6. **Linux proof.** `git archive --format=tar HEAD | docker run --rm -i -w /tmp swift:6.2-noble bash -c 'mkdir cumulus && tar -x -C cumulus && cd cumulus && swift test --filter NewCommandTests'`
   (`git clone` fails from a linked worktree; `git archive` is the recipe).
   Expect the portable symlink case to run and pass, the `/private/tmp`
   case to report skipped, and `generatesTheTree` green.
7. **swift-format**, `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (required by the AC because the generator changed; ~3 min). Tick line
   142 of `docs/issues/m0/README.md` in the same commit. State all three
   results in the PR body.

## Test Strategy

All Swift Testing, all in `Tests/CumulusCLITests/NewCommandTests.swift`,
`@Suite("cumulus new")`. Build the on-disk shapes with the suite's
existing `withTemporaryDirectory` helper (its base,
`FileManager.default.temporaryDirectory`, is itself under `/private/var`
on macOS — harmless, both sides go through `realpath`).

1. `@Test("relativizes template entries through a symlinked root")`
   `relativizesTemplateEntriesThroughASymlinkedRoot` — **portable, the
   one that runs on Linux and the one that fails without the fix.**
   Create `real/root/app/config/c.swift`, symlink `link → real`
   (`FileManager.createSymbolicLink(at:withDestinationURL:)`). Assert:
   - `relativePath(of: <tmp>/real/root/app/config, under: <tmp>/link/root) == "app/config"`
     (root spelled through the link, entry resolved — exactly Darwin's
     shape);
   - `relativePath(of: <tmp>/link/root/app/config/c.swift, under: <tmp>/real/root) == "app/config/c.swift"`
     (the reverse — a file entry, proving canonicalisation is applied to
     both sides, not just the root);
   - `relativePath(of: <tmp>/real/root/app, under: <tmp>/real/root) == "app"`
     (no symlink anywhere: unchanged behaviour).
   Without the fix the first assertion yields `nil`/`"config"` — the
   current code returns `lastPathComponent`, so make the expectation
   `== "app/config"` and let `nil` fail via `#expect`.
2. `@Test("relativizes a /tmp root against /private/tmp entries", .enabled(if: FileManager.default.fileExists(atPath: "/private/tmp"), "macOS /tmp → /private/tmp symlink only"))`
   `relativizesATmpRootAgainstPrivateTmpEntries` — the AC's literal
   shape. Create `/tmp/cumulus-new-<uuid>/root/app/config` (not via the
   helper — the helper's base is `/var/folders`), `defer` its removal;
   assert `relativePath(of: URL(fileURLWithPath: "/private/tmp/cumulus-new-<uuid>/root/app/config"), under: URL(fileURLWithPath: "/tmp/cumulus-new-<uuid>/root")) == "app/config"`.
   Skips cleanly in the container (reported as skipped, not passed).
3. `@Test("returns nil for an entry outside the template root")`
   `returnsNilForAnEntryOutsideTheTemplateRoot` — `real/root` and
   `real/other` exist; `relativePath(of: <tmp>/real/other, under: <tmp>/real/root) == nil`,
   plus the prefix trap `relativePath(of: <tmp>/real/rootx, under: <tmp>/real/root) == nil`
   (the `+ "/"` in the prefix test is load-bearing). The
   `templateEntryOutsideRoot` throw in `generate()` is **not** tested —
   reaching it needs an enumerator that lies; its existence is covered by
   the `Equatable`/description compile and by `nil` being the only path
   into it.

Existing tests: none change, none are removed. `generatesTheTree`'s
two-way table is untouched (no template file moves). No goldens are
involved (`CumulusTemplatesTests/Goldens/` is the compiler's corpus, not
the CLI's). No Mongo. The generate-then-build case
`generatedAppBuildsAndServesThePage` is the "generator changed" gate and
is run under `CUMULUS_GENERATOR_BUILD=1` per the AC — it exercises
`generate()` through the new guard on a `/Users` root.

## Non-Goals

- **Do not switch the walk to `enumerator(atPath:)`** (which yields
  relative strings and would delete the computation). It would satisfy
  the symptom but leaves nothing unit-testable in the AC's shape, changes
  the `isDirectory` lookup to `fileExists(atPath:isDirectory:)` per entry,
  and is a bigger diff than the two-line fix. If someone wants that
  refactor, file it separately.
- **Do not enumerate from `canonicalPath(root)` as the fix.** It happens
  to work on both platforms today but relies on Darwin's undocumented
  "entries are realpath'd" behaviour instead of making both sides agree
  explicitly; the AC asks for symlink-resolved paths on both sides.
- **Do not touch `relativePath(from:to:)` / `resolvingExistingAncestor`**
  (the `--path` computation, #12/#54). It is correct and separately
  tested (`relativizesPathAgainstTheAppDirectory`); it only shares
  `canonicalPath`.
- **Do not change the printed `create` lines, the sort, or
  `New.swift`.** The relative strings are identical for a non-symlinked
  root, so the CLI output is byte-identical in the normal case.
- **Do not add a `/private`-specific or `#if os(macOS)` branch in source.**
  `realpath` is the platform-neutral answer; platform gating belongs only
  on the one test that needs `/private/tmp` to exist.
- **Do not guard against a symlink at the template root's leaf** (the
  zero-entries hazard in the Understanding table). `Bundle.module`'s
  resource directory is a real directory; if that ever changes it is a
  different bug (`templatesMissing` would be the right signal) — mention
  it in the PR body as an observed fact, no code.
- **Do not add a `NewCommandTests` case that copies `AppTemplate` under
  `/private/tmp` and runs `generate()`.** `templateRoot()` is not
  injectable, so that needs a constructor seam the generator doesn't
  have; the unit test the issue offers as the "simpler and faster" option
  is the one specified here.
- Do not re-enable CI or edit `bin/check`.

## Risks

- **`realpath` on a nonexistent path returns the input** (`canonicalPath`'s
  fallback). In `generate()` both sides exist; in the tests both sides
  are created first. A test that forgets to create the entry gets the
  unresolved spelling back and a false `nil` — the plan's test bodies
  create every path they name.
- **`swift-format` line width.** The `guard let … else { throw … }` with
  two labelled `String` arguments will wrap; run the formatter, don't
  hand-align.
- **`fileExists(atPath: "/private/tmp")` as the `.enabled(if:)`
  condition** is evaluated at test-discovery time — fine for Swift
  Testing (the same `ProcessInfo` idiom gates the nested-build case). It
  is `true` on macOS, `false` in `swift:6.2-noble` (probed).
- **Worktree scratch paths.** The reproduction in step 1 must run from a
  `git archive` copy under `/private/tmp`, not from this worktree under
  `/Users` (where the bug cannot show) — and `swift build` there is a
  cold build (~2–3 min). Budget for it or reuse a scratch copy across
  steps 1 and 5 by rebuilding only `--product cumulus`.
- No migrations, data, or external dependencies.

## Complexity Assessment

**low** — a two-line canonicalisation in one internal function, one
new typed error case, and three small tests; the only non-obvious part
(which canonicaliser, and why the test cannot be end-to-end on Linux) is
settled by the probes recorded above, so the `complexity:low` label is
accurate.

---

## Amendment 1 — review follow-ups (PR #97)

The first build (commit `372a24c`, PR #97) is implemented and reviewed with
no blocking findings. This amendment plans a second build round that
addresses the review's three non-blocking findings and one nit — **exactly
those, nothing else**. Everything above this line stays as the record of
the first build; where this amendment restates a section, the amendment's
version governs for the follow-up round.

### Understanding (amendment)

Verified against the current worktree (2026-09-24):

1. **Wrong gate fact.** `NewCommandTests.swift:165-167` gates
   `relativizesATmpRootAgainstPrivateTmpEntries` on
   `FileManager.default.fileExists(atPath: "/private/tmp")`. The test's
   actual precondition is "`/tmp` *resolves to* `/private/tmp`"; a Linux
   box with a real `/private/tmp` directory would enable the test and fail
   it (`realpath("/private/tmp/…")` would not equal `realpath("/tmp/…")`).
   Probed on this Mac: `realpath("/tmp") == "/private/tmp"`;
   `URL("/tmp").resolvingSymlinksInPath().path == "/tmp"` (strips — unusable,
   as the reviewer notes); `destinationOfSymbolicLink(atPath: "/tmp")`
   returns the *relative* `"private/tmp"` (usable but spelling-fragile).
   The test file already `@testable import cumulus_cli`, and
   `AppGenerator.canonicalPath(_:)` (`AppGenerator.swift:147`) is the
   `realpath(3)` wrapper the production code uses — but it is `private`,
   so the test cannot call it today.
2. **Misleading error on a vanished entry.** `canonicalPath` returns its
   input when `realpath` fails (probed: a nonexistent `/tmp/x` comes back
   as `/tmp/x`). If an enumerated entry is deleted between enumeration and
   `relativePath(of:under:)`, the un-resolved entry no longer shares the
   resolved root's prefix on macOS, and the user sees
   `templateEntryOutsideRoot` for what is really a missing file. Reviewer
   asked for a doc-comment note only, no code change.
3. **PR body is stale.** It says the `swift:6.2-noble` probe was not run;
   the reviewer has since run it (16 pass; the `/private/tmp` case
   skipped, the symlinked-root case passes). This is a PR-record step for
   the orchestrator, not an implementer code step.
4. **Nit.** `AppGenerator.swift:153` says "canonicalised" (UK) in a file
   whose existing doc comments say "canonicalizes"/"Standardizes" (US).
   Only that one occurrence exists in source or tests (grepped
   `canonicalis|relativis|standardis`).

### Milestone (amendment)

Unchanged: **M0**, `cumulus new` (#12), same Prose need. Checklist line
142 of `docs/issues/m0/README.md` is already ticked (`[x] #84`) — do
**not** touch it again.

### ADR Coverage (amendment)

No new API surface. Widening `canonicalPath` from `private` to `internal`
is inside the CLI executable target (not a library product) and only
visible through `@testable import`, exactly like the existing
`relativePath(of:under:)`, `validate(name:)` statics. No ADR.

### Files to Touch (amendment)

- `Sources/cumulus/AppGenerator.swift` — (a) drop `private` from `static func canonicalPath(_:)` so the test can gate on the same `realpath` the code uses; (b) add one sentence to the `templateEntryOutsideRoot` doc comment (lines 37-40) saying it also fires when an entry vanished between enumeration and relativization, because `canonicalPath` falls back to the unresolved input; (c) line 153 "canonicalised" → "canonicalized". No logic changes.
- `Tests/CumulusCLITests/NewCommandTests.swift` — replace the `.enabled(if:)` condition and its message on `relativizesATmpRootAgainstPrivateTmpEntries` (lines 163-168). No other test changes.
- `docs/plans/issue-84.md` — this amendment (already written; nothing more).

Not touched: `docs/issues/m0/README.md` (already ticked), `New.swift`,
`CLI.swift`, `bin/check`, the `AppTemplate` tree, `GeneratorError`'s
cases or descriptions.

### Order of Operations (amendment)

1. **Widen `canonicalPath`.** In `AppGenerator.swift:147` change
   `private static func canonicalPath(_ path: String) -> String` to
   `static func canonicalPath(_ path: String) -> String`. Keep the doc
   comment; append to its last sentence that the test suite also uses it
   to gate the `/private/tmp` case (so the next reader knows why it is not
   `private`). Verifiable: `swift build` is clean under
   `treatAllWarnings(as: .error)` (no unused-visibility warning exists in
   Swift, so this cannot introduce one).
2. **Fix the gate.** In `NewCommandTests.swift:163-168` replace
   ```swift
   .enabled(
       if: FileManager.default.fileExists(atPath: "/private/tmp"),
       "macOS /tmp → /private/tmp symlink only")
   ```
   with
   ```swift
   .enabled(
       if: AppGenerator.canonicalPath("/tmp") == "/private/tmp",
       "only where /tmp resolves to /private/tmp (macOS)")
   ```
   `.enabled(if:)` takes an autoclosure evaluated at run time, so the
   static call is fine. Do **not** use `resolvingSymlinksInPath()`
   (strips `/private` on Darwin) or `destinationOfSymbolicLink` (relative
   spelling `private/tmp`, and would not catch an absolute-target link).
   Do not add a test-local `realpath` helper — step 1 exists so the test
   gates on the *same* canonicalizer the code path uses. Verifiable:
   `swift test --filter NewCommandTests` on macOS still runs the case
   (not skipped) and it passes; the reviewer's Linux run shows it skipped,
   which the new condition preserves (`realpath("/tmp") == "/tmp"` there).
3. **Doc-comment note on the error case.** In `GeneratorError`
   (`AppGenerator.swift:37-41`) extend the `templateEntryOutsideRoot`
   comment with a sentence such as: "Also fires if the entry no longer
   exists by the time it is relativized — `canonicalPath` returns its
   input unresolved when `realpath` fails, so a vanished entry under a
   symlinked root no longer shares the root's resolved prefix." Keep it
   `///`, wrap for swift-format. No code change, no new case, no
   description change. Verifiable: file compiles; `swift format lint`
   clean.
4. **Nit.** `AppGenerator.swift:153` "canonicalised" → "canonicalized".
   That is the only UK spelling in the touched files; do not go hunting
   elsewhere in the repo (the older plan text above deliberately keeps
   its own spelling — it is a record, not source).
5. **swift-format**, then the gate: `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the
   generator target changed, even if only in visibility and comments).
   Both must pass; record both results.
6. **Orchestrator / PR-record step (not implementer code):** update the
   PR #97 body — replace "Not run: the `swift:6.2-noble` container probe"
   with the reviewer's result (16 pass; `/private/tmp` case skipped;
   symlinked-root case passes), and add a line for this follow-up round's
   gate results and the changed `.enabled(if:)` condition. Done via
   `gh pr edit 97 --body …` after the build commit lands on the branch.

### Test Strategy (amendment)

- No new test cases. The one behavioural change is the *condition* on the
  existing `relativizesATmpRootAgainstPrivateTmpEntries`; its body and
  expectation are unchanged.
- Proof the gate is now on the right fact: on this Mac the case still
  **runs and passes** (`swift test --filter NewCommandTests` reports it
  passed, not skipped). On Linux (reviewer's `swift:6.2-noble` run) it
  reports skipped — the new condition is `false` there because `/tmp` is
  a real directory; no re-run of the container is required for this
  round, since `realpath("/tmp")` on a stock noble image is `/tmp` (the
  first build's step 6 already observed `/private/tmp` absent). If the
  implementer does re-run it, use the plan's step-6 `git archive | docker`
  recipe.
- `bin/check` and `CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests` are the AC's gate; the generate-then-build case
  exercises `generate()` unchanged.
- Existing tests: none change, none removed; no goldens (CLI has none);
  no Mongo.

### Non-Goals (amendment)

- Do not change `canonicalPath`'s fallback-on-failure behaviour, make it
  throw, or add a "does the entry still exist" pre-check in
  `relativePath(of:under:)` / `generate()`. The reviewer asked for a
  comment; a race between enumeration and copy is not a supported
  scenario for a build-directory resource.
- Do not add a new `GeneratorError` case (e.g. `templateEntryVanished`).
- Do not add a test-target `realpath` helper or conditional
  `Darwin`/`Glibc` imports to the test file — widening `canonicalPath` is
  the smaller change and keeps one canonicalizer.
- Do not "fix" UK spellings anywhere outside `AppGenerator.swift:153`
  (plan docs, commit messages, older ADRs are records).
- Do not re-tick or edit `docs/issues/m0/README.md`.
- Do not squash or rewrite the existing PR #97 commits; add a follow-up
  commit on the same branch.

### Risks (amendment)

- `.enabled(if:)` conditions are evaluated per test run, so a machine
  where `/tmp` is neither a symlink to `/private/tmp` nor a plain
  directory (e.g. a bind-mount) simply skips the case — that is the
  intended semantics now, not a regression.
- swift-format will re-wrap the extended doc comment; let it.
- Nothing else: no migrations, data, or external dependencies.

### Complexity Assessment (amendment)

**low** — one visibility keyword, one test condition swap, two doc-comment
edits, and a PR-body update; no logic changes and no new tests, with the
gate (`bin/check` + `CUMULUS_GENERATOR_BUILD=1`) as the only cost.
