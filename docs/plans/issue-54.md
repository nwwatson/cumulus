# Issue #54: cumulus new: typed errors for bad --path and file destinations, two-way tree test

## Understanding

PR #53 shipped `cumulus new` (#12). Its two reviews left five non-blocking
items that were outside the approved plan; this issue collects them. Read
against master today (`Sources/cumulus/AppGenerator.swift`,
`Sources/cumulus/New.swift`, `Tests/CumulusCLITests/NewCommandTests.swift`),
every item is still open:

1. **`--path` is never checked.** `New.run()` turns the string into
   `URL(fileURLWithPath: path)` and hands it to
   `AppGenerator.relativePath(from:to:)`, whose doc says the target "need
   not exist". So `cumulus new x --path /nowhere` writes a whole app whose
   `Package.swift` points at nothing; the user learns this from SwiftPM's
   path-dependency error at the first `swift build`. Fix: a typed check
   that `<path>/Package.swift` exists, run in `New.run()` before
   `generate()` writes anything.
2. **Destination-is-a-regular-file escapes as `CocoaError`.**
   `AppGenerator.generate()` does `fileExists(atPath:isDirectory:)` and then
   calls `contentsOfDirectory(atPath:)` *before* consulting
   `isDirectory.boolValue`; on a file, Foundation throws first and the
   `guard isDirectory.boolValue, contents.isEmpty` never runs. Fix: branch
   on `isDirectory` first and throw a typed error for the non-directory
   case.
3. **`generatesTheTree` is one-way.** It asserts each entry of the
   hand-kept `generatedTree` list exists; a template file added to
   `Sources/cumulus/AppTemplate/**` without a list entry passes silently,
   which contradicts the list's own comment ("the only single source of
   truth"). Fix: compare the set of *files* `generate()` created with the
   list in both directions.
4. **Three doc nits** — `bin/check` header, generated `README.md`, and the
   ADR 0006 sample comment (settled below).
5. **Unit tests** for the two new error paths, fast and ungated (they must
   not sit behind `CUMULUS_GENERATOR_BUILD=1`).

### Settled interpretations

**ADR 0006's sample comment.** Line 22 of
`docs/adr/0006-controller-and-render-bridge.md` currently reads
`// config/routes.swift — plain Vapor until the M1 routes ADR`. The #12
plan (`docs/plans/issue-12.md`, item 3) put the boot Swift in `app/config/`
and wrote "ADR 0006's `// config/routes.swift` comment becomes
`// app/config/routes.swift`; that is a sample-comment path, not a decided
edge, so no ADR change" — i.e. the *generated file* would carry the new
path, and the ADR would be left alone. The PR #53 reviewer read that as a
promise to touch the ADR. `docs/adr/README.md` is explicit: ADRs are "never
edited after acceptance — superseding decisions get new records", and the
#74 plan already declined to scrub an ADR for the same reason. **Decision:
do not edit ADR 0006.** The comment stays `config/routes.swift`; the
generated `app/config/routes.swift` (whose own doc comment names the Rails
analogue and ADR 0006) is the live source for the real path. The issue's
nit box is satisfied by recording this decision in the PR body and the
closing comment, not by an edit. An `extends` record for a sample-path
comment would be more ceremony than it is worth.

**Relative `--path`.** `URL(fileURLWithPath:)` resolves a relative string
against the process's current directory, and that is the same URL
`relativePath(from:to:)` already uses, so the new check looks for
`Package.swift` under *cwd-resolved* `--path`. That matches what the user
means (`--path ../cumulus` from where they ran the command) and what
SwiftPM would later resolve. The error carries the string *as typed*
(`../nowhere`), matching the issue's sample output, not the absolute form.

