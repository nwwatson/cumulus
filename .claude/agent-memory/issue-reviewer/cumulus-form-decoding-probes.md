---
name: cumulus-form-decoding-probes
description: How PR #233 (issue #208, req.form / FormDecoder / body limit / Abort.redirect(to: RoutePath) / Root+Get any overloads) was reviewed — the probe table worth re-running on #211 and M5 multipart, the five mutants and which one no test catches, and the gaps left open (arrays not CRLF-normalized, Decimal, package-in-internal)
metadata:
  type: project
---

PR #233 (issue #208, ADR 0027 d3–5, ADR 0028 d5/d7, 2026-12-04) was clean:
no Blocking, five non-blocking.

**Why:** the forwarding decoder leans on Vapor internals, so the next PRs
that touch it (#211 `RenderedForm.decode`, #218 admin posts with `tag_ids`,
M5 multipart) will reopen the same questions. These are settled or known:

- **Arrays bypass the wrapper.** `Wrapped.unkeyedContainer()` and
  `Keyed.nestedUnkeyedContainer` forward Vapor's container, so
  `tags[]=a%0D%0Ab` keeps its `\r\n`. Graded non-blocking because ADR 0027
  d3 and the `req.form` doc say "flat, no arrays". If a later issue adds an
  array to a Draft, "every string" (ADR 0028 d7) becomes Blocking there.
- **`Decimal` regresses against plain Vapor**: `isScalar` is
  BinaryInteger/BinaryFloatingPoint/Bool/Date, so `Decimal?` goes through
  `superDecoder` and Foundation's keyed init → `missing(field:)`. `URL`
  fails too, but also in plain Vapor.
- **`package static func decode` inside `internal enum FormDecoder`** is
  effectively internal; #211 must widen the enum.
- Plural collection POST is wrapped in `MethodOverride.handler(create:)`
  (`Resources.swift`), so an unreadable body never reaches the action; the
  #208 plan said otherwise.
- Nested structs ARE handled (normalized, blank→nil). A wrong-shaped but
  present field reports `missing`. `d=nan` decodes as NaN. A top-level
  dictionary Draft echoes an input key (outside the contract).

**How to apply:**

- Mutant recipe (scratch copy via `git archive HEAD | tar -x`, cold build
  ~95 s, each mutant ~40 s; write the probe file *before* starting the
  build): limit removed (`max(0, …)` — replacing the `case` with `.collect`
  does not compile, unused `formBody` under warnings-as-errors); limit on
  every method; `case .POST:` only (**passes all tests** — PATCH/PUT
  unpinned); override back to bare `Abort`; `redirectType: .temporary`.
- A "no reason echoes input" test whose assertions live only in `catch` is
  vacuous for any row that decodes; print which rows throw.
- Request-level rows worth probing every time: `;charset=UTF-8` (Turbo's
  fetch sends it), upper-case type, `*/*` (passes, documented), raw
  invalid UTF-8 (U+FFFD, 200), empty and absent body (400 missing).
- Never `tail`/`grep error` an xcbuild failure log without `cut -c1-300`:
  one failed-frontend line is ~15 KB.

Related: [[cumulus-routes-dsl-probes]], [[cumulus-request-scope-probes]],
[[cumulus-controller-bridge-review]], [[cumulus-review-workflow]].
