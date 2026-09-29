---
name: cumulus-swift-regex-facts
description: Verified Swift Regex behaviour on 6.4 that bites source-scanning tests — default \b is a UAX #29 word boundary (`.` and `:` between letters do not break words), fix with .wordBoundaryKind(.simple); lookbehind is unsupported
metadata:
  type: project
---

Probed 2026-09-29 on Apple Swift 6.4 (`swift dbg.swift`):

- `\b` in a Swift `Regex` (literal `#/…/#` or `try Regex(String)`) is a
  **Unicode UAX #29 word boundary** by default. Under it,
  `"MongoKitten.Document"` and `"x:MongoDatabase"` are single words, so
  `\bDocument\b` / `\bMongoDatabase\b` **do not match** there (`.` is
  MidNumLet, `:` is MidLetter). `"-> Document"`, `"[Document]"`,
  `"Document?"` match fine, which is why the gap hides.
- `regex.wordBoundaryKind(.simple)` restores ASCII/Perl `\b`: all of the
  above match, and `ADocument`/`Documents` still do not.
- Lookbehind is **not supported**: `try Regex("(?<!\\w)x")` throws
  "lookbehind is not currently supported". `(?!…)` lookahead works.

**Why:** the #109 round-1 `driverIdentifier` and `driverImport` regexes
used bare `\b` and silently missed `-> MongoKitten.Document` and `import
struct MongoKitten.Document`; grep -E on the same patterns matched, which
made a shell dry-run a false reassurance.

**How to apply:** every identifier/keyword regex in a scanning test gets
`.wordBoundaryKind(.simple)` with a one-line comment; dry-run regexes with
`swift <file>.swift`, not `grep`. See [[cumulus-policy-scan-tests]].