**Linux Foundation and `ObjCBool`.** It does not matter.
swift-corelibs-foundation exposes the same
`fileExists(atPath:isDirectory: UnsafeMutablePointer<ObjCBool>?)` signature;
the exact `var isDirectory: ObjCBool = false` / `&isDirectory` /
`.boolValue` pattern is already in `generate()` and in
`substitutesEveryPlaceholder`, and PR #53's `generator-linux` job ran it.
`contentsOfDirectory(atPath:)` on a regular file throws a `CocoaError`
(`.fileReadUnknown`/ENOTDIR-derived) on both platforms, so the bug and the
fix are platform-neutral. No container probe is needed for this issue.

**What "checkout" means.** The check is "a `Package.swift` regular file
exists at `<path>/Package.swift`" — no more. It does not parse the
manifest or confirm `name: "cumulus"` (Non-Goals). That is exactly the
issue's wording, "(Package.swift not found)".

## Milestone

**M0** (docs/PRD.md §5). Pulled by PRD §3: "The Prose port lives in a
separate repo created by `cumulus new prose`, consuming Cumulus via a local
path dependency while both evolve." The Prose port is the first real
`--path` user; a wrong `--path` today produces a broken app that fails at
its first build, and a stray file at the destination produces an
untyped Foundation error. Both are the framework's first impression on the
port. `docs/issues/m0/README.md` already carries the box `#54`.

## ADR Coverage

**No new app-developer-facing API surface.** `cumulus new` keeps its
arguments; only two new `GeneratorError` cases (an internal enum) and an
earlier failure are added. ADR 0006 is consulted only to settle the
sample-comment nit (Understanding) and is not edited. Coverage is
sufficient; `/design-api` is not needed.

## Files to Touch

- `Sources/cumulus/AppGenerator.swift` — add `GeneratorError.cumulusCheckoutMissing(String)` and `GeneratorError.destinationNotDirectory(String)` with descriptions; add `static func validate(cumulusPath: String) throws -> URL` mirroring `validate(name:)`; reorder the existence check in `generate()` so `isDirectory` is consulted before `contentsOfDirectory`.
- `Sources/cumulus/New.swift` — call `AppGenerator.validate(cumulusPath:)` in `run()` before constructing the generator, so a bad `--path` fails before any directory is created.
- `Sources/cumulus/AppTemplate/README.md` — the Setup paragraph mentions the MongoDB check (`mongosh` ping; database-backed tests skip without it) that `bin/setup` performs.
- `bin/check` — header comment: "is covered by the tests in" instead of "also generates the tests in".
- `Tests/CumulusCLITests/NewCommandTests.swift` — make `generatesTheTree` a two-way set comparison over created *files*; add `refusesAMissingCumulusCheckout` (parameterised: nonexistent path, directory without `Package.swift`), `acceptsACumulusCheckout`, `refusesAFileDestination`, and a command-level `failsBeforeGeneratingOnABadPath`; refresh the `generatedTree` doc comment.
- `docs/issues/m0/README.md` — tick the `#54` box in the same PR.

Not touched: `docs/adr/0006-controller-and-render-bridge.md` (decision
above), `Sources/cumulus/AppTemplate/Dockerfile` (issue's out-of-scope
list), `Package.swift`, `.github/workflows/ci.yml`, `CLI.swift`.

## Order of Operations

1. **Error cases** (`AppGenerator.swift`). Add to `GeneratorError`:
   - `case cumulusCheckoutMissing(String)` — description
     `"no Cumulus checkout at \(path) (Package.swift not found)"`, `path`
     being the `--path` string as typed.
   - `case destinationNotDirectory(String)` — description
     `"\(path) exists and is not a directory"`. A separate case rather
     than reusing `destinationNotEmpty`: "already exists and is not empty"
     would be a false message for an empty file (message truth over
     brevity).
   Keep `Equatable` (the tests use `#expect(throws: GeneratorError.x(...))`).
   Verify: `swift build`.
2. **Checkout validation** (`AppGenerator.swift`). Add
   `static func validate(cumulusPath path: String) throws -> URL`: build
   `URL(fileURLWithPath: path)`, check
   `FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path, isDirectory:)`
   is true *and* not a directory, else throw `.cumulusCheckoutMissing(path)`;
   return the URL. Doc comment: Rails analogue `rails new --dev`/`--edge`
   path checks; states that a relative path is resolved against the
   current directory, the same base SwiftPM uses. Verify: unit tests in
   step 5 (write them first if using `/tdd`).
