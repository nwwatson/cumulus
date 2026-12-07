---
name: cumulus-form-token-probes
description: How PR #240 (issue #210, ADR 0029 d7 / ADR 0032 — StartFormToken, the form-token check, Group(formToken: .skip), TestBrowser) was reviewed — the probe table, the five mutants (all killed), which duplicate carrier wins, and the gaps #211/#212/#213/#218 inherit
metadata:
  type: project
---

PR #240 (issue #210, 2026-12-06) was clean: no Blocking, five non-blocking.

**Why:** #211 (`RenderedForm`), #212 (`cumulus g auth`), #213 (`cumulus
routes`) and #218 (admin posts port) all build on the check and on
`TestBrowser`, so the same questions come back.

- **Measured, unpinned by any test:** two `authenticity_token` fields → the
  last counts; two `X-CSRF-Token` headers → the first counts; two
  `form_token` cookies → the last counts (ADR 0029's sibling-host gap,
  closed by `__Host-` in production). None is a forgery.
- A skipped group's hidden `_method` POST is skipped too (probe: 303), but
  `skipOptsOut` only uses `Resource(create:)`, so no test pins it.
- HEAD on a `StartFormToken` page sets the cookie. A 422 leaves a pending
  flash cookie alone. A JSON body with a valid header passes the check.
- The test-only token page is an `AsyncMiddleware`
  (`Tests/CumulusCoreTests/FormTokenTestSupport.swift`), because four suites
  pin `app.routes.all`. Judged sound: it calls the real filter and
  `Rendered`, and the cookie middleware is at `.beginning`.
- "#218's tests use it" in #210's AC cannot be met in #210; grade it
  deferred, never Blocking.
- ADR 0032's follow-ups (layout `csrfMetaTags` and generated tests in #212,
  `cumulus routes` showing the opt-out in #213, `TestBrowser` in #218, no
  second token reader in #211) were on no issue and had no README box at
  review time. Check them when those issues are reviewed.
- The `Base64URL` malleability noted in [[cumulus-signed-cookie-flash-probes]]
  is fixed: all 126 final-character variants read as nil.

**How to apply:**

- Mutant recipe (scratch copy via `git archive HEAD | tar -x`, cold build
  ~85 s, each mutant ~40 s, filter `'FormToken|TestBrowser|MethodOverride'`,
  47 tests): `route.method == .POST`; `route.listed &&` added to the guard;
  `Rendered` reads `.incoming(...)`; `isValid` returns `headerMatches` only;
  `StartFormToken` re-issues on GET. All five were killed.
- Back up each file with a plain path *before* the first mutant and check
  the `cp` succeeded: a failed backup left mutant 1 in place and made every
  later run, baseline included, look red.
- Controller-derived resource paths are snake-cased from the type name
  (`PC` → `/p_c`): print `app.routes.all` first, or every probe is a 404.
- Constant time cannot be tested; read `FormToken.matches` and confirm
  swift-crypto's `Digest ==` is still `safeCompare`.

Related: [[cumulus-form-decoding-probes]], [[cumulus-routes-dsl-probes]],
[[cumulus-design-adr-review]], [[cumulus-review-workflow]].
