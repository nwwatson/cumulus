---
name: probe-language-claims
description: Any plan sentence of the form "Swift rejects/accepts X" must be verified with a scratch swiftc probe before it is written; includes the verified Swift identifier-head facts (non-ASCII numerics are legal heads) that #7 Amendment 1 got wrong
metadata:
  type: feedback
---

Never assert what Swift's grammar accepts or rejects from reasoning alone
— write the shape to the scratchpad and run `swiftc -typecheck` (and a
tiny `swiftc` program for `Character` predicates) before the sentence
goes in the plan.

**Why:** #7 Amendment 1 (2026-09-16) planned a lexer guard on
`Character.isNumber` and stated Swift rejects non-ASCII digits as
argument-label heads. The round-2 reviewer probed and it was false, so a
shipped diagnostic refused previously-legal templates and needed
Amendment 2 to walk it back. The negative-case rule (verify swiftc
*error* messages in the scratchpad) was already in memory; the positive
direction was the gap.

Verified facts (Swift 6.4, keep unless a toolchain changes them):
- `identifier-head` excludes only ASCII `0`–`9` (and combining-mark
  ranges) among identifier characters. `init(²x:, Ⅻy:, ٣z:, ½w:, １v:,
  𝟙u:, ①t:, ❶s:, 〇r:)` compiles. So "starts with an ASCII digit" is
  `first.isASCII && first.isNumber` on a `Character`; plain `isNumber`
  over-reaches (and `Ⅻ`/`〇` are `isLetter` too).
- `Character.isASCII` is false for multi-scalar graphemes (`1️⃣`, `1́`),
  which swiftc refuses as bad integer literals — Swift-owned residue,
  accepted in #7 Amendment 2 rather than going scalar-level in the
  grapheme-based lexer.
- `TemplateProp.isIdentifier` (`first.isLetter || first == "_"`) is
  therefore over-strict for `@template` labels too; left alone on purpose
  (refuse-only, pre-#7, own goldens) — a maintainer may file it.

**Linux wording is cheap to pin too (2026-09-23):** the `swift:6.2-noble`
image is already pulled on this machine, so after a macOS `swiftc` probe,
`docker run --rm -v <scratch>:/w -w /w swift:6.2-noble bash -c 'swiftc …'`
on the same generated file + stub module takes seconds; a plan that pins a
swiftc message substring should quote both toolchains' output, because
`bin/check`'s Linux probe runs 6.2 while the local toolchain is 6.4.

**How to apply:** when a plan adds or narrows a name/label/spelling
refusal "because Swift…", the plan text must quote the probe input and
the swiftc outcome. When *narrowing* a refusal, keep the message and the
golden unchanged if the message is still true of every remaining trigger
(#7 Amendment 2 precedent). Related: [[cumulus-codegen-contract]],
[[cumulus-diagnostic-layering]].

**Dependency-behaviour claims (added 2026-10-06, PR #152 review):** the
same rule covers "Vapor/routing-kit does X". A probe that only registers
routes proves nothing about the router — Vapor builds its trie lazily at
the first served request — and a plan that "corrects" an accepted ADR's
stated reason on such a probe ships a false claim into code comments, the
PR body and versioned memory. Before contradicting an ADR about a
dependency: read the checkout at the `Package.resolved` revision, cite
file:line, and make the probe exercise the path (serve a request).
