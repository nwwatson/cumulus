# Issue #52: Rendered: render straight into the response ByteBuffer

## Understanding

`Rendered<Page>.encodeResponse(for:)` (ADR 0006) currently does
`page.renderedHTML(context:)` → `Response.Body(string:)`. Tracing that path
through the code as it stands today:

1. `HTMLBuffer` stores `[UInt8]`; `content` is
   `String(decoding: storage, as: UTF8.self)` — a UTF-8 validation pass plus
   a copy of the whole page (`Sources/CumulusView/HTMLBuffer.swift`).
2. Vapor stores `.string(html)` lazily (`Response+Body.swift`), and the
   serializer (`HTTPServerResponseEncoder.swift`, `case .string`) does
   `context.channel.allocator.buffer(string:)` — a second copy of the whole
   page into a `ByteBuffer`.
3. A `.buffer` body, by contrast, is written by the serializer as-is.

So the "one `String` materialization" the issue names is actually
validate + copy + copy; the candidate path is one copy (`[UInt8]` →
`ByteBuffer`). The issue's first acceptance criterion is a **gate**: measure,
and either build or close. This plan takes branch **(a): measured — build**.

### The measurement (done while planning; the implementer re-runs it)

A scratch SwiftPM package compiled the *real* `HTMLBuffer.swift` and
`SafeHTML.swift`, verbatim, with `-c release` (Swift 6 mode) against
`NIOCore` 2.102.0 (the version `Package.resolved` pins), and timed three
things per page size under `ContinuousClock`, five interleaved passes,
~20 MB of output per size:

- **render**: a synthetic page — a `<!DOCTYPE>`/`<head>` shell plus N
  `<p class="…">` chunks each interpolating one escaped, non-ASCII string
  containing all five escape characters (about the static:dynamic ratio of
  a Prose `posts/show` page);
- **String bridge** (current): `buffer.content` then
  `ByteBufferAllocator().buffer(string:)` — exactly what `Rendered` plus
  Vapor's serializer do today;
- **ByteBuffer bridge** (candidate): `buffer.withUnsafeBytes {
  ByteBufferAllocator().buffer(bytes: $0) }`.

Two consecutive runs on the dev Mac (Apple Silicon, Swift 6.4 / Xcode 26):

| page     | render    | String bridge | ByteBuffer bridge | saving                  |
|----------|-----------|---------------|-------------------|-------------------------|
| 4,058 B  | 4.1–4.6 µs | 1.29–1.38 µs | 0.08 µs           | 1.2–1.3 µs = **28–30 %** of render |
| 39,438 B | 40.0 µs   | 12.0 µs       | 0.5 µs            | 11.5–11.6 µs = **29 %** of render |
| 395,038 B| 413–418 µs| 120–122 µs    | 4.5 µs            | 115–118 µs = **28 %** of render |

**Threshold used to decide:** the issue names "a render benchmark" as a
valid yardstick; the bar this plan applies is *the String path costs ≥ 10 %
of the render it follows at a realistic page size (4–40 KiB)*, because below
that the copy is noise inside the render itself and not worth a code path.
Measured: 28–30 %, flat across two orders of magnitude of page size, stable
run to run, and the candidate removes ~96 % of it. The gate is met with
margin, so this is not a judgement call.

