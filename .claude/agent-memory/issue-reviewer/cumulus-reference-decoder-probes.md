---
name: cumulus-reference-decoder-probes
description: How PR #270 (issue #242, TestBrowser.decodeReferences byte scan) was reviewed — stale-master diff trap, old-decoder scratch run, scalar-reference fuzz, and the Character-based code that remains in CumulusTesting
metadata:
  type: project
---

PR #270 (issue #242, 2026-12-08): `TestBrowser.decodeReferences` rewritten
from a `Character` walk to a UTF-8 byte scan. No Blocking findings.

**Why:** `RenderedForm` and `TestBrowser` both decode through this one
function, so every form round-trip test in #213/#218 and in generated apps
depends on it.

**How to apply:**

- `git diff master...HEAD` showed 17 files because local `master` was
  behind; `git fetch origin master` and diff against `origin/master` gave
  the PR's real five files. Check the PR's file list first (recurs, see
  [[cumulus-signed-cookie-flash-probes]]).
- Red-first proof without touching the worktree: `git archive HEAD | tar -x`
  into the scratchpad, overwrite the one source file with
  `git show origin/master:<path>`, run the filtered suites there. Cold
  build of the scratch copy is several minutes; start it in the background
  first.
- Fuzz recipe: paste the function body into a scratch `main.swift` inside
  `enum TestBrowser {}`, compare `Array(utf8)` with a decoder written over
  `unicodeScalars`, on random joins of reference fragments, marks (U+0301,
  U+200D, U+FE0F), CR/LF and non-ASCII. 600k inputs, 0 mismatches.
- Compare bytes, never `String ==`, in any test about marks: `==` is
  canonical equivalence.
- A parameterised Swift Testing test counts as one test in the "Test run
  with N tests" line; the count does not show how many arguments ran.
- Still `Character`-based in CumulusTesting after #270, all loud-direction
  and unfiled: `metaToken(in:)` (`range(of:)` for the opening, and
  `firstIndex(of: "\"")` for the closing quote) and the `Set-Cookie`
  parsing in `absorb`. Real tokens are base64url, so none is reachable
  today; raise it only if a non-token value starts going through
  `metaToken`.

Related: [[cumulus-rendered-form-probes]], [[cumulus-form-token-probes]],
[[cumulus-review-workflow]].
