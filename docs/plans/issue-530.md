# Issue #530: Chore: MultipartRequestTests' nameFree check fails by chance (the stem "ada" is hex)

## Understanding

`Tests/CumulusCoreTests/MultipartRequestTests.swift` has a helper, `logForm`
(lines 19-35), that logs one line per decoded upload. Its last field is
`nameFree=\(!spoolName.contains(stem))`: the spool file's name must not
contain the stem of the client's filename. It exists to show that the
client's filename plays no part in the spool path.

The spool name is 32 random lowercase hex digits
(`Sources/CumulusCore/Forms/MultipartBody.swift`, `createSpoolFile`, lines
428-446). The only fixture filename in the file is `ada.png` (`avatarForm`,
line 144), and `a`, `d`, `a` are all hex digits. So a random name contains
`ada` by chance and the field reads `false`.

Measured while planning (a standalone Swift script running the production
generator expression 200,000 times): 1,397 names contained `ada`, a rate of
0.70 % per name, which matches the issue's 30 × 16⁻³. Four expectations
assert `nameFree=true`, so one run of the suite fails about 2.8 % of the
time.

The issue's line numbers are stale. The four assertions on this branch are:

| Line | Test | Assertion |
|---|---|---|
| 347 | `multipartMethodOverrideStreams` | whole line, `1500000` |
| 620 | `uploadSpoolsFilesNotMemory` | whole line, `3000000` |
| 639 | `uploadTempFilesRemovedAfterError` | whole line, `name=boom` |
| 648 | `uploadTempFilesRemovedAfterError` | `hasSuffix("spooled=true inSpool=true nameFree=true")` |

Four more lines name `ada.png` without asserting `nameFree` (242, 279, 280,
575). They change only because the fixture filename changes.

### The choice: both options, and why

The issue offers a non-hex stem or a check that the spool name is exactly 32
hex digits. This plan does both, because each proves something the other
does not.

- **The non-hex stem is what makes `nameFree` prove its claim.** With the
  stem `ada`, no check on one sample can tell a leaked `ada` from a random
  one. The format check alone would pass a name such as `ada` followed by 29
  random hex digits, which is a leak. With a stem that holds a letter
  outside `0-9a-f`, `contains` reads `true` only if the filename really is
  absent, and a mutant that puts the filename in the path reads `false`
  every time.
