---
name: cumulus-response-path-facts
description: Verified facts about the Rendered → Vapor response path (how .string bodies are copied by the serializer, what a ByteBuffer body avoids), the measured cost of the String bridge relative to render, the scratch-package bench method against NIOCore, and that `package` access was unused in Sources/ before #52
metadata:
  type: project
---

Verified 2026-09-23 (vapor 4.122.1, swift-nio 2.102.0, Swift 6.4 / Xcode 26,
Apple Silicon dev Mac) while planning #52.

- **Vapor `.string` bodies are copied twice.** `Response.Body(string:)`
  stores `.string` lazily; `HTTPServerResponseEncoder` (`case .string`)
  then does `channel.allocator.buffer(string:)` at write time. A `.buffer`
  body is written as-is. So `HTMLBuffer.content` → `Body(string:)` costs
  UTF-8 validate + copy + copy; `[UInt8]` → `allocator.buffer(bytes:)` →
  `Body(buffer:)` costs one copy. `response.body.string`, `.count`
  (Content-Length) and `.buffer` all work for either storage, so tests
  pinning `.string` survive the switch.
- **Measured:** the String bridge is ~28–30 % of pure render time, flat
  from 4 KiB to 400 KiB (1.3 / 11.6 / 117 µs), and a ByteBuffer bridge
  removes ~96 % of it. In absolute terms it is invisible next to a Mongo
  round trip — cite this before anyone proposes further response-path
  micro-work.
- **Bench method that works:** a scratch SwiftPM package outside the repo,
  `cp` the real `HTMLBuffer.swift` + `SafeHTML.swift` into it, depend on
  `swift-nio` `exact:` the resolved version (shared cache makes resolve
  fast; NIO builds in ~1–2 min), `-c release`, `ContinuousClock`,
  interleaved passes. Full source is in docs/plans/issue-52.md. `String(format:)`
  needs `import Foundation`. `ByteBufferAllocator.buffer(bytes:)` accepts an
  `UnsafeRawBufferPointer` directly.
- **`package` access level was unused in `Sources/` before #52.** It is the
  right tool for a CumulusView member that only CumulusCore/tests call
  (same package; a `cumulus new` app is a separate package and cannot see
  it) — it keeps a helper off the app-facing surface, so no ADR amendment.
  Verify with `grep -rn "^\s*package " Sources` before claiming it is still
  the only one.
- `Request.byteBufferAllocator` exists (Vapor `Request.swift`); use it
  rather than a fresh `ByteBufferAllocator()` in response encoders.

**Why:** the #14 plan deferred the byte accessor "until the response path
has a caller" and #52 was gated on a measurement; both the trace and the
numbers took a planning session to establish.

**How to apply:** cite for any issue touching `Rendered`, mailer/turbo
response bodies, or a proposed render benchmark. Related:
[[cumulus-view-runtime-contract]], [[cumulus-bench-and-timing-facts]],
[[cumulus-fixture-and-test-facts]].
