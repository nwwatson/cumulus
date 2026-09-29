---
name: cumulus-policy-scan-tests
description: How to plan a source-scanning policy test (DriverBoundaryTests pattern) so it survives review — strip comments/strings, bound declarations by keyword not line prefix, derive identifier sets from .build/checkouts, why dump-symbol-graph is an oracle not a gate, and the Swift Regex \b trap
metadata:
  type: project
---

Policy tests that grep the tree ("no driver type on the public surface",
"no `import X` outside target Y") recur for every boundary rule. The #109
round-1 line scanner (`hasPrefix("public")`, hand-picked identifier list,
top-level files only) lost a review round to nine evasive shapes; the
round-2 design that caught all of them:

- **Strip first.** Blank `//`, nested `/* */` and all string-literal forms
  (incl. raw `#"…"#`) to spaces, keeping newlines; run every regex on the
  stripped text. A `//`-prefix filter is not comment handling.
- **Start at the keyword, not the line.** `\b(public|open)\b(?=\s+(kw|@\w+))`
  anywhere on the line catches `extension X { public func … }` and
  `@discardableResult public`. Bound the declaration at the first `{` at
  paren depth 0, joining lines on trailing/leading tokens (`,` `:` `->`
  `where` `async` `throws` `some` `any` …). Walk `public protocol` bodies
  (all statements), `public enum` bodies (`case` lines) and `public
  extension` bodies (statements without a private/internal/package
  modifier). Blank nested brace regions *including* their braces.
- **Derive identifier sets from `.build/checkouts`** (top-level column-0
  public nominals of the linked driver modules, minus the module's own
  public names — `FieldPath`/`Model` collide), `#require`-gated with the
  `CompileFailTests` "has the .build layout moved?" idiom; never skip.
  MongoKitten 7.16.3 + BSON = 157 names after subtraction; Meow is a
  separate unlinked product.
- **`swift package dump-symbol-graph`** is the exact oracle but not a
  gate: 54 s on a warm build (recompiles every target), no `--target`,
  writes `.build/out/symbolgraph/`. Reading it: `preciseIdentifier`
  prefixes are length-prefixed mangled module names (`s:11MongoKitten`,
  `s:4BSON`, `s:9MongoCore`, `s:11MongoClient`, `s:15MongoKittenCore`).
- **Alias laundering is closed by swiftc, not the scan** (probed 6.4): a
  public decl whose signature uses an internal or package typealias is
  refused ("function cannot be declared public because its result uses an
  internal type").
- swift-syntax in a test target is off the table without an ADR (CLAUDE.md
  pins it to the macro target; `CumulusDataMacrosTests` is macOS-only).

**Why:** a scan that only the implementer's own mutants turn red is graded
"Should Fix" and reopens the ADR wording; the reviewer runs their own
mutant loop (`--skip-build`, non-compiling mutants are fine, then
`git checkout -- Sources Tests`).

**How to apply:** plan the mutant table (shape → mutant → expected hit,
plus a negative control that must stay green) *and* a vacuity probe in the
Test Strategy; prototype the rules in the scratchpad against the real tree
before promising them. See [[cumulus-swift-regex-facts]] for the `\b`
trap that silently defeats identifier regexes. Related:
[[cumulus-fixture-and-test-facts]], [[cumulus-adr-transcription-chores]].