3. **Destination check** (`AppGenerator.generate()`). Reorder to:
   ```
   if fileExists(destination, &isDirectory) {
       guard isDirectory.boolValue else { throw .destinationNotDirectory(destination.path) }
       guard try contentsOfDirectory(destination).isEmpty else { throw .destinationNotEmpty(destination.path) }
   } else { createDirectory(...) }
   ```
   Nothing else in `generate()` changes; the return value (directories +
   files, sorted) is unchanged.
4. **Wire into the command** (`New.swift`). Replace
   `URL(fileURLWithPath: path)` with `try AppGenerator.validate(cumulusPath: path)`.
   Order inside `run()`: `validate(name:)` → `validate(cumulusPath:)` →
   generator init → `generate()`. Both validations precede any write.
   Verify: `swift run cumulus new /tmp/x --path /nowhere` prints
   `Error: no Cumulus checkout at /nowhere (Package.swift not found)` and
   `/tmp/x` does not exist afterwards.
5. **Tests** (`NewCommandTests.swift`) — see Test Strategy. Run
   `swift test --filter CumulusCLITests` (the nested-build case stays
   skipped without the env var).
6. **Two-way tree test.** In `generatesTheTree`, capture `created`, filter
   to entries that are not directories (the same
   `fileExists(atPath:isDirectory:)` filter `substitutesEveryPlaceholder`
   uses), and `#expect(Set(files) == Set(generatedTree))`. For a legible
   failure, also compute `Set(files).symmetricDifference(generatedTree)`
   and include it in the `#expect` comment. Keep the two executable-bit
   assertions. Update the list's doc comment: it is now enforced in both
   directions, so "kept in step by hand" becomes "enforced by
   `generatesTheTree`". Verify the tripwire works by temporarily dropping a
   file into `Sources/cumulus/AppTemplate/` (do not commit it) and seeing
   the test fail, then removing it.
7. **Doc nits.** `bin/check` header line 11–12; generated `README.md`
   Setup paragraph. Both are prose-only.
