---
name: cumulus-source-scan-policy-probes
description: How to review source-scanning policy tests (PR #145 / issue #109 DriverBoundaryTests pattern) — --skip-build mutant loop with non-compiling mutants, the evasive shapes swift-format lint accepts, and the gaps found in the first driver-boundary scan
metadata:
  type: project
---

PR #145 (issue #109, 2026-09-29) added `Tests/CumulusDataTests/
DriverBoundaryTests.swift`, a pure file-walk policy suite. The pattern
("grep the tree, assert an allowlist") will recur for every boundary rule.

**Mutant loop costs seconds, not minutes.** The suite reads files and
never compiles them, so build once, then for each mutant: edit a source,
`swift test --skip-build --filter DriverBoundaryTests`, `git checkout --
Sources Tests` (+ `rm -rf` any added dir). Mutants do not need to compile.
Sanity-check with the implementer's own probes first (they must go red) so
a green run means "missed", not "did not run".

**`swift format lint` does not close layout blind spots.** The repo's
`.swift-format` has `respectsExistingLineBreaks: true`; lint exits 0 and
`format` leaves unchanged `extension X { public func f() -> Document … }`,
`@discardableResult public func`, and one-line enums. "swift-format never
produces that layout" is true of *formatting*, not of the gate — a
hand-written line survives `bin/check`.

**Evasions the first scan missed (all silent green), for the next
boundary test to pin:** attribute-prefixed `public`/`open` (line does not
start with `public`); `case x(Document)` inside a `public enum` (only
`public protocol` bodies are walked); driver types outside a hand-picked
identifier list (`MongoServerError`, `FindQueryBuilder` — prefer
`\bMongo[A-Za-z]*\b` + `BSON*` + the named few); subdirectories of
`Sources/CumulusData/` (the walk filtered to top-level files with no
vacuity guard for the exclusion); `import struct MongoKitten.Document`
(regex was `import\s+Module`); `MongoDatabase.lazyConnect(` /
`MongoCluster(lazyConnectingTo:` (only `connect(`/`connectingTo` scanned);
a signature wrapped after a balanced `)` onto an `async throws -> T` line
(joiner only follows `->`/`where` continuations).

**Grading rule used:** the AC's "inventoried" criterion is met by the
hand inventory (verify it yourself with a broader `grep -A1 '^\s*public'`
over the module and eyeball every type), so scan gaps are Should Fix, not
Blocking, as long as the ADR describes *what* is pinned rather than the
mechanism — widening the test later keeps the ADR true. Fallback evidence
(archived repo, last release, last commit) re-takes in one unauthenticated
`curl` batch; `gh api` is SAML-blocked on the `mongodb` org.

Related: [[cumulus-review-workflow]], [[cumulus-database-boot-probes]],
[[cumulus-doc-contract-review]].
