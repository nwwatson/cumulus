---
name: cumulus-controller-bridge-review
description: What was verified on PR #51 (ADR 0006 Controller / render(_:) / Rendered<Page> bridge) and PR #76 (#52 ByteBuffer bridge, first `package` decl) — the AC-vs-ADR "returns a Response" reading, PRD §4.3 drift, and the Vapor body-storage blind spot in response tests
metadata:
  type: project
---

PR #51 (issue #50, ADR 0006) was clean: `render(_:status:)` on a
requirement-free `Controller: Sendable` returns `Rendered<Page>:
AsyncResponseEncodable, Sendable`, which renders inside
`encodeResponse(for:)` with `headers.contentType = .html` (serialises as
`text/html; charset=utf-8`). Edge flipped to CumulusCore → CumulusView.
`RenderedTests` are real (real `Request`, real router, real escaper).

PR #76 (issue #52) was also clean: `encodeResponse` now renders into an
`HTMLBuffer` and copies via `package func withUnsafeBytes` →
`request.byteBufferAllocator.buffer(bytes:)` → `Body(buffer:)`. That is
the first and only `package`-level declaration in `Sources/`; a `public`
byte accessor is the ADR-amendment case. The ByteBuffer follow-up named
in #51's review is therefore closed.

**Why:** things that recur on response-path PRs:

- The issue AC said "`render(_:)` returns a … `Response`"; the ADR decided
  on a deferred `Rendered` value instead. When an AC names a type the ADR
  later reshapes, grade against the ADR's shape and say so explicitly in
  the verdict table — the issue itself pointed at the ADR as the settling
  place, so this is met, not partial.
- **Vapor body storage is unobservable from tests.** `Response.Body.buffer`
  converts a `.string` body on demand, and `.string`, `.count`,
  `description` are storage-agnostic (Vapor 4.122 `Response+Body.swift`).
  So no test can pin "`.buffer` not `.string`"; a "no intermediate String"
  AC is verified by reading `encodeResponse`, and the review should say
  so rather than credit a byte-equality test with fencing it.
- Header-equivalence probe that works: scratch test in `CumulusCoreTests`
  building `Response(status:body:.init(string:))` + `contentType = .html`
  beside the real `encodeResponse` output, compare sorted
  `headers.map{"\(name)=\(value)"}` — both were exactly `content-length`
  + `content-type`. Delete the probe, confirm `git status`.
- `docs/PRD.md` §4.3 still shows `some ResponseEncodable` and
  `try render(...)`; ADR 0006 is `some AsyncResponseEncodable`, non-throwing
  `render`. Judge generated controllers against the ADR, not the PRD sketch.

**How to apply:** on the routes ADR, `Controller` gaining any requirement
needs its own ADR line (ADR 0006 "Decided edges"). When mailers or Turbo
responses want bytes, `withUnsafeBytes` is the door; a second caller should
also fix the "only caller is `Rendered`" comment in `HTMLBuffer.swift`.
Related: [[cumulus-review-workflow]], [[cumulus-view-runtime-probes]],
[[cumulus-generator-probes]].