**Honesty about absolute cost:** 12 µs per 40 KiB page is invisible next to
one MongoDB round trip (hundreds of µs to ms). Nobody will *see* this in
Prose. It is worth building anyway because (i) the issue's own gate is a
render benchmark and it says yes clearly, (ii) the change is ~15 lines with
no new API surface, and (iii) it retires a doc-comment promise
(`Template.renderedHTML`: "a byte-level bridge … is a follow-up, not yet
built") that would otherwise sit there indefinitely. The implementer records
the table above (their own re-run numbers, with machine + Swift version) as
a comment on #52 — acceptance criterion 1 says "record it in the issue".

### How to re-run the measurement

Scratch package (outside the repo; do not commit it — see Non-Goals):

```
mkdir -p bench52/Sources/bench
cp Sources/CumulusView/HTMLBuffer.swift Sources/CumulusView/SafeHTML.swift bench52/Sources/bench/
```

`bench52/Package.swift`:

```swift
// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "bench",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/apple/swift-nio.git", exact: "2.102.0")],
    targets: [.executableTarget(name: "bench", dependencies: [.product(name: "NIOCore", package: "swift-nio")],
        swiftSettings: [.swiftLanguageMode(.v6)])]
)
```

`bench52/Sources/bench/main.swift`:

```swift
import Foundation
import NIOCore

func render(paragraphs: Int) -> HTMLBuffer {
    var b = HTMLBuffer()
    b.raw("<!DOCTYPE html><html><head><title>")
    b.text("Prose — a post & more")
    b.raw("</title></head><body><main class=\"prose lg:prose-xl mx-auto px-4\">")
    for i in 0..<paragraphs {
        b.raw("<p class=\"leading-relaxed text-gray-800 dark:text-gray-200\">")
        b.text("Paragraph \(i): Ada & Babbage's \"engine\" <computed> naïve café — lorem ipsum dolor sit amet, consectetur.")
        b.raw("</p>\n")
    }
    b.raw("</main></body></html>")
    return b
}

let alloc = ByteBufferAllocator()
let clock = ContinuousClock()
@inline(never) func sink<T>(_ x: T) { withExtendedLifetime(x) {} }

for paragraphs in [20, 200, 2000] {
    let bytes = render(paragraphs: paragraphs).content.utf8.count
    let iters = 20_000_000 / bytes
    var tRender = Duration.zero, tString = Duration.zero, tBytes = Duration.zero
    for _ in 0..<5 {
        var t0 = clock.now
        for _ in 0..<iters { sink(render(paragraphs: paragraphs)) }
        tRender += clock.now - t0
        let buf = render(paragraphs: paragraphs)
        t0 = clock.now
        for _ in 0..<iters { let s = buf.content; sink(alloc.buffer(string: s)) }
        tString += clock.now - t0
        t0 = clock.now
        for _ in 0..<iters { sink(buf.withUnsafeBytes { alloc.buffer(bytes: $0) }) }
        tBytes += clock.now - t0
    }
    let n = Double(iters * 5)
    func us(_ d: Duration) -> Double {
        Double(d.components.attoseconds) / 1e12 / n + Double(d.components.seconds) * 1e6 / n
    }
    print("page \(bytes) B: render \(String(format: "%.2f", us(tRender))) µs | String bridge \(String(format: "%.2f", us(tString))) µs | ByteBuffer bridge \(String(format: "%.2f", us(tBytes))) µs | saving \(String(format: "%.2f", us(tString) - us(tBytes))) µs = \(String(format: "%.1f", (us(tString) - us(tBytes)) / us(tRender) * 100))% of render")
}
```

Once step 1 below has added `withUnsafeBytes` to the real `HTMLBuffer.swift`
the copied file needs no patching (during planning the accessor was appended
to the scratch copy by hand). `cd bench52 && swift build -c release &&
.build/release/bench`, twice.

## Milestone

**M0 — Compiler + skeleton** (PRD §5): `Rendered` is M0's controller/render
bridge (ADR 0006, #50), and this is a follow-up filed from it, listed under
"Follow-ups filed during M0" in `docs/issues/m0/README.md`. The pulling Prose
need is the one every page shares: `posts/show`, `posts/index`, the pages
catch-all — every M1 public page is served through
`Rendered.encodeResponse(for:)`, so this is the single hot path all of Prose
renders through. The issue's own gate ("build only when a render benchmark
shows the String copy matters") is satisfied by the measurement above.

## ADR Coverage

**No new app-developer-facing API.** App code keeps writing
`render(PagesHome(...))`; `Rendered.encodeResponse(for:)` is the only
behaviour that changes, and ADR 0006's response-shape clause ("body is
exactly the bytes `renderedHTML(context:)` would produce for the same
context") remains true and is the thing the tests pin.

The bridge needs one byte accessor on `HTMLBuffer`, which lives in
`CumulusView` and is called from `CumulusCore`. To keep it off the public,
app-facing surface — and so **not** trigger the ADR amendment the issue
warns about — declare it with Swift's **`package`** access level
(SE-0386, Swift 5.9+; the manifest is tools-version 6.2). `CumulusCore`,
`CumulusFixtures` and every test target are in the same package and can
call it; a `cumulus new` app is a separate package and cannot. This is the
first `package`-level declaration in `Sources/` — say so in the doc comment
so the next person does not "fix" it to `public`. `CumulusView` stays
dependency-free: the accessor hands out `UnsafeRawBufferPointer`, not a
`ByteBuffer`; NIO is touched only in `CumulusCore`.

If a reviewer insists the accessor be `public`, that is the ADR-amendment
case the issue names — stop and add an `extends 0002/0006` record via
`/design-api` first. Do not do it silently.

## Files to Touch

- `Sources/CumulusView/HTMLBuffer.swift` — add
  `package func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R`
  forwarding to `storage.withUnsafeBytes(body)`; doc comment names the
  caller (`Rendered`), the reason for `package` access, and that the bytes
  are valid UTF-8 by construction (every append is `StaticString` UTF-8,
  `String.utf8`, or escaped runs thereof). Loosen the `content` doc's "the
  one allocation" phrasing only if it now reads wrong — it still is the one
  allocation *for String callers*.
- `Sources/CumulusView/Template.swift` — `renderedHTML` doc comment: replace
  "`Rendered` (CumulusCore) renders through this same method … a byte-level
  bridge that skips the `String` is a follow-up, not yet built" with the
  truth: `Rendered` renders into an `HTMLBuffer` and copies the bytes into
  the response directly; `renderedHTML` is the `String` convenience and is
  byte-identical to what a response carries (acceptance criterion 3).
- `Sources/CumulusCore/Rendered.swift` — `encodeResponse(for:)` builds
  `var buffer = HTMLBuffer()`, calls `page.render(into: &buffer, context:
  RenderContext())`, then
  `let body = buffer.withUnsafeBytes { request.byteBufferAllocator.buffer(bytes: $0) }`
  and `Response(status: status, body: .init(buffer: body))`. Content-Type
  line unchanged. Doc comment gains one sentence on why the response is a
  `.buffer` body (serializer writes it as-is; `.string` would be re-copied).
- `Tests/CumulusViewTests/HTMLBufferTests.swift` — one new case proving
  `withUnsafeBytes` yields exactly `Array(content.utf8)` for a buffer with
  raw chunks, escaped text, and non-ASCII (see Test Strategy).
- `Tests/CumulusCoreTests/RenderedTests.swift` — one new case pinning the
  response body *bytes* (not `.string`) against `renderedHTML().utf8` for a
  probe body containing escape characters and a multi-byte scalar; existing
  four cases unchanged.
- `docs/issues/m0/README.md` — tick `#52`.
- *(GitHub, not a file)* — comment on #52 with the re-run benchmark table,
  machine, Swift version, and the one-line method; paste the same numbers
  in the PR body with the `bin/check` result.

## Order of Operations

1. **`HTMLBuffer.withUnsafeBytes` (CumulusView).** Add the `package`
   accessor and its doc comment. `swift build --target CumulusView` must
   pass; nothing calls it yet. Verify `package` compiles under the repo's
   settings (it does under tools 6.2 — SwiftPM passes `-package-name`
   automatically).
2. **`HTMLBufferTests` case.** Add the byte-equality test; run
   `swift test --filter HTMLBufferTests`. This proves the accessor before
   any caller depends on it.
3. **`Rendered.encodeResponse(for:)` (CumulusCore).** Switch to render-into-
   buffer + `.init(buffer:)`. Run `swift test --filter RenderedTests` — the
   four existing cases (`encodesTheTemplateAsTextHTML`,
   `bodyIsTheRuntimesEscapedOutput`, `statusIsCarriedFromRender`,
   `aMethodReferenceOnAControllerRegistersAsARoute`) must pass unchanged;
   they already compare against `renderedHTML()`.
4. **`RenderedTests` byte-pin case.** Add it; run the filter again.
5. **`FixtureAppTests`.** `swift test --filter FixtureAppTests` —
   `getRootRendersTheHomePage` pins `response.body.string ==
   PagesHome(note:).renderedHTML()` and the `text/html; charset=utf-8`
   header; both must still hold with no edit to the test.
6. **Doc comments.** `Template.renderedHTML`, `Rendered`, and
   `HTMLBuffer.content` as listed above. Re-read them together: the three
   must tell one consistent story (buffer is bytes; `content` is the String
   view; `Rendered` skips it).
7. **Re-run the benchmark** from the scratch package with the now-real
   accessor; post the table to #52 as a comment.
8. **Tick `#52`** in `docs/issues/m0/README.md`; `swift format lint`,
   `bin/check`; open the PR with the numbers and gate result in the body.

## Test Strategy

Swift Testing throughout; no goldens change (this is the render runtime and
the response bridge, not the template compiler, so
`Tests/CumulusTemplatesTests/Goldens/` and
`Tests/CumulusViewTests/CompiledGoldens/` are untouched — any diff there is
a regression). No Mongo involvement.

- **`@Suite("HTMLBuffer")` / new `@Test func bytesMatchContentUTF8()`** in
  `Tests/CumulusViewTests/HTMLBufferTests.swift`: build a buffer with
  `raw("<p>")`, `text("a<b & \"c\" 'd' naïve — 日本")`, `raw("</p>")`, then
  `#expect(buffer.withUnsafeBytes { Array($0) } == Array(buffer.content.utf8))`
  and `#expect(buffer.withUnsafeBytes { $0.count } == buffer.content.utf8.count)`.
  Proves the accessor exposes the same bytes `content` decodes, including
  multi-byte scalars and escape entities. Same-package test target → no
  `@testable` needed for a `package` member (keep the file's existing import
  style).
- **`@Suite("Rendered")` / new `@Test("body bytes are exactly renderedHTML's UTF-8")`**
  in `Tests/CumulusCoreTests/RenderedTests.swift`: `Probe(body: "a<b naïve
  日本")`, `encodeResponse(for: Request(application: app, on: …))`, then
  `#expect(Array(response.body.buffer!.readableBytesView) ==
  Array(Probe(body: …).renderedHTML().utf8))` and
  `#expect(response.body.count == expected.utf8.count)` (Content-Length
  source for a `.buffer` body is `readableBytes`). This is the acceptance
  criterion "byte-identical output" pinned at the byte level, where the
  existing cases pin it at the `String` level.
- **Existing tests that must not change:** all four current `RenderedTests`
  cases and both `FixtureAppTests` cases. They are the regression fence for
  "byte-identical"; if any of them needs an edit, the implementation is
  wrong, not the test.
- **Not a test:** the benchmark. Per the #14 precedent ("no benchmark
  target, no committed benchmark test — a note in the PR body is the
  deliverable"), the numbers go in the issue comment and PR body.

## Non-Goals

- **No `public` byte accessor, no `bytes: [UInt8]` property, no
  `ByteBuffer`-returning method on `HTMLBuffer`.** `package
  withUnsafeBytes` is the whole bridge. A public one is app-facing API →
  ADR amendment → out of scope here.
- **No NIO import in `CumulusView`.** It stays dependency-free (CLAUDE.md;
  it runs inside the build plugin).
- **No streaming / chunked response, no `BodyStreamWriter`.** Explicitly
  out of scope in the issue; a `Rendered` is one buffer.
- **No `HTMLBuffer.init(capacity:)`, no capacity hint from `Rendered`.** The
  #14 non-goal stands; nothing here measured reservation cost.
- **No change to `renderedHTML`'s signature or behaviour.** It remains the
  `String` convenience for tests and mailers; only its doc comment changes.
- **No committed benchmark package or `bin/` script.** The method is
  reproduced in full in this plan; committing a second `Package.swift`
  under `docs/` is clutter with no owner. If a later issue wants a
  standing render benchmark, that is its own issue (and, per #14, an ADR
  for a benchmark target/dependency).
- **No ADR edit.** ADR 0006's response-shape clause is unchanged and still
  true. Do not add an "implementation note" to it.
- **No `RenderContext` change** — still `RenderContext()`; the growth fence
  is untouched.

## Risks

- **`package` access is new to this repo.** It is standard Swift ≥ 5.9 and
  SwiftPM supplies `-package-name` for every target, but it has not been
  used in `Sources/` before; the Linux probe (`swift:6.2-noble`) should
  compile it too — it will, it is a language feature, not a platform one.
  If swift-format's lint has an opinion on `package` placement, follow it.
- **Unsafe pointer lifetime.** The closure form (`withUnsafeBytes`) is the
  safe shape: the `ByteBuffer` copy completes inside the closure and the
  pointer never escapes. Do not return the pointer or store it.
- **Content-Length.** `.buffer` bodies report `readableBytes`; `.string`
  reported `utf8.count`. Both equal the page byte count, so headers do not
  change — the new `RenderedTests` case asserts `body.count`.
- **`response.body.string` in existing tests** still works for a `.buffer`
  body (`readString(length: readableBytes)`), so the four existing
  `RenderedTests` cases and `FixtureAppTests` do not need touching. Verify
  rather than assume: step 3 runs them before step 4 adds anything.
- **Benchmark noise.** The dev Mac is not a controlled box (see #59 for the
  same caveat on the build bench). The gate margin here (28 % vs a 10 %
  bar, flat across three page sizes) is far wider than plausible noise, and
  the numbers are recorded as "on this machine", not as a spec.

## Complexity Assessment

**low** — `complexity:low` is right. One `package` accessor that forwards to
`Array.withUnsafeBytes`, a four-line change inside `encodeResponse(for:)`,
two small tests, three doc comments, a ledger tick and an issue comment;
no API surface, no ADR, no goldens, no Mongo. The only non-trivial part —
deciding the gate — is done above.
