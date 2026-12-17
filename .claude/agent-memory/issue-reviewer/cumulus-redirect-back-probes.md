---
name: cumulus-redirect-back-probes
description: Review of PR #555 (#548, ADR 0089 req.back(or:)) — no Blocking; the replica fuzz recipe for request-input URL parsing, what strict URLComponents makes unreachable, and the raw-bracket query fallback
metadata:
  type: project
---

PR #555 (#548, ADR 0089 `req.back(or:)`), reviewed 2026-12-17: no Blocking.

- **Probe recipe.** The function is 20 lines over Foundation only, so a
  standalone `swiftc` replica is enough: 21 templates x ~600 scalars
  (all of U+0000–U+024F plus look-alike slashes/dots), each followed result
  checked against "starts `/`, second byte not `/` or `\`, only RFC 3986
  path/query bytes, well-formed `%XX`". 838 followed, 0 unsafe; output
  byte-identical (md5) on macOS 6.4 and `swift:6.2-noble`. Mount the script
  read-only and copy it inside the container; runs in seconds.
- **Strict parsing makes two guards unreachable.**
  `URLComponents(string:encodingInvalidCharacters: false)` is nil for any raw
  `\`, tab, CR/LF, space or non-ASCII, so the "second char is `\`" check and
  the `bytes[0] == "/"` guard are defence in depth that no test can pin; the
  test row labelled "the path rule" for `/\evil` passes on the parser. Only
  the `//` half of the rule is pinned. Do not ask for a test of the dead half.
- **Safe-but-unhelpful fallback worth a doc line:** browsers send `[ ] |`
  raw in a query (`?tag[]=a` typed as a link), strict parsing refuses them,
  so that page's reader lands on the fallback. Owner approved strict mode in
  the plan; grade as Should Fix on the doc comment only.
- The security property rests on path-only output, not on the host match:
  a forged `Host` is pinned by its own HTTP-level test. Check no framework
  code sets `Referrer-Policy` (none did) — a later `no-referrer` would
  silently turn every call into the fallback.

**Why:** open-redirect reviews invite long speculative lists; the fuzz
answers them in one run on both platforms.
**How to apply:** for any PR parsing a URL from request input, fuzz a
replica on both platforms first, then list which guards the parser mode makes
unreachable before grading test coverage. Related:
[[cumulus-review-workflow]], [[cumulus-signed-cookie-flash-probes]].
