---
name: cumulus-form-decoding-probes
description: PR #571 (#522 array doc comment) no Blocking, facts below; how PR #233 (issue #208, req.form / FormDecoder / body limit / Abort.redirect(to: RoutePath) / Root+Get any overloads) was reviewed — the probe table worth re-running on #211 and M5 multipart, the five mutants and which one no test catches, and the gaps left open (arrays not CRLF-normalized, Decimal, package-in-internal)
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

**PR #571 (issue #522, 2026-12-17, doc comment only): no Blocking.** The
first bullet above is stale: arrays are now wrapped (`Unkeyed`), CRLF is
normalized in them, and `Decimal` is parsed strictly. Facts read in Vapor
4.122.1, none pinned by a test, to reuse on the next form PR:

- `FormDecoder` leaves Vapor's `arraySeparators` at `[",", "|"]`, so a raw
  `tags[]=a,b` is two elements; `%2C` is one. Browsers, `URLSearchParams`
  and the multipart path always encode it. No issue was filed at review time.
- A bare `tags=a` and an indexed `tags[0]=a` also fill an array.
- Nested keys decode (`links[0][title]` is pinned); "not supported" in the
  doc is a convention from ADR 0027 d3, not a refusal.
- `[UploadedFile]` with `photos[]` file parts decodes to `[]` silently:
  files are matched by the Draft key, top level only.
- A multipart `key[]` text part works by reading (`parseKey` percent-decodes
  before splitting on `[`); no test sends one.

For a comment-only PR the review is a sentence-by-sentence table: decoder
path, pinning row, and whether the row would fail if the sentence were false.

Related: [[cumulus-doc-contract-review]], [[cumulus-routes-dsl-probes]], [[cumulus-request-scope-probes]],
[[cumulus-controller-bridge-review]], [[cumulus-review-workflow]].