8. **Checklist + gate.** Tick `#54` in `docs/issues/m0/README.md`. Run
   `bin/check`, then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` (CLAUDE.md requires it whenever the CLI generator
   changes; the generated tree is unchanged, so this is a regression
   guard, not a new proof). State both results in the PR body, and record
   the ADR 0006 decision there.

## Test Strategy

All in `Tests/CumulusCLITests/NewCommandTests.swift`, suite
`@Suite("cumulus new")`, Swift Testing, fast, no Mongo, no env-var gate.
They use the existing `withTemporaryDirectory` helper.

- `refusesAMissingCumulusCheckout` — parameterised over two shapes built
  inside the temp dir: (a) a path that does not exist, (b) an existing
  directory with no `Package.swift`. Expects
  `GeneratorError.cumulusCheckoutMissing(<the string passed>)`. Use the
  absolute temp path as the argument so the expected string is exact.
- `acceptsACumulusCheckout` — temp dir containing an empty `Package.swift`
  file; `validate(cumulusPath:)` returns without throwing and the returned
  URL's `path` equals the input. (Optionally a third arm: `Package.swift`
  present as a *directory* is refused — cheap and pins the "regular file"
  reading.)
- `refusesAFileDestination` — write a regular file at `<tmp>/hello`, build
  an `AppGenerator` with that destination, expect
  `GeneratorError.destinationNotDirectory(destination.path)`. This is the
  case that today escapes as `CocoaError`; the test is red before step 3.
- `failsBeforeGeneratingOnABadPath` — command level:
  `New.parseAsRoot([<tmp>/hello, "--path", <tmp>/nowhere])` then `run()`;
  expect the typed throw *and* `!fileExists(<tmp>/hello)`. This proves
  "before anything is generated". Both arguments are absolute temp paths
  so the test never depends on or changes the process cwd (the suite runs
  in parallel with `Dev` tests).
- `generatesTheTree` (existing, changed) — now a two-way set equality.
  This is a strengthening, not a regression: on master the created file set
  is exactly the 20 listed entries (`.keep` files included; directories
  excluded), so the test stays green with no template change.
- `refusesANonEmptyDestination` (existing) — unchanged and must stay
  green; step 3's reorder keeps the non-empty-directory branch.

No goldens change (no template-compiler work). No Mongo. The gated
`generatedAppBuildsAndServesThePage` is unchanged; run it once per
CLAUDE.md because `Sources/cumulus/` changed.

## Non-Goals

- **Do not edit `docs/adr/0006-controller-and-render-bridge.md`** — ADRs
  are immutable after acceptance (`docs/adr/README.md`); see Understanding.
  Do not open an `extends` record for a comment either.
- **Do not touch the generated `Dockerfile`** (`--show-bin-path` copy,
  `ca-certificates`/`tzdata`, build-context note). The issue records them
  for M1's deployment verification (#27 / draft 04). If the implementer
  wants the `--path`-outside-build-context caveat in the README now,
  that is a one-sentence follow-up, not this PR.
- **Do not validate that the checkout is actually Cumulus** (parse
  `Package.swift`, look for `name: "cumulus"`, check for
  `Plugins/CumulusTemplatePlugin`). Existence of `Package.swift` is the
  acceptance criterion; anything more is speculative.
- **Do not change `generate()`'s return value** (directories are still
  listed and printed `create  app`, as Rails does — the review explicitly
  said not to "fix" this). The two-way test filters on the test side.
- **Do not move the checkout check into `AppGenerator.generate()`** or
  into `CumulusDependency`'s initialiser. `generate()` receives the already
  relativised string and cannot re-resolve it; the command is the right
  layer, and a static `validate` keeps it unit-testable without running
  the command.
- **Do not add `--path` normalisation** (making it absolute, trimming a
  trailing slash, resolving symlinks) beyond what `relativePath` already
  does. The message echoes the string as typed.
- **Do not turn `generatedTree` into a filesystem walk of
  `Sources/cumulus/AppTemplate/`** so the test "maintains itself". The
  hand-written list is the point: a new template file must be a deliberate
  edit in two places.
- **Do not fold in #56** (`waitUntilExit()` on Linux) or any `Dev`
  follow-up, and do not touch `CLI.swift` stubs.
- **Do not add a Linux container probe** for this issue; nothing here is
  case- or platform-sensitive (Understanding).

## Risks

- **The command-level test writes nothing only if the check holds.** If a
  future refactor moves `validate(cumulusPath:)` after `generate()`, the
  test's `!fileExists(<tmp>/hello)` assertion catches it, and the write
  lands in the temp dir, not the repo. Keep both arguments absolute.
- **`fileExists` follows symlinks.** A `--path` that is a symlink to a
  checkout passes (desired); `relativePath` already canonicalises via
  `realpath`. A dangling symlink named `Package.swift` fails the check
  with the right message.
- **Two-way test and `.keep` files.** `app/models/.keep` and `public/.keep`
  are regular files and are in the list; the enumerator (options `[]`)
  does not skip hidden files, so they appear in `created`. Verified by
  reading `generate()`; the test would show the diff immediately if not.
- **`GeneratorError` description wording is user-facing.** ArgumentParser
  prints `Error: <description>`; match the issue's sample text exactly
  for `cumulusCheckoutMissing` so the closing comment can quote it.
- **Nested-build test time (~3 min) is the only cost** in step 8; it is a
  CLAUDE.md requirement, not optional.

## Complexity Assessment

**low** — agreed with the label. Two enum cases, one static validator, one
reordered guard, a `Set` comparison, four small unit tests and three
comment edits; no new API, no ADR, no template or golden change, and no
platform-specific behaviour. The only judgement call (leave ADR 0006 alone)
is settled above.
