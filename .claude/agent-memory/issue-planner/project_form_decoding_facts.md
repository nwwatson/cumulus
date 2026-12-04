---
name: cumulus-form-decoding-facts
description: Probed facts for planning anything on req.form / URL-encoded decoding / request body limits / filter redirects (#208, #211 RenderedForm, M5 multipart) — Vapor 4.122.1 URLEncodedFormDecoder behaviours, the in-memory tester never enforces the body limit, ObjectId decodes from hex in any non-BSON decoder, Vapor's errors echo input, and the 30-second in-repo probe recipe
metadata:
  type: project
---

Probed 2026-12-04 (Vapor 4.122.1, BSON 8.2.2, Swift 6.4.2 macOS; **not** on Linux) while planning #208.

- **`app.testing()` (in-memory) never enforces a body limit.** The request arrives `.collected`, so
  `on(body: .collect)` skips `collect(max:)`; a 1.1 MB POST to a default route answered 200. Only
  `app.testing(method: .running(port: 0))` enforces it (100 KB → 413 on default 16 KB; 200 with
  `.collect(maxSize: "1mb")`). Any "limit" test on the in-memory tester is vacuous. Make one running
  tester per test — a second logs "Cannot modify server configuration".
- **Wrapping Vapor's form decoder works** (ADR 0027 d3's "How"): decode an `Envelope<T>` whose
  `init(from:)` hands `T` a forwarding `Decoder`; its keyed container needs only one generic
  `decode<T>` (witnesses all requirements). Blank→nil = override `decodeNil(forKey:)`; synthesized
  `decodeIfPresent` calls it, required `String` does not. `Bool` must go to the base *keyed*
  container (absent ⇒ false lives only there; via single-value it is valueNotFound). Other types can
  go through `base.superDecoder(forKey:)` rewrapped. Compiles clean under warnings-as-errors.
- **Vapor behaviours:** repeated key ⇒ last value wins (`0` then `1` true, `1` then `0` false);
  `on` and a bare flag are true; blank/`maybe` Bool is typeMismatch; no comma/pipe splitting for
  scalar fields; `+` is a space; bad percent in a *value* is typeMismatch at that key, in a *key*
  is `URLEncodedFormError.malformedKey` (non-DecodingError); 200-deep brackets ⇒ `reachedNestingLimit`;
  `title=Hi&title[a]=1` decodes fine. `HTTPMediaType ==` ignores parameters and treats `*` as wildcard.
- **Underlying error text echoes submitted input** (`malformedKey(key:)`, "Cannot initialize X from
  invalid String value …", BSON `InvalidObjectIdString(hex:)`), and Vapor's ErrorMiddleware shows an
  `AbortError.reason` in every environment — never pass those descriptions through.
- **`ObjectId.init(from:)` (BSON `Types/Primitives.swift:175`) falls back to
  `singleValueContainer().decode(String.self)` + `ObjectId.make(from:)` for any non-BSON decoder**, so
  a hex field decodes with no BSON import in CumulusCore; the failure is a non-DecodingError.
  `CumulusFixturesTests` is the existing target that links CumulusCore + CumulusData + VaporTesting.
- **`"\r\n"` is one Swift `Character`.** `contains("\r")` on a CRLF string is false; assert newline
  handling on `utf8`. Foundation `replacingOccurrences(of: "\r\n", with: "\n")` works on macOS.
- **`Abort.redirect(to:)` default is 303** with `Location` and a small JSON body from ErrorMiddleware.
- **Fast probe recipe:** when the worktree has a warm `.build`, a throwaway
  `Tests/CumulusFixturesTests/ZZProbe<N>.swift` + `swift test --filter <SuiteType>` costs ~30 s and
  compiles under the repo's strict settings; delete it and confirm `git status` afterwards. Filter by
  the suite's *type name* — a display name with a space matched nothing and printed nothing.
- `gh issue view <n> --comments` printed nothing in this session; `--json title,body,labels,state,comments` works.

**Why:** each of these decided a test method or a design line in the #208 plan; the body-limit one
would otherwise have produced a test that cannot fail.

**How to apply:** cite for #211 (`FormDecoder` and its `decode` are internal to CumulusCore; #211
decides what access `RenderedForm.decode` needs to reach them), #209/#210,
M5 multipart, and any plan with a request-size or content-type criterion. Related:
[[cumulus-routes-dsl-facts]], [[cumulus-fixture-and-test-facts]], [[re-probe-issue-claims]].
