---
name: cumulus-lexer-fragile-areas
description: Where CumulusTemplates' lexer/SwiftSourceScanner is fragile and what counterexamples to try when reviewing it
metadata:
  type: project
---

`SwiftSourceScanner` finds the end of a Swift expression without parsing it,
so a missed brace-hider silently truncates an expression and surfaces much
later as an unreadable Swift error in generated code. Probe these when
reviewing any change to it (all confirmed correct as of PR #33):
raw strings with N hashes, `\#(…)` interpolation, multiline `"""` with lone
quotes, nested `/* /* */ */`, `//` swallowing a closer, trailing closures,
`#selector`-style hashes, `""` adjacent to another quote.

Known unhandled: bare Swift regex literals (`/}/` closes the expression).

**Identifier predicates vs Swift's grammar (PR #46 round 2).** The lexer
uses `Character.isLetter/isNumber` for identifiers; Swift's
`identifier-head` is far more permissive than "not `isNumber`". Verified
with `swiftc -typecheck`: `init(²x:, Ⅻy:)` compiles, and `²`, `Ⅻ`, `٣`,
`½` are all `isNumber == true`. So any "reject if isNumber" guard meant to
mirror Swift over-reaches unless it is `first.isASCII && first.isNumber`.
When a PR adds a name-validity check "because Swift rejects it", probe the
claim with a scratch `swiftc -typecheck` rather than trusting the plan's
statement of Swift's grammar — the #46 amendment plan asserted the wrong
thing about non-ASCII digits.

**Exhaustive head probe (PR #46 round 3) — cheap, do it instead of sampling.**
Enumerate every scalar with `Character.isLetter || isNumber` (~149k), emit
`func fN(<c>x: Int) {}` per scalar in ~4k-line chunks, `swiftc -typecheck`
each; whole run is well under a minute. Result on Swift 6.4: the only
`isNumber` heads swiftc refuses are ASCII `0`–`9`, so `isASCII && isNumber`
is exact for numerics. But `isLetter` is Unicode *Alphabetic*, which
includes 48 `Other_Alphabetic` combining marks (U+0345, U+0363–036F,
U+1DD3–1DF4), U+2E2F, and Apple PUA U+F882–F8D6 — all refused by swiftc.
Combining marks are unreachable as a head (they fuse into the preceding
space grapheme, which stays `isWhitespace`); the rest error at the
template line. The Amendment 2 plan text claims "no isLetter outside
identifier-head" — wrong, though harmless.

**Why:** the plan for issue #2 names literal scanning as "the whole risk" of
the unit, and it is the one place where a wrong answer is silent rather than a
thrown `LexError`.

**How to apply:** when reviewing lexer changes, construct counterexamples and
*run* them rather than reading the switch statement — several of my
hand-traced suspicions turned out to be handled correctly. See
[[cumulus-review-workflow]] for the scratch-test loop.
