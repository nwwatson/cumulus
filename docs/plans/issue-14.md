# Issue #14: Finalize the CumulusView render runtime

## Understanding

`Sources/CumulusView` holds three seed types — `HTMLBuffer`, `SafeHTML`,
`Template`/`RenderContext` — written before the compiler existed. The lexer
(#2) and parser (#3) are merged; codegen (#4) is next in the M0 order and
will emit calls against these types into every generated `.swift` file, and
the golden corpus (`expected.swift`, later `expected.html`) will pin those
calls byte for byte. This issue settles the runtime's shape *before* that
corpus exists so it is never rewritten under it.

Concretely, the issue asks for four things and this plan reads them as:

1. **`HTMLBuffer` appends without repeated intermediate `String`s.** Today
   `text(_:)` builds a whole escaped `String` in `escape(_:)` and then
   appends it — one throwaway allocation per interpolation — and it walks
   the input by `Character` (grapheme segmentation) to find five ASCII
   bytes. Both go.
2. **The interpolation overload set lands here, paired with #5.** #5 is
   blocked on #14 and #4: #5 owns the *codegen* side (what `{ expr }` emits)
   and the golden proof; #14 owns the *runtime* side (the overloads on
   `HTMLBuffer` that codegen's one emitted spelling resolves against). The
   set must satisfy #5's criteria as written — `SafeHTML` raw; every other
   type escaped "via a displayable conformance, so `Int`, `Date`, optionals
   etc. work without ceremony"; `nil` renders nothing — so #5 does not
   reopen this file.
3. **`RenderContext` gains the M0 minimum, which is nothing, plus a growth
   policy.** `docs/issues/m0/README.md` already says it: "M0 needs nothing
   from it, so no ADR yet — the growth-policy criterion in #14 is the
   fence." The issue's own DX sample, `{ context.csrfTokenField }`, is M2
   form-builder surface and is listed under Out of scope. So the
   deliverable is the documented policy on an otherwise empty struct.
4. **Settle the visibility of `raw(String)`.** The M0 expansion note on #5
   and #14: under ADR 0002's "SafeHTML is the only raw path", a public
   `raw(_ html: String)` lets hand-written Swift bypass escaping with a plain
   `String`. The ledger suggests "internal (or `@_spi`)".

### The decisions this plan makes

**1. The static-chunk overload takes `StaticString`, not `String`, and that
is the fence.** Codegen emits template text nodes as Swift string *literals*
(`buffer.raw("<h1>")`, exactly as ADR 0004's generated-Swift example shows).
A `StaticString` parameter accepts precisely that and nothing else: a
runtime `String`, a `Substring`, and an interpolated literal
(`"<p>\(name)</p>"`) all fail to compile with *no exact matches in call to
instance method 'raw'*. Verified against the 6.3 toolchain while planning.
This is a real compile-time guarantee — the only markup that can enter
unescaped is text the developer typed into a source file, or a value of type
`SafeHTML` — and it needs no underscored attribute. It also reads as the ADR
0002 sentence: braces hold values, only `SafeHTML` values render raw, and
everything else on the page is a literal.

Rejected: **`@_spi(CumulusCodegen) public func raw(_: String)`.** It is an
underscored, unofficial attribute; generated code would need an
`@_spi(...) import CumulusView` line that any hand-written file in the app
module can copy, so the fence is one import away from being decorative; and
it keeps the buffer on `String` storage, where a `StaticString` cannot be
appended without an intermediate (see decision 2). Rejected:
**`raw(_: String)` internal.** Generated code lives in the *app's* module,
not `CumulusView`, so internal is simply uncallable.

**2. Storage becomes `[UInt8]`; `content` becomes computed.** This follows
from decision 1 rather than being a separate ambition. `String` has no
public API to append a `StaticString`'s bytes without first materialising a
`String` — which would make the most frequent append (every static chunk)
the one that allocates. A byte array makes it a memcpy
(`html.withUTF8Buffer { storage.append(contentsOf: $0) }`), makes
`SafeHTML` an append of `value.utf8`, and lets `text` escape *directly into
storage* by scanning `string.utf8` for the five ASCII bytes and appending
clean runs between them. Byte-level escaping is correct for UTF-8 by
construction: every escape target is `< 0x80` and every continuation byte
is `>= 0x80`, so no multi-byte scalar is ever split (tested, see below).
`public var content: String { String(decoding: storage, as: UTF8.self) }`
keeps every existing call site and test unchanged; it is the one
allocation, and it happens once, at the end, only for callers that want a
`String`. No byte accessor is added until the response path (M0 #12 or M1
controllers) has a caller for one.

**3. `text(_:)` is the single interpolation entry point, and its overloads
decide escaping.** Codegen (#4/#5) emits exactly `buffer.text(expr)` for
every `{ expr }`; Swift's overload resolution, not the compiler inspecting
the expression, decides what happens (#5 criterion 1). The set:

```swift
public mutating func text(_ value: String)                       // escaped
public mutating func text(_ value: SafeHTML)                     // raw, by type
public mutating func text(_ value: some CustomStringConvertible) // escaped description
public mutating func text<T: CustomStringConvertible>(_ value: T?) // nil → nothing
public mutating func text(_ value: SafeHTML?)                    // nil → nothing
```

Resolution, verified while planning: `String` takes the concrete overload
(no `description` round-trip); `Int`, `Double`, `Bool`, `Substring`,
`Character`, `Date`, `UUID` take the generic; `String?`/`Int?` take the
generic optional; `SafeHTML?` takes its own; and a model struct — `{ post }`
— **does not compile** (*requires that 'Post' conform to
'CustomStringConvertible'*), which is the right outcome: nobody dumps a
whole document into a page by accident. A `String`-backed enum without a
`description` also fails; the developer writes `{ post.status.rawValue }`.
`CustomStringConvertible` *is* the "displayable conformance" #5 asks for —
a stdlib protocol every displayable type already carries. A bespoke
`HTMLDisplayable` protocol was rejected: it would need a conformance
declared per type for zero gain over `description`, and CLAUDE.md prime
directive 2 forbids inventing it before a type needs different behaviour.
`Optional` is deliberately *not* `CustomStringConvertible` in the stdlib
(it is only debug-printable), which is why the two optional overloads
exist and why `Optional(x)` can never leak into a page.

`text(SafeHTML)` and the existing `raw(SafeHTML)` do the same thing.
Both stay: `raw(SafeHTML)` is the hand-written spelling and the literal
reading of ADR 0002's sentence; `text(SafeHTML)` exists so codegen can
emit *one* name. It is documented as exactly that, which is a reason, not
a junk drawer. `SafeHTML` must **not** gain `ExpressibleByStringLiteral`
(a literal must bind to `StaticString`, unambiguously) and must **not** gain
`CustomStringConvertible` (it must never be eligible for the escaping
generic).

Names stay `raw` / `text`: ADR 0004's generated-Swift example uses them,
`.claude/commands/golden.md` names `HTMLBuffer.text`, and #4/#6/#7 will be
written against that example. A more neutral name (`write`) was considered
and rejected as churn for no behavioural gain.

**4. One escaping routine serves text and quoted-attribute contexts.** The
five entities (`& < > " '`) make a value safe as element text and inside a
double- or single-quoted attribute. They do **not** make an *unquoted*
attribute safe (`<a href={ x }>` — space, `=`, and backtick break out), and
today the lexer treats `href={ x }` in an ordinary HTML tag as text +
interpolation + text, so codegen would emit an unquoted attribute. That is a
codegen decision (insert quotes, or reject the shape) and belongs to #5;
this plan flags it in Risks and does not pre-empt it with an attribute
overload nobody has asked for yet.

**5. `RenderContext` stays empty and gets the policy in its doc comment.**
The policy (written into the `///` so it travels with the type):

- A member is added only when a Prose page in the *current* milestone
  cannot render without it; the doc names the milestone that pulled it.
- Members are `let`s, set once by the framework's render entry point and
  read by templates. Anything that must change during a render is a buffer
  concern, not context.
- Anything a template can name — `{ context.x }` — is app-developer-facing
  API and lands through `/design-api` and an ADR first (WORKFLOW.md's ADR
  gate). `csrfTokenField` (M2), flash (M2), and asset paths (M1) are the
  known future candidates; naming them here is the fence, not a promise.
- It carries plain values, never `Vapor.Request` or anything request-typed:
  `CumulusView` must stay renderable with no request in hand (tests,
  mailers, jobs), which is also why it depends on nothing.
- It is one struct. No protocol, no generic parameter, no `any` — if two
  contexts ever seem necessary, the second one is a gap issue.

**6. `Slot` and `Layout` are not added here.** ADR 0004 says CumulusView
gains them, but #6's first acceptance criterion claims them explicitly and
#7 is blocked on #6 for exactly that reason. Their shape is fixed by the
ADR — `@Sendable (inout HTMLBuffer, RenderContext) -> Void` — and nothing
in this plan conflicts with it (an `inout` byte-backed struct passes
through a closure identically). Landing them here would leave #6's
criterion half-done in another PR.

### Interpretations flagged (not blocking)

- The duplicated "Everything is `Sendable`" criterion is one criterion.
- The issue title says "finalize"; this plan reads that as *settle the
  shape codegen depends on*, not *complete CumulusView* — the PRD's
  components, form builders, helpers and Turbo builders are M1–M4.
- "A benchmark note in the PR" is a paragraph of measured numbers in the
  PR body, not a benchmark target or a benchmarking dependency (which
  would need an ADR).

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). `docs/issues/m0/README.md`
orders the work #9 → #2 → #3 → **#14** → #4 → #5 → …, and #4 and #5 both
list #14 under Blocked By.

**The Prose need that pulls it.** M0's acceptance page is the ADR 0004
pair pinned at `Tests/CumulusTemplatesTests/Goldens/layout-basic/` — the
descendant of `prose-rails/app/views/layouts/application.html.erb`'s bare
`yield` and `posts/show.html.erb`'s escaped `@post.title`. Every byte of
that page passes through `HTMLBuffer.raw` or `HTMLBuffer.text`, and the
`expected.swift` golden #4 will bless is a transcript of calls into this
API. Settling it now is what makes that golden, and the dozens that follow
it, stable.

## ADR Coverage

**No new app-developer-facing API surface; no `/design-api` run is
required.** Point by point, because the runtime sits on the XSS boundary:

- The `{ expr }` escaping policy — always escaped, raw only through the
  `SafeHTML` type, templates have no `raw()` — is **ADR 0002**, verbatim.
  Every overload in decision 3 is an implementation of that sentence, and
  the `StaticString` fence *narrows* what was previously possible (a public
  `raw(String)`); it grants nothing new.
- The render signature `render(into: inout HTMLBuffer, context:
  RenderContext)` and buffer-passing at every layer are **ADR 0004**. The
  signature does not change.
- `SafeHTML(trusted:)` is existing, ADR 0002-named surface; it gains
  documentation only.
- Which types are interpolatable (`Int`, `Date`, optionals; `nil` renders
  nothing; a model struct does not compile) is a refinement inside ADR
  0002's "`{ expr }` interpolates with HTML escaping always on", matching
  the ERB analogue (`<%= 3 %>`, `<%= nil %>` → empty) and #5's acceptance
  criteria as filed. It introduces no syntax, no type an app developer
  names, and no dependency. It is recorded in the `///` docs and in one
  line of the conventions skill. If the maintainer regards the
  interpolatable-type set as ADR-level, it is a short ADR, not a redesign —
  but this plan's verdict is that it is covered.
- `RenderContext` gains **no members**. The issue's `{ context.csrfTokenField }`
  sample is *not* implemented; it is M2 surface and would need an ADR when
  its milestone expands. The growth policy says so in the type's own docs.
- `HTMLBuffer`'s method set is a codegen contract and a hand-written-component
  contract, not something an `.html` template author sees. No ADR names
  method-level API, and none is needed.

## Files to Touch

- `Sources/CumulusView/HTMLBuffer.swift` — rewrite the body: private
  `[UInt8]` storage with a documented default reservation, computed
  `content`, `raw(_: StaticString)` replacing `raw(_: String)`,
  `raw(_: SafeHTML)` kept, the five `text` overloads, byte-level escaping
  into storage, `escape(_:) -> String` kept and reimplemented on the same
  routine; `///` docs naming `ActionView::OutputBuffer` /
  `ERB::Util.html_escape` and the type-not-flag divergence.
- `Sources/CumulusView/SafeHTML.swift` — docs only: `ActiveSupport::SafeBuffer`
  / `html_safe` analogue, the divergence (a type, not a launderable flag),
  and an explicit note that it must never conform to
  `ExpressibleByStringLiteral` or `CustomStringConvertible`, with why.
- `Sources/CumulusView/RenderContext.swift` — **new**; `RenderContext` moves
  here out of `Template.swift`, unchanged in shape (`public init()`, no
  members), carrying the growth policy from Understanding §5 as its doc
  comment, plus the `ActionView::Base` view-context analogue and the
  explicit-value divergence the issue names.
- `Sources/CumulusView/Template.swift` — `RenderContext` removed (moved);
  `Template` and `renderedHTML(context:)` keep their signatures; docs name
  the compiled-ERB-method / ViewComponent analogue and ADR 0004.
- `Tests/CumulusViewTests/HTMLBufferTests.swift` — extend: keep the three
  existing cases byte-identical; add the escaping and interpolation suites
  from Test Strategy.
- `Tests/CumulusViewTests/TemplateTests.swift` — **new**: `Template` /
  `RenderContext` behaviour and the `Sendable` proof.
- `.claude/skills/cumulus-conventions/SKILL.md` — one line under the
  template rules: what `{ }` accepts (`String`, `SafeHTML`, anything
  `CustomStringConvertible`, optionals of those; `nil` renders nothing; a
  model or raw-value enum must be spelled out).
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` — one
  comment line: the `.html` stage "Awaits #14" becomes "Awaits #10" (the
  comment already says it needs the build plugin; after this PR the #14
  reference would be stale). No code change.

**Not touched:** `Package.swift` (no target, no dependency — CumulusView
still imports nothing), `Sources/CumulusTemplates/**` (no lexer/parser
change), every file under `Tests/CumulusTemplatesTests/Goldens/` and
`GoldenHarnessFixtures/` (no golden format exists for this stage yet),
`Sources/CumulusMail/Mail.swift` (its `html: String` is a finished
document, not a buffer), `docs/adr/` (nothing to add).

## Order of Operations

Each step ends with `swift build && swift test` green and `swift format
lint --strict --recursive Sources Tests Plugins` clean.

1. **Storage and the fence.** Switch `HTMLBuffer` to private `[UInt8]`
   storage, make `content` computed, replace `raw(_: String)` with
   `raw(_: StaticString)`, keep `raw(_: SafeHTML)`. The three existing
   tests must pass unchanged — their `buffer.raw("<h1>")` literals now bind
   to `StaticString`. Verify the fence with a scratch file (not committed):
   `buffer.raw(String("x"))` and `buffer.raw("\(name)")` must both fail to
   compile.
2. **Escaping into storage.** Replace the `Character` walk with a
   `string.utf8` run scanner appending directly to storage (prefer
   `withContiguousStorageIfAvailable` on the UTF-8 view with a plain
   iteration fallback for bridged strings). Reimplement
   `escape(_:) -> String` on the same routine. Land the escaping suite:
   the existing five-character case, plus multi-byte and combining
   sequences straddling escape bytes.
3. **The overload set.** Add `text(SafeHTML)`, `text(some
   CustomStringConvertible)`, `text<T: CustomStringConvertible>(T?)`,
   `text(SafeHTML?)`. Land the interpolation suite: one case per overload
   asserting which path was taken by its output. Verify with a scratch
   file that `text(Post())` for a non-`CustomStringConvertible` struct is
   a compile error, and note the error text in the PR.
4. **`RenderContext` and `Template` docs.** Move `RenderContext` to its
   own file with the growth policy; document `Template` and
   `renderedHTML`. Land `TemplateTests`.
5. **Doc sweep and the two one-liners.** Every `public` symbol in
   `Sources/CumulusView` has a `///` naming its Rails analogue; the
   conventions-skill line; the `GoldenStage` comment.
6. **Benchmark note.** With a throwaway `@Test` (or script) that is *not*
   committed: build a synthetic page of ~2,000 static chunks interleaved
   with ~2,000 `String` interpolations containing `&` and non-ASCII, render
   it 1,000 times under `ContinuousClock` in `-c release`, once on
   `master`'s `HTMLBuffer` and once on this branch. Put total and
   per-render numbers, the shape measured, and the machine in the PR body.
   Use the result to pick the documented default reservation (keep it a
   single constant; 4 KiB is the starting guess).
7. **`/preflight`**, then open the draft PR naming M0.

## Test Strategy

Swift Testing only; `@testable import CumulusView`; no Mongo, no goldens
(the golden `.html` stage cannot run until #10 builds and executes
generated Swift — `GoldenStage.swift` says so — and `CumulusTemplatesTests`
does not and must not link `CumulusView`). Everything here is a unit test
against the real buffer.

**`Tests/CumulusViewTests/HTMLBufferTests.swift`**

- `@Suite("HTMLBuffer")` — existing three cases unchanged (their expected
  strings are the contract that `content` did not change meaning); add
  `staticChunksAppendVerbatim` (a literal with `<`, `&`, quotes, a newline,
  and a non-ASCII character comes through byte-identical) and
  `interleavedRawAndTextPreserveOrder`.
- `@Suite("HTMLBuffer escaping")` — table-driven `@Test(arguments:)` over
  `(input, expected)` rows: each of the five characters alone; all five in
  one string; a string with none (fast path); empty string; `é`, an emoji,
  a combining sequence (`e\u{301}`), and a CJK string each immediately
  before and after an `&` — proving the byte scanner never splits a scalar;
  a long (~1 MB) input with periodic escapes, proving reservation growth
  is correct. Plus `escapeFunctionMatchesTextOverload` asserting
  `HTMLBuffer.escape(s) == buffer-after-text(s).content` for every row.
- `@Suite("HTMLBuffer interpolation")` — one case per overload, each
  asserting the rendered bytes: `String` escaped; `SafeHTML` raw and
  identical to `raw(SafeHTML)`; `Int`, `Double`, `Bool`, `Substring`,
  `Character` via `description` *and escaped* (use a
  `CustomStringConvertible` test type whose `description` contains `<`, so
  the escape-after-describe order is pinned); `String?` some/none;
  `Int?` some/none; `SafeHTML?` some/none. `nil` cases assert `content ==
  ""`. Do not test `Date` specifically: its `description` format is
  Foundation's, not ours, and the generic path is already covered.

**`Tests/CumulusViewTests/TemplateTests.swift`**

- `@Suite("Template")` — a hand-written `Template` using every overload
  renders through `renderedHTML()` and through an explicit `RenderContext()`
  identically; a `Template` value, an `HTMLBuffer`, and a `RenderContext`
  are each captured by a `@Sendable` closure and passed across a `Task`
  boundary — under Swift 6 strict concurrency this *compiles only if* they
  are `Sendable` without `@unchecked`, which is the acceptance criterion
  made a build failure rather than a code-review item.

**What changes in existing tests, and why it is not a regression:** no
existing assertion changes. `content` is still a `String` with the same
value, `raw("...")` literals still compile, `raw(SafeHTML)` still exists.
If any of the three seed cases needs editing, the change is wrong.

**Not tested in-repo:** the compile-time negatives (`raw(String)`,
`text(Post())`). Swift Testing cannot assert a compile failure; #7 plans
"generated Swift expected not to compile" fixtures, and that infrastructure
does not exist yet. Verify them with a scratch file during steps 1 and 3
and quote the diagnostics in the PR body.

## Non-Goals

- **No `Slot`, no `Layout` protocol.** #6 owns them by its own acceptance
  criteria; #7 is blocked on #6 for them. Understanding §6.
- **No codegen, no golden files, no `.html` golden stage, no
  `CumulusView` dependency added to `CumulusTemplatesTests`.** #4 emits
  code; #5 proves escaping in goldens; #10 makes the `.html` stage runnable.
  The only file touched under `Tests/CumulusTemplatesTests` is one comment.
- **No `RenderContext` members.** Not `csrfTokenField`, not flash, not a
  request, not asset paths, not "a `[String: Any]` extras bag for later".
  Every one of those is exactly what the growth policy exists to refuse
  until its milestone's port pulls it — and each is app-facing API that
  needs an ADR first.
- **No attribute-context overload, no quote insertion.** Decision 4 —
  that is #5's codegen call. If #5 needs an escaper covering more
  characters, it adds one then, with the codegen that emits it.
- **No `HTMLDisplayable`/`HTMLRepresentable` protocol, no `Date` formatting,
  no number formatting.** `description` is the contract; presentation is
  the app's (or a later helper library's, M1+).
- **No `ExpressibleByStringLiteral` on `SafeHTML`, no `SafeHTML +`
  concatenation, no `SafeHTML` interpolation builder.** The type stays
  deliberately awkward to construct.
- **No byte accessor on `HTMLBuffer`** (`bytes`, `withUnsafeBytes`,
  `ByteBuffer` bridge) until the response path has a caller. `content` is
  enough for M0; note the follow-up in the PR if the benchmark suggests
  the final `String(decoding:)` matters.
- **No `init(capacity:)`** — one documented default reservation. A caller
  with a better number can add the parameter when it exists.
- **No benchmark target, no `package-benchmark` dependency, no committed
  benchmark test.** A note in the PR body is the deliverable.
- **No renaming of `raw`/`text`**, and no edit to ADR 0004's generated-Swift
  example. Decision 3.
- **No Swift 6.2 `Span`/`UTF8Span`/`InlineArray` adoption.** `[UInt8]`
  and `withUTF8Buffer` are portable to the CI containers as they stand.

## Risks

- **Unquoted attribute interpolation is unsafe with this escaper, and
  nothing in the pipeline catches it yet.** `<a href={ tagPath(tag) }>`
  (the conventions skill's own example) lexes as text + interpolation, so
  #4's naive emission would produce an unquoted attribute that `& < > " '`
  escaping does not protect. This plan's escaping is correct for text and
  quoted attributes, which is what it claims; the unquoted case must be
  decided in #5 (insert quotes in codegen, or diagnose the shape). Write
  this into the PR body so #5's planner inherits it — it is #5's third
  acceptance criterion ("correct in both text and attribute-value
  contexts").
- **`StaticString` constrains codegen to literals.** #4 must emit text
  nodes as string literals — including very long coalesced chunks and
  chunks containing `"`, `\`, and newlines, escaped as Swift literal
  syntax (multi-line raw literals `#"""…"""#` are the easy route). That is
  what it would have done anyway; the risk is only that a future codegen
  shortcut (`buffer.raw(someStringVariable)`) is now a compile error, by
  design.
- **Overload ranking is pinned by tests, not by hope.** If a future Swift
  changes how `T` vs `T?` generic overloads rank, the interpolation suite
  fails at build time, not at request time. Two overloads is the minimum
  that makes `Optional(x)` unrepresentable in output.
- **Linux parity.** `StaticString.withUTF8Buffer`, `String.utf8`
  contiguous storage, and `String(decoding:as:)` are stdlib, not
  Foundation; CI's `swift:6.2-noble` container runs the same suites.
  Bridged `NSString`-backed strings (Darwin only) are why the escaper
  needs the non-contiguous fallback path.
- **`content` is now O(n) per call.** Any caller that reads `content` in a
  loop pays for it; today's only callers are tests and `renderedHTML`.
  Document it on the property.
- **Ordering with #4.** #4's planner will read this file's decision 3 as
  the emitted spelling (`buffer.text(expr)`, `buffer.raw("…")`). Land this
  before #4 starts; if #4 is planned first, its plan must cite this one.

## Complexity Assessment

**high** — the diff is small (one target, roughly 150 lines of runtime,
no dependencies, no codegen, no goldens), but it is the XSS boundary and
the contract every generated file and golden will be written against, and
the repo's rubric routes security-adjacent work to `high`; the label
stands.

## Amendment (#38): benchmark harness

Step 6 above ("Benchmark note") said the throwaway benchmark was *not*
committed — a note in the PR body was the deliverable. It is now
committed, at `docs/plans/issue-14-bench.swift`, filed as #38 criterion 3
because the PR-body note evaporated with the PR thread and the review that
became #38 asked for it to be rerunnable. It is a standalone script driven
by a `swiftc` command line in its own header comment, not a SwiftPM
benchmark target — the "no benchmark target" constraint above still holds.
Run it with:

```
mkdir -p .build && swiftc -O -swift-version 6 -strict-concurrency=complete -parse-as-library \
  Sources/CumulusView/HTMLBuffer.swift Sources/CumulusView/SafeHTML.swift \
  docs/plans/issue-14-bench.swift -o .build/issue-14-bench && .build/issue-14-bench
```