- **The 32-hex check is what makes "cannot fail by chance" hold by
  construction.** The stem fix is deterministic only while the spool name is
  hex. Today that is stated in a production doc comment and pinned by no
  test (grepped: no test checks the spool name's format). With the format
  logged and asserted, a later change of the name's alphabet fails a named
  field every run, instead of bringing the chance failure back quietly.

Together: if `hex32=true`, the name holds only `0-9a-f`; the stem
`portrait` holds `p`; so `nameFree` cannot be `false` unless production
puts the filename in the path. Neither field depends on a random draw.

The stem-only fix is the smaller change and meets the acceptance criterion
against today's production code. If a reviewer wants the smaller diff, drop
the `hex32` field (step 2) and keep the rest; nothing else depends on it.

The stem is `portrait`, not the issue's example `avatar-photo`: the form
field is already called `avatar`, and a second "avatar" in each log line
makes the expectations harder to read. Any stem with one non-hex letter
works.

### Relation to the bundle (#556, #557, #531)

Independent. #530 touches one test file that none of the others touch:

| Issue | Test files |
|---|---|
| #530 | `Tests/CumulusCoreTests/MultipartRequestTests.swift` |
| #556 | `Tests/CumulusCoreTests/VariantBuilderTests.swift` |
| #557 | `Tests/CumulusCoreTests/AttachmentBootTests.swift` |
| #531 | `Tests/CumulusCLITests/DevRunnerTests.swift`, `Tests/CumulusCoreTests/VipsTestSupport.swift` |

The only shared file is the ledger, `docs/issues/m5/README.md`, where each
issue ticks its own line (459, 460, 463, 464). The steps can be done in any
order relative to the other three. The change is trivially small: about a
dozen edited lines in one file, no production code.

## Milestone

M5. The need is the Prose port's upload work (avatars, post images: #447,
#448, #449, #450), which landed on the multipart reader this suite covers.
A suite that fails 2.8 % of runs makes `bin/check`, the only merge gate
since CI was disabled, unreliable for every M5 PR.

## ADR Coverage

No new API surface. Test-only; no ADR is read or changed.

## Files to Touch

- `Tests/CumulusCoreTests/MultipartRequestTests.swift` — the fixture
  filename becomes `portrait.png`; `logForm` logs a new `hex32` field; the
  eight expectations that quote the log line follow.
- `docs/issues/m5/README.md` — tick line 459 (`- [ ] #530 — …`) in the same
  PR, per CLAUDE.md's progress rule.

Not touched: `Sources/` (nothing), `Tests/CumulusCoreTests/MultipartTestSupport.swift`,
and the other files that use the name `ada.png`
(`TestBrowserTests.swift`, `AttachmentKeyTests.swift`,
`Tests/CumulusFixturesTests/ProfileUploadRequestTests.swift`,
`Sources/CumulusTesting/TestBrowser.swift`). None of them compares a
filename against a random name.

## Order of Operations

1. **Change the fixture filename.** In `avatarForm` (line 144), `filename:
   "ada.png"` becomes `filename: "portrait.png"`. Extend the function's doc
   comment with the reason, so nobody shortens it back:

   ```swift
   /// A form with a name, a file of `size` bytes of `A` and `extra` parts.
   /// The filename's stem holds letters that are not hex digits: `logForm`
   /// looks for it in the spool name, which is random hex, and a hex stem
   /// such as `ada` turns up there by chance (#530).
   ```

2. **Log the name's format in `logForm`.** After the `stem` line (line 30)
   add:

   ```swift
   let hex32 = spoolName.utf8.count == 32 && spoolName.utf8.allSatisfy("0123456789abcdef".utf8.contains)
   ```

   and put the field between `inSpool` and `nameFree`:

   ```swift
   + " inSpool=\(file.spoolPath.hasPrefix(spool)) hex32=\(hex32) nameFree=\(!spoolName.contains(stem))")
   ```

   The check is lowercase on purpose: `String(_:radix: 16)` writes
   lowercase, and the planning script confirmed the expression accepts all
   200,000 generated names and refuses an uppercase name, a 31-digit name
   and a 32-character name ending in `portrait`. Update `logForm`'s doc
   comment to say the line also records that the spool name is 32 hex
   digits and free of the client's filename.

3. **Update the expectations.** Every `file=ada.png` becomes
   `file=portrait.png` (lines 242, 279, 280, 347, 575, 620, 639). In the
   four that assert the tail (347, 620, 639, 648),
   `inSpool=true nameFree=true` becomes
   `inSpool=true hex32=true nameFree=true`. Lines 242 and 575 use
   `hasPrefix` up to `spooled=true` and lines 279-280 compare a prefix
   table; they take the filename change only. After this step
   `grep -n 'ada\.png' Tests/CumulusCoreTests/MultipartRequestTests.swift`
   prints nothing and `grep -c 'hex32=true nameFree=true'` on the file
   prints 4.

4. **Format.** `swift format --in-place Tests/CumulusCoreTests/MultipartRequestTests.swift`,
   then `swift format lint --strict` on it. Lines 33 and 639 grow past the
   line limit; let the formatter wrap them, do not hand-align.

5. **Verify** as in Test Strategy.

6. **Tick the ledger** line 459 in `docs/issues/m5/README.md`.

## Test Strategy

No new test and no new suite: the change is to the existing Swift Testing
suite `MultipartRequestTests` (`@Suite("Multipart requests")`, 17 tests).
Existing expectations change in eight places. That is not a regression: the
new strings assert everything the old ones did (same byte counts, same
`spooled`, `inSpool`, `nameFree`), plus the name's format, against a
filename for which `nameFree` means something.

All `swift test` runs go through the gate with the bundle's database:

```sh
export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_bundle
GATE=/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh
```

Use `--filter MultipartRequestTests` (the type name, not the display name).

**Why repeated runs are not the proof.** The old failure rate was about
2.8 % per suite run, so 25 clean runs would have passed the unfixed code
about half the time. Determinism is shown by construction (Understanding)
and by the two mutants below. The repeated runs show the edit introduced no
new sensitivity to load.

1. **Repeated runs, one gated slot.** Build once, then loop:

   ```sh
   $GATE 530-loop sh -c 'swift build --build-tests || exit 1
     i=0; while [ $i -lt 25 ]; do
       swift test --skip-build --filter MultipartRequestTests || exit 1
       i=$((i+1)); done; echo "530-loop: 25/25"'
   ```

   Pass: the last line is `530-loop: 25/25`.

2. **Repeated runs under load.** The same loop, 10 iterations, with every
   core busy. Start one `yes > /dev/null &` per core
   (`sysctl -n hw.ncpu`), record each pid, and kill exactly those pids in
   an `EXIT` trap; never `pkill yes`. Three of the suite's tests use a
   running server (`.running(port: 0)`) with 1.1-3 MB bodies, so this is
   the configuration where the failure was first seen. Pass: 10/10.

   Running two `swift test` processes side by side in one worktree was not
   probed (SwiftPM locks `.build`), so the plan uses CPU load instead. The
   bundle's full `bin/check` in step 4 is the second kind of load: the
   suite runs in parallel with every other suite in the process.

3. **Mutants (scratch edits to production, reverted, never committed).**
   Each is one line in `createSpoolFile`
   (`Sources/CumulusCore/Forms/MultipartBody.swift`), followed by one
   filtered run and `git checkout -- Sources/CumulusCore/Forms/MultipartBody.swift`.

   | Mutant | Edit | Expected |
   |---|---|---|
   | filename in the path | `.joined()` becomes `.joined() + (filename ?? "")` | the four assertions fail with `hex32=false nameFree=false`, every run |
   | another alphabet | `radix: 16` becomes `radix: 36` | the four assertions fail with `hex32=false` |

   Run the first mutant three times: it must fail three times. That is the
   evidence that the outcome no longer depends on the draw. Confirm
   `git status --short Sources` is empty afterwards.

4. **The gate.** `$GATE bundle-check bin/check` once for the whole bundle PR
   (shared with #556, #557 and #531), result stated in the PR body. No
   generator changed, so `CUMULUS_GENERATOR_BUILD=1` is not needed. No
   Linux probe is needed for #530: nothing here is platform-specific (the
   hex check is on UTF-8 bytes, the filename is ASCII).

`MultipartRequestTests` does not use MongoDB; the variable is set only
because the bundle's other suites do.

Not run while planning: the worktree has no `.build` and both gate slots
were held by other sessions, so there is no baseline timing for the loop.

## Non-Goals

- No production change. `createSpoolFile` and its doc comment stay as they
  are; do not extract the name generator for testing or make it injectable.
- Do not seed or stub the random generator to make the old check pass.
- Do not rename `ada.png` in other test files or in
  `Sources/CumulusTesting/TestBrowser.swift`; none of them has this check.
- Do not change the form's `name` value (`Ada`, `boom`) or any byte count.
- Do not turn the log-line strings into a shared constant or a struct; the
  literal strings are the pins.
- Do not add a unit test of the spool name's format elsewhere, or a
  case-insensitive or hash-aware leak check. A name derived from a hash of
  the filename is outside what this field has ever claimed to catch.
- Do not touch the other three issues' assertions from this step, and do
  not add retries or `.timeLimit` traits to this suite.

## Risks

- **Line 648** uses `hasSuffix`; it is easy to miss when searching for
  `ada.png` because it does not name the file. Step 3's `grep -c` check
  (expect 4) catches it.
- **Formatter wraps.** Two lines pass the length limit; the lint step fails
  the gate if they are left unwrapped.
- **The bundle shares one PR and one ledger file.** Tick only line 459;
  stage explicit paths so another issue's half-finished edit is not swept
  in.
- **Mutant edits left behind.** Step 3 of Test Strategy edits `Sources/`;
  the `git status --short Sources` check is mandatory.

## Complexity Assessment

low — one test file, about a dozen mechanical line edits and one ledger
tick, with no production code, API or fixture data involved.
