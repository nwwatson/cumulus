---
name: cumulus-source-scan-policy-probes
description: How to review source-scanning policy tests (PR #145 / issue #109 DriverBoundaryTests pattern, rounds 1-4) — --skip-build mutant loop with non-compiling mutants, the evasive shapes swift-format lint accepts, whole-file-scan boundary probes, the accepted gaps, and the xctest vacuity-probe recipe
metadata:
  type: project
---

PR #145 (issue #109, 2026-09-29) added `Tests/CumulusDataTests/
DriverBoundaryTests.swift`, a pure file-walk policy suite. The pattern
("grep the tree, assert an allowlist") will recur for every boundary rule.
Round 2 (commit 48aa636) grew it into a ~440-line hand-rolled lexer
(stripper + declaration bounder + body walks + checkout-derived driver
name set); the user chose that over `dump-symbol-graph` on purpose, so
proportionality is commentary, not a finding.

**Mutant loop costs seconds, not minutes.** The suite reads files and
never compiles them, so build once (`swift build --build-tests`), then
for each mutant: edit a source, `swift test --skip-build --filter
DriverBoundaryTests`, `git checkout -- Sources Tests` (+ `rm -rf` any
added dir). Mutants do not need to compile. A zsh script in the
scratchpad with a `run label` helper that greps for `Test run with 4
tests in 1 suite passed` does ~20 mutants in under a minute. Sanity-check
with the implementer's own probes first (they must go red). To see
internal helpers' output (derived name set, bounded declarations), drop a
`ZZScratchProbe.swift` into `Tests/CumulusDataTests` that calls
`DriverBoundaryTests.Scanner()` and prints — delete it afterwards.

**Vacuity probe recipe.** `swift test --skip-build` re-clones a missing
`.build/checkouts/<pkg>` before running, so hide the checkout and run the
bundle directly: `mv .build/checkouts/BSON .build/checkouts/BSON.probe;
xcrun xctest .build/debug/CumulusDataTests.xctest; mv … back`. Swift
Testing suites do run under `xcrun xctest`. macOS has no `timeout(1)` —
wrapping the call in it silently runs nothing (exit 127); use the tool
timeout instead.

**`swift format lint` does not close layout blind spots.** The repo's
`.swift-format` has `respectsExistingLineBreaks: true`; lint exits 0 on
every evasive layout below, so a hand-written line survives `bin/check`.

**Shapes the round-2 scanner still misses (all green, 2026-09-29), to
re-feed any successor boundary test:** access-level / attributed imports
— `@preconcurrency import MongoKitten`, `public import MongoKitten`,
`@_spi(X) import MongoKitten` (regex anchored `^(@testable\s+)?import`;
the AC's literal `grep 'import MongoKitten'` catches these, so the test
is narrower than the grep it replaces); `extension Document { public
func … }` (enclosing extension header never consulted); `extension
Database: Primitive {}` (conformances carry no `public`); `public
extension Q { enum E { case d(Document) } }` (nested body blanked);
`public`⏎`func …` (bounds to `public`); `MongoCluster.init(connectingTo:)`
(connect regex wants `.connect`/`.lazyConnect`/bare `(`).

**False-positive trap:** blanking string literals to spaces leaves
`public static let x =` with a trailing `=` joiner, so the next statement
is glued on — a public string constant above an internal `Document`
member fails the gate. When an implementer says a quirk "only
over-reports", write the mutant: in a set-equality policy test an
over-report is a red build on legal code.

**Round 3 (commit 0fe5528, clean, 2026-09-29):** prefixed imports and
the trailing-`=` false positive are fixed (eight import prefixes red,
string shapes incl. escaped quote / `//` inside a string / nested
literal in interpolation / unterminated literal all green); extension
headers and `.init(connectingTo:)` are ADR 0015 gaps (5)/(6) by the
user's decision — **do not re-raise them**. Remaining gap found: the
connect scan runs per *line*, so `MongoDatabase`⏎`.connect(` (the wrap
swift-format produces for a long chain) is green even though the regex's
`\s*\.\s*` intends to match it — Should Fix, fix by matching over
`strippedSource` and counting newlines for the line number. Also: the
derived driver-name set has generic words (`Out`, `Count`, `Match`,
`Limit`, `Skip`, `Sort`) that a Cumulus generic parameter could collide
with — nit only. Oracle cleanup must also `rm -rf
.build/out/Products/Debug/*/CumulusData.symbolgraphs` (verified path on
arm64) or a stale `CumulusData@BSON.symbols.json` survives.

**Round 4 (commit 9caf500, clean, 2026-09-29):** the wrapped-receiver
gap is closed by scanning `strippedSource` whole-file with
`matches(of:)` and counting `\n` before `match.range.lowerBound`; the
bare-`(` alternative uses `[ \t]*` so it stays same-line (a `(` on the
next line is not a Swift call). 21 mutants in `<scratchpad>/r4-mutants.sh`
shape: wrapped `.connect`/`.lazyConnect`/dot-alone red at the receiver's
line, blank lines and line/block comments between receiver and dot still
red, name-only-in-comment/string green, two hits per file and per line
both reported, mid-file insert at 27 reports 27, other scan root
(`Sources/CumulusTesting`) covered. Only residual: line counting compares
`Character == "\n"`, so CRLF files undercount (pre-existing, no CRLF in
repo, nit-not-fix). Full gate re-run on the prebuilt tree takes ~2 min
with `swift test --skip-build` and is worth doing to verify a PR-body
"bin/check passed" line without the 10-min rebuild. PR #145 is done after
four rounds; the pattern to reuse for the next policy test is the same
`run label` loop plus the boundary probes above.

**Grading rule used both rounds:** the AC's "inventoried" criterion is
met by the hand inventory (verify it yourself with `grep -rn -B1 -A2
'^\s*\(public\|open\)'` over the module and eyeball every driver type),
so scan gaps are Should Fix, not Blocking, as long as the ADR describes
*what* is pinned rather than the mechanism — widening the test later
keeps the ADR true. Fallback evidence (archived repo, last release, last
commit) re-takes in one unauthenticated `curl` batch; `gh api` is
SAML-blocked on the `mongodb` org.

Related: [[cumulus-review-workflow]], [[cumulus-database-boot-probes]],
[[cumulus-doc-contract-review]].
