# Issue #38: Follow-ups from the CumulusView render runtime review

## Understanding

Five non-blocking findings from the review of #14 / PR #37, filed so they
would not evaporate with the PR thread. None changes rendered bytes; three
are comments or docs asserting mechanisms that are not operating
(CLAUDE.md "honest about gaps"), one is a per-call allocation, one is a
missing harness.

**Two of the five are already on `master`.** The issue was filed from the
review comment; the author fixed findings 1 and 2 on the #14 branch in
`55fc2bb` ("Drop the false copy-on-write claim and guard the escaper
fallback") *before* #37 merged, and said so in the only comment on #38.
`55fc2bb` is an ancestor of this branch's HEAD. Audited against the code:

| Criterion | State on `master` | Evidence |
| --- | --- | --- |
| 1. Escape path appends into `storage` directly; no `escaped`/`defer`/CoW comment | **Done** | `Sources/CumulusView/HTMLBuffer.swift:136-149` — `appendEscaped(_ string:)` calls `Self.appendEscaped(bytes, into: &storage)` in both branches; no local, no `defer`, no transient empty-storage state. |
| 2. Bridged-string suite asserts a row fails `withContiguousStorageIfAvailable`; comment says "non-ASCII" | **Done** | `Tests/CumulusViewTests/HTMLBufferTests.swift:182-206` — doc says "only the non-ASCII rows exercise the fallback"; `someRowIsNonContiguous` filters `escapingRows` through the bridge and `#expect(!nonContiguous.isEmpty)`. |
| 3. Benchmark harness committed under `docs/plans/` with run instructions | **Open** | No harness exists anywhere: not in the PR, not in git history (`git log --all --diff-filter=A` finds only `bin/bench-rebuild`, the #26 *build-time* bench), not among the author's gists. It must be rebuilt. |
| 4. `escape(_:)` sized from `string.utf8.count`, not a fixed 4 KiB | **Open** | `HTMLBuffer.swift:124-128` still does `var buffer = HTMLBuffer()` (reserves `defaultCapacity = 4096`) for a one-off escape. |
| 5. `text(_ value: SafeHTML?)` carries a `Rails analogue:` line | **Open** | `HTMLBuffer.swift:110` is the one public method with no Rails line. |

So the work is criteria 3, 4 and 5, plus ticking 1 and 2 as verified. This
plan does not re-plan 1 and 2; the implementer confirms the table above
holds at HEAD and ticks them.

**Interpretation of criterion 3, since the harness has to be rebuilt.**
#37's benchmark note fixes the method: one render = 2,000 static chunks
interleaved with 2,000 escaped interpolations containing `& " ' < >` and
non-ASCII; 1,000 renders under `ContinuousClock`; both implementations in
one warmed binary; two interleaved passes; output byte-identical across
implementations. "Both implementations" means the current `[UInt8]`
buffer and the pre-#37 `String`-storage / `Character`-walk buffer (the
`master` of the time, `4e1b963:Sources/CumulusView/HTMLBuffer.swift`).
The rebuilt harness follows that method exactly, with one deliberate
choice the issue leaves open: **it compiles the real
`Sources/CumulusView/HTMLBuffer.swift` rather than a copy of it**, so
rerunning it after the escaper changes (criterion 4 changes it in this
very PR) measures the code that shipped, not a snapshot. The legacy
baseline is inlined verbatim, because it is by definition frozen. The
harness is a single standalone Swift file driven by one `swiftc` command
line in its header; no SwiftPM target, no nested package, no dependency,
no Foundation import — the issue rules a benchmark target out ("needs an
ADR"), and a bare `swiftc` invocation is the smallest thing that can be
rerun on both macOS and the `swift:6.2-noble` container. The shape was
probed while planning (see Test Strategy): it compiles under
`-swift-version 6 -strict-concurrency=complete -O` and runs.

The measured numbers will not be #37's 214,890 bytes / 10.2× unless the
interpolated strings are chosen to reproduce that byte count exactly. That
is not the point of the criterion; the point is that the *method* is
rerunnable. The PR body reports whatever the committed harness produces on
the implementer's machine and says so, rather than re-quoting #37.

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). The ledger
`docs/issues/m0/README.md` lists this under "Follow-ups filed during M0":

- [ ] #38 — Follow-ups from the CumulusView render runtime review (from #14)

**That is the box this work ticks**, in the same PR.

**The Prose need that pulls it** is #14's: every byte of the M0 acceptance
page (the ADR 0004 pair descended from
`prose-rails/app/views/layouts/application.html.erb` and
`posts/show.html.erb`'s escaped `@post.title`) passes through
`HTMLBuffer.raw`/`text`, and #14's first acceptance criterion asked for a
benchmark proving the buffer appends without per-interpolation `String`
allocation. Criterion 3 makes that proof rerunnable; criterion 4 removes a
4 KiB allocation from the one public escaping entry point that the M1/M2
attribute helpers will call per attribute; criterion 5 is CLAUDE.md's
"public API is documented with `///` including the Rails analogue". This
is a `kind:chore` closing out an M0 issue, not new feature work.

## ADR Coverage

**No new API surface.** Point by point:

- Criterion 3 adds a file under `docs/plans/`; nothing an app developer
  imports or calls. It is explicitly *not* a benchmark target (which the
  issue and the #14 plan both say would need an ADR), and it adds no
  dependency (CLAUDE.md: adding one requires an ADR — none is added).
- Criterion 4 changes the *body* of `public static func escape(_ string:
  String) -> String`. Signature, semantics and output are unchanged; the
  ADR 0002 escaping policy is untouched.
- Criterion 5 is a doc comment.
- Criteria 1 and 2 are already merged and were docs/tests only.

## Files to Touch

- `Sources/CumulusView/HTMLBuffer.swift` — (a) hoist the contiguous-or-
  fallback branch out of the instance method into a `private static func
  appendEscaped(_ string: String, into storage: inout [UInt8])`; the
  instance method becomes a one-line call with `&storage`; (b) rewrite
  `escape(_:)` to build a local `[UInt8]` with
  `reserveCapacity(string.utf8.count)`, call the static routine, and
  return `String(decoding:as:)` — no `HTMLBuffer()` and no 4 KiB
  reservation; (c) add `Rails analogue: \`<%= nil %>\` renders the empty
  string, as for the escaped optional above.` to `text(_ value:
  SafeHTML?)`'s `///`. Nothing else in the file moves; `defaultCapacity`
  and its doc stay (they still describe `init()` truthfully).
- `Tests/CumulusViewTests/HTMLBufferTests.swift` — one added `#expect` in
  `handlesInputLongerThanTheDefaultReservation` so `escape(_:)` is also
  exercised past its (now input-sized) reservation; no existing assertion
  changes.
- `docs/plans/issue-14-bench.swift` — **new**; the standalone escaper
  benchmark harness described under Order of Operations step 3, with the
  `swiftc` run line, the measured shape, and the "inlined legacy baseline
  from `4e1b963`" provenance in its header comment.
- `docs/plans/issue-14.md` — append a short `## Amendment (#38): benchmark
  harness` section: step 6 of that plan said the harness was "*not*
  committed"; it now is, at `issue-14-bench.swift`, with the run line.
  Existing text is not edited (amendments are appended, never rewritten).
- `docs/issues/m0/README.md` — tick `#38`.

**Not touched:** `Package.swift` (no target, no dependency; its only
`path:` is `Sources/cumulus`, so a `.swift` file under `docs/` is not
swept into any target — verified), `Sources/CumulusView/SafeHTML.swift`,
`Template.swift`, `RenderContext.swift`, `Slot.swift`, anything under
`Sources/CumulusTemplates` or `Tests/CumulusTemplatesTests/Goldens`
(rendered bytes do not change, so no golden moves), `bin/check` (the
harness is measurement, like `bin/bench-rebuild`, and is never run by the
gate), `docs/adr/`.

## Order of Operations

Each step ends with `swift build --build-tests && swift test --skip-build`
green and `swift format lint --strict --recursive Sources Tests Plugins`
clean.

1. **Audit criteria 1 and 2 at HEAD.** Confirm `55fc2bb` is an ancestor
   (`git merge-base --is-ancestor 55fc2bb HEAD`), that
   `HTMLBuffer.appendEscaped(_ string:)` has no `escaped` local / `defer`,
   and that `HTMLBufferBridgedStringTests.someRowIsNonContiguous` exists
   and its doc says "non-ASCII". Run `swift test --filter
   HTMLBufferBridgedStringTests` and confirm it passes non-vacuously (on
   the current corpus 5 rows are contiguous, 6 reach the fallback). No
   code change; these two boxes are ticked in the PR body with the commit
   cited.

2. **Criterion 4 — `escape(_:)` sized from the input.** In
   `HTMLBuffer.swift`:
   - Add `private static func appendEscaped(_ string: String, into
     storage: inout [UInt8])` containing today's
     `withContiguousStorageIfAvailable` / `Array(string.utf8)` branch
     verbatim, targeting the `inout` parameter. Keep the existing comment
     about non-ASCII bridged strings on it.
   - Reduce the instance `private mutating func appendEscaped(_ string:
     String)` to `Self.appendEscaped(string, into: &storage)`. (It stays
     as the instance seam the five `text` overloads call; do not inline it
     into each overload.)
   - Rewrite `escape(_:)`:
     ```swift
     public static func escape(_ string: String) -> String {
         var escaped: [UInt8] = []
         escaped.reserveCapacity(string.utf8.count)
         appendEscaped(string, into: &escaped)
         return String(decoding: escaped, as: UTF8.self)
     }
     ```
     `string.utf8.count` is O(1) for native strings and O(n) for a
     non-contiguous bridged one — a cost the fallback branch pays anyway
     by copying. The reservation is a floor: an input with escapes grows
     past it by amortised `Array` growth, which is the same behaviour the
     buffer path has past `defaultCapacity`. Do not try to pre-count
     entities to size it exactly; that is a second scan for a
     micro-optimisation nobody measured.
   - The `///` on `escape(_:)` gains one sentence: it allocates only what
     the input needs and is the right call for one-off escapes (attribute
     helpers); a render should still go through `text(_:)` into a shared
     buffer.
   Then the test addition (Test Strategy). Existing rows and
   `escapeFunctionMatchesTextOverload` must stay byte-identical — that is
   the proof the refactor is behaviour-preserving.

3. **Criterion 3 — the harness.** Create `docs/plans/issue-14-bench.swift`
   (no Foundation import; stdlib only) containing:
   - A header comment: what it measures (#14 criterion 1 / #37's
     "Benchmark note"), the run line
     ```
     swiftc -O -swift-version 6 -strict-concurrency=complete -parse-as-library \
       Sources/CumulusView/HTMLBuffer.swift Sources/CumulusView/SafeHTML.swift \
       docs/plans/issue-14-bench.swift -o .build/issue-14-bench && .build/issue-14-bench
     ```
     (run from the repo root; `.build/` is gitignored), and the
     provenance of the legacy baseline. State that `-parse-as-library` +
     `@main` is what lets a non-`main.swift` file carry the entry point
     when compiled together with the target's sources, and that the
     harness has to be recompiled — never `swift run` — because it is
     deliberately not a package target.
   - `struct LegacyHTMLBuffer` — the `4e1b963` implementation copied
     verbatim (String storage, `reserveCapacity(1024)`, `raw(String)`,
     `text(String)` via a `Character`-walk `escape`), minus `public` and
     minus its `SafeHTML` overload (unused by the bench). Comment it as
     frozen: it is the baseline, and it is what the 10.2× in #37 was
     measured against.
   - `@main struct Bench` with `static func main()`: build the #37 shape —
     2,000 static chunks (a literal with attributes, so it exercises
     `raw(StaticString)`) interleaved with 2,000 escaped `String`
     interpolations each containing all five escape characters and
     non-ASCII; `precondition` that the legacy and current renders are
     equal (byte-identical output is part of the method); warm both
     variants (e.g. 50 renders each); then two interleaved passes of
     1,000 renders each under `ContinuousClock.measure`, printing the
     total, the per-render figure, and the byte count per render for each
     variant. The current-variant render must spell its static chunks as
     literals at the call site — a `let chunk = "…"` variable does not
     bind to `StaticString`, which is the fence working as designed.
   - Run `swift format format --in-place docs/plans/issue-14-bench.swift`
     so it matches house style even though `bin/check` does not lint
     `docs/`.
   Run it once on the branch after step 2 and put the output, machine,
   toolchain and the exact command in the PR body. If the ratio lands
   well below #37's (the planner's probe on a similar but not identical
   shape gave ~5–8× at 184,890 bytes), say that the shape differs and do
   not tune the inputs to chase 10.2×.

4. **Criterion 5 — the doc line.** Add the `Rails analogue:` sentence to
   `text(_ value: SafeHTML?)` (Files to Touch (c)). Check with `grep -n
   'public' Sources/CumulusView/HTMLBuffer.swift` that every public
   declaration's `///` now names an analogue or refers to one explicitly
   (`text(_: SafeHTML)` already does, by reference to `raw(_: SafeHTML)`;
   leave it).

5. **Amend `docs/plans/issue-14.md`** (append-only section) and **tick
   #38** in `docs/issues/m0/README.md`.

6. **`bin/check`**, state the result in the PR body, and open the PR
   against `master` with subject in the imperative and a body naming M0.
   The PR body carries: the criterion table from Understanding with 1–2
   marked "already on master (55fc2bb)", the harness output, and the
   `bin/check` result.

## Test Strategy

Swift Testing only; `@testable import CumulusView`; no Mongo, no goldens
(rendered bytes do not change, so no golden stage is affected — if any
file under `Tests/CumulusTemplatesTests/Goldens` changes, the refactor is
wrong).

**`Tests/CumulusViewTests/HTMLBufferTests.swift`**

- `@Suite("HTMLBuffer escaping")` — all existing cases unchanged.
  `escapeFunctionMatchesTextOverload` over `escapingRows` is the
  byte-identity proof for the criterion-4 refactor: `escape(_:)` and the
  `text(_:)` path now share one static routine, and this test pins that
  they agree on every row including the empty string and every non-ASCII
  straddle. `handlesInputLongerThanTheDefaultReservation` gains one line,
  `#expect(HTMLBuffer.escape(input) == expected)`, so the input-sized
  reservation is also grown past (the ~1.5 MB input escapes to a longer
  output than `string.utf8.count`, forcing at least one growth step on
  the local array). This is the only test edit, and it is an addition.
- `@Suite("HTMLBuffer bridged strings")` (Darwin) — unchanged; it is the
  criterion-2 proof already on `master`. Because the refactor moves the
  fallback branch into a static routine that `escape(_:)` now also
  calls, `bridgedStringsEscapeIdentically` running through
  `escapeFunctionMatchesTextOverload`'s rows covers both callers on the
  fallback path; no new case is needed. The planner's scratch probe of the
  refactored shape (Swift 6.4, `-O`, language mode 6) confirmed all 14
  rows byte-identical native vs. bridged, with the same 6 non-ASCII rows
  taking the fallback.

**What is deliberately not unit-tested:** the reservation size itself.
`storage`/the local array are private, `Array.capacity` rounds up
(a `reserveCapacity(10)` yields 16), and asserting on it would pin an
allocator detail rather than behaviour. The criterion is verified by
reading the diff (`escape` no longer constructs an `HTMLBuffer`) — say so
in the PR.

**The harness is verified by running it, not by a test.** It is not in
any test target and `bin/check` never compiles it; the PR body's output
is its proof. Verify it also compiles in the `swift:6.2-noble` container
on its native filesystem if convenient (it imports nothing but the
stdlib, so it should) — not required for merge.

**Existing tests and goldens:** none change meaning; no golden changes.
`bin/check` must be green.

## Non-Goals

- **Do not re-do criteria 1 and 2.** They are on `master` in `55fc2bb`.
  Do not touch `appendEscaped`'s branch logic beyond hoisting it, and do
  not rewrite the bridged-string suite's doc.
- **No benchmark target, no `package-benchmark`, no nested
  `Package.swift` under `docs/`, no `bin/bench-escape` wrapper.** The
  criterion says a script under `docs/plans/`; a `swiftc` line in a
  header comment is the whole run story. If a maintainer later wants a
  proper benchmark suite, that is an ADR (the issue says so).
- **Do not make the harness import `CumulusView` as a module** (via a
  scratch package or `-I .build/...`). Compiling the source files directly
  is the point: zero build-system coupling, and it works before `swift
  build` has ever run.
- **Do not tune the harness inputs to reproduce #37's 214,890 bytes or
  10.2×.** Report what the committed shape measures.
- **Do not change `defaultCapacity`, add `init(capacity:)`, or revisit the
  reservation sweep.** #37 measured capacity as noise above 256 B; this
  issue only removes the *per-call* reservation from `escape(_:)`.
- **Do not pre-count escape characters to size `escape`'s array exactly**,
  and do not add a fast path that returns `string` unchanged when it has
  no escapes. Both are unmeasured micro-optimisations on a function with
  no callers in `Sources/` today.
- **Do not add a byte-level `escape` overload** (`escape(_:) -> [UInt8]`,
  `withEscapedBytes`) or any attribute helper. Those arrive with the M1/M2
  caller that needs them (the issue names attribute helpers as the future
  hot caller — that is when, not now).
- **Do not add a `Rails analogue:` line to `text(_ value: SafeHTML)`**
  beyond what it has; its doc already refers to `raw(_: SafeHTML)`, which
  carries the analogue, and the criterion names only the optional
  overload.
- **Do not edit `bin/check` to lint or build `docs/`.** Format the harness
  once by hand.
- **Do not touch `Rendered` / CumulusCore** — #52 owns the byte-level
  response bridge.

## Risks

- **`-parse-as-library` + `@main` is the load-bearing compile trick.**
  Without `-parse-as-library`, a file not named `main.swift` cannot hold
  top-level code, and with several inputs `swiftc` refuses top-level code
  outside `main.swift`. Probed on Swift 6.4 (macOS): the combination
  compiles and runs. If a future toolchain changes this, the harness
  header says which flag does the work.
- **`HTMLBuffer.swift`'s dependencies must stay exactly `SafeHTML`.** The
  run line lists two source files; if the buffer ever gains a dependency
  on another file in the target, the run line must grow with it. Note
  that in the harness header.
- **Bridged-string behaviour is platform-specific and the refactor moves
  the fallback branch.** The Darwin-only suite is the guard; on Linux
  every `String` is native and the fallback is dead code, which is
  already true today.
- **`swift-format` on a file outside `Sources/Tests/Plugins`** — the
  repo's `.swift-format` applies wherever it is invoked from the repo
  root; run it once and commit the result so a later `--recursive docs`
  would be a no-op.
- **`.build/issue-14-bench` as the output path** collides with nothing
  SwiftPM writes (SwiftPM uses per-configuration subdirectories), and is
  gitignored. Any other scratch path is fine too.
- **The M0 ledger box for #38 must be ticked in the same PR** (CLAUDE.md
  Workflow) — it is the only checklist change.

## Complexity Assessment

**low** — two of five criteria are already merged; the remaining work is
a ~15-line behaviour-preserving refactor pinned by existing byte-identity
tests, one doc sentence, and a ~80-line standalone script whose shape was
compiled and run while planning. The `complexity:low` label stands.

## Amendment (PR #69 review): benchmark run line

The run line this plan prescribed in step 3 (`swiftc … -o
.build/issue-14-bench && .build/issue-14-bench`) and the claim beside it
that the harness "works before `swift build` has ever run" are wrong
together: `swiftc` does not create the output directory, so on a fresh
clone where `.build/` does not yet exist the link step fails. Reproduced
by the planner in a scratch copy of the two `CumulusView` sources plus
the harness, with no `.build/` present:

```
ld: open() failed, errno=2 (No such file or directory) for '.build/issue-14-bench'
clang: error: linker command failed with exit code 1
```

Prefixing `mkdir -p .build &&` to the same command links and runs. The
review of PR #69 found the false claim in the harness header
(`docs/plans/issue-14-bench.swift`, ~lines 34–35) and repeated in the
amendment appended to `docs/plans/issue-14.md` (~lines 441–445).

**Do, in the same PR:**

1. In the harness header and in the `docs/plans/issue-14.md` amendment,
   change the run line to
   ```
   mkdir -p .build && swiftc -O -swift-version 6 -strict-concurrency=complete -parse-as-library \
     Sources/CumulusView/HTMLBuffer.swift Sources/CumulusView/SafeHTML.swift \
     docs/plans/issue-14-bench.swift -o .build/issue-14-bench && .build/issue-14-bench
   ```
   (still run from the repo root; `.build/` is gitignored, and
   `mkdir -p` is a no-op once SwiftPM has created it).
2. Either keep the "works before `swift build` has ever run" sentence —
   it is true once `mkdir -p` is in the line, and it is the reason the
   harness compiles sources directly rather than importing the module —
   or reword it to say the harness needs no package build, only the
   output directory. Do not leave the sentence beside a command that
   contradicts it.
3. Check it: copy `Sources/CumulusView/HTMLBuffer.swift`,
   `Sources/CumulusView/SafeHTML.swift` and
   `docs/plans/issue-14-bench.swift` into a temp directory with the same
   relative layout (`mktemp -d`), confirm `.build/` is absent there, run
   the corrected line verbatim, and confirm it builds and prints both
   variants' timings. **Never delete or rename the real `.build/`** to
   stage this check — the scratch copy is the whole point. Quote the
   command and its first output lines in the PR body.

Everything else in this plan stands; the harness shape, the `@main` +
`-parse-as-library` mechanism, and the two-source-file input list are
unchanged.
