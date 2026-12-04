---
name: cumulus-signed-cookie-flash-probes
description: How PR #235 (issue #209, ADR 0029 — secrets, signed cookies, SecureToken, flash) was reviewed — stale local master trap, the seven-mutant recipe (all killed), the base64url malleability probe, and the gaps #210/#212 will reopen
metadata:
  type: project
---

PR #235 (issue #209, 2026-12-04) had no Blocking; three Should Fix.

**Why:** #210 (`form_token`, same middleware and `Base64URL`) and #212
(generated session code) build directly on these files, so the same
questions come back.

- **Local `master` can be stale in a worktree.** `git diff master...HEAD`
  showed 80 files; `origin/master...HEAD` showed the real 28. Always compare
  `git merge-base` of both with `gh pr view --json baseRefName` before
  reading a diff stat.
- **`Base64URL.decode` accepts non-canonical text** (Foundation ignores the
  slack bits of the last character): 3 other final MAC characters and 15
  other final characters of a 1-byte value still verified. No forgery, but
  "altered reads as nil" fails literally. If still unfixed, it matters more
  in #210, where a token is compared as text.
- Confirmed by probe, accepted by ADR 0029 / the plan's Risks: HEAD to a
  page deletes the flash; a 5,000-char notice emits a 6.7 KB cookie with no
  log; cookie names are not validated (`"a b;c"` is emitted verbatim).
- `consumeFlash()` runs before the render can throw.
- The SKILL.md update was skipped for a permission block and had no
  follow-up issue or README box at review time.
- prose-swift (GET-only) builds unmodified: copy both repos with
  `git archive` into `<scratch>/ps/{prose-swift,cumulus}` so its
  `../cumulus` path dependency resolves; ~3 min cold.

**How to apply:**

- `swift test --filter` matches type names, not `@Suite` display names:
  `"Signed cookies"` ran nothing. Use `SignedCookiesTests`, and check the
  "N tests in M suites" count.
- Mutant recipe (scratch copy, ~40 s each, one `perl -0pi` per mutant,
  restore from a backup): middleware `.end`; name dropped from the MAC on
  both sides; `consumeFlash()` removed; page reads `request.flash`;
  `secure = false`; boot check disabled (add a false condition — `if false`
  is a warning-as-error); middleware deletes without `flashConsumed`. All
  seven were killed on #235. A `==` MAC comparison cannot be killed by any
  test; grep for it instead.
- Put the probe test file in the scratch copy before the first build.

Related: [[cumulus-request-scope-probes]], [[cumulus-form-decoding-probes]],
[[cumulus-review-workflow]].
