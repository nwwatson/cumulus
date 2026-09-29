---
name: cumulus-policy-scan-tests
description: How to plan a source-scanning policy test (DriverBoundaryTests pattern) so it survives review — strip comments/strings (keep string delimiters), bound declarations by keyword not line prefix, attribute/access-prefixed imports, derive identifier sets from .build/checkouts, why dump-symbol-graph is an oracle not a gate (and how it sees extensions/conformances), the empty-alternation hazard, whole-file (never per-line) scans for `\s*` patterns, and the Swift Regex \b trap
metadata:
  type: project
---

Policy tests that grep the tree ("no driver type on the public surface",
"no `import X` outside target Y") recur for every boundary rule. The #109
round-1 line scanner (`hasPrefix("public")`, hand-picked identifier list,
top-level files only) lost a review round to nine evasive shapes; the
round-2 scanner lost another to two more plus a false positive. What the
three rounds established:

- **Strip first, but keep string delimiters.** Blank `//`, nested `/* */`
  and string-literal *contents* (incl. multi-line `"""` and raw `#"…"#`)
  to spaces, keeping newlines. Blanking a whole literal leaves
  `public static let name =` ending in `=`, a trailing joiner, which glues
  the next statement on — a false positive that fails legal code (R7,
  round 2). Keeping the delimiters (`= " "`) closes it for every literal
  form; prototype-verified against all earlier mutants.
- **Start at the keyword, not the line.** `\b(public|open)\b(?=\s+(kw|@\w+))`
  anywhere on the line catches `extension X { public func … }` and
  `@discardableResult public`. Bound the declaration at the first `{` at
  paren depth 0, joining lines on trailing/leading tokens (`,` `:` `->`
  `where` `async` `throws` `some` `any` …). Walk `public protocol` bodies
  (all statements), `public enum` bodies (`case` lines) and `public
  extension` bodies (statements without a private/internal/package
  modifier). Blank nested brace regions *including* their braces.
- **Import scans need the modifier prefix.** `^(@testable\s+)?import` is
  narrower than the AC's own grep: `@preconcurrency import`, `public
  import`, `package import`, `@_spi(X) import` all evade it. Use
  `^(?:(?:@\w+(?:\([^)]*\))?|public|package|internal|fileprivate|private)\s+)*import\s+(?:(?:struct|…)\s+)?(Modules)\b`.
- **Known textual gaps a reviewer will find — record them in the ADR up
  front, don't wait to be asked:** extension headers are never consulted
  (`extension Document { public func … }`, `extension Database: Primitive
  {}`), the `.init(` spelling of a constructor evades a `Type(` regex,
  a bare `public` on its own line, a nested `enum` inside a `public
  extension` without its own modifier. The user chose to document these
  rather than add scanner passes (CLAUDE.md directive 4).
- **Derive identifier sets from `.build/checkouts`** (top-level column-0
  public nominals of the linked driver modules, minus the module's own
  public names — `FieldPath`/`Model` collide), `#require`-gated with the
  `CompileFailTests` "has the .build layout moved?" idiom; never skip.
  MongoKitten 7.16.3 + BSON = 157 names after subtraction; Meow is a
  separate unlinked product. **Build the regex after the gate:** an empty
  set makes `\b(Mongo\w*|BSON\w*|)\b`, whose empty alternative matches
  everywhere and turns every declaration into a hit.
- **`swift package dump-symbol-graph`** is the exact oracle but not a
  gate: ~48–54 s on a warm build (recompiles every target), no
  `--target`, writes `.build/out/symbolgraph/`. Reading it:
  `preciseIdentifier` prefixes are length-prefixed mangled module names
  (`s:11MongoKitten`, `s:4BSON`, `s:9MongoCore`, `s:11MongoClient`,
  `s:15MongoKittenCore`). Members added to a foreign type land in
  `Module@ForeignModule.symbols.json` (`Document` is a **BSON** type, so
  `@BSON`, not `@MongoKitten`); conformances are `relationships[]` with
  `kind == "conformsTo"`, not symbols — a fragment-only query misses a
  conformance to a requirement-less protocol. Oracle mutants must
  compile (`extension Database: Primitive {}` does not; `PrimitiveEncodable`
  with `encodePrimitive()` does).
- **Never run a `\s*`-containing regex per line.** A per-line loop makes
  every `\s*` in the pattern unable to cross a newline, so a swift-format
  wrap (`MongoDatabase`⏎`.connect(`) goes green even though the pattern
  "intends" to match it (#109 round 3, lost a round for it). Run such
  regexes over the whole stripped file (`matches(of:)`) and derive the
  line as `source[..<match.range.lowerBound].count(where: { $0 == "\n" }) + 1`
  (the stripper keeps newlines; `count(where:)` verified on 6.2-noble).
  Give each alternative the whitespace it deserves: a member `.x` may
  wrap onto the next line, but a call `(` on the next line is **not a
  call** in Swift (probed 6.4: `let a = Cluster`⏎`(connectingTo: 1)` →
  "expected member name or initializer call after type name"), so keep
  `[ \t]*\(` same-line to avoid a `let c: T`⏎`(a, b) = …` false positive.
  Per-line scans are only right for line-anchored patterns (`^import`).
- **Alias laundering is closed by swiftc, not the scan** (probed 6.4): a
  public decl whose signature uses an internal or package typealias is
  refused ("function cannot be declared public because its result uses an
  internal type").
- swift-syntax in a test target is off the table without an ADR (CLAUDE.md
  pins it to the macro target; `CumulusDataMacrosTests` is macOS-only).
- **Prototype trap:** a scratch copy of the suite (sed the helpers into a
  `swiftc` script) keeps its `#filePath`-derived `packageRoot`, which then
  points at the scratchpad; hard-code the worktree path in the copy or
  every derived set is empty and the harness lies in both directions.

**Why:** a scan that only the implementer's own mutants turn red is graded
"Should Fix" and reopens the ADR wording; the reviewer runs their own
mutant loop (`--skip-build`, non-compiling mutants are fine, then
`git checkout -- Sources Tests`) *and* writes legal code to look for false
positives (set-equality policy tests turn an over-report into a red build).

**How to apply:** plan the mutant table (shape → mutant → expected hit,
plus negative controls that must stay green — include a string constant
next to a driver-typed internal member) *and* a vacuity probe in the
Test Strategy; prototype the rules in the scratchpad against the real tree
before promising them. See [[cumulus-swift-regex-facts]] for the `\b`
trap that silently defeats identifier regexes. Related:
[[cumulus-fixture-and-test-facts]], [[cumulus-adr-transcription-chores]].
