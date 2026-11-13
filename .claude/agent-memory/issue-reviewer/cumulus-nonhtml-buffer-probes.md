---
name: cumulus-nonhtml-buffer-probes
description: What was verified on PR #174 (#173 PR A, ADR 0012 XMLBuffer/TextBuffer/RenderedXML/RenderedText runtime) and the probe traps hit — zsh word-splitting in a hand-built swiftc line, a `tail` that hid a whole test bundle, and the toolchain-specific A5 substring
metadata:
  type: project
---

PR #174 (issue #173, PR A of A→B→C, 2026-11-06) was clean: 27 new Swift
Testing cases, all real (XMLBuffer output compared to `HTMLBuffer.escape`
on the same input; Core tests go through a real `Request`/router and pin
the exact `Content-Type` strings). The compile-fail fixture
`view-safehtml-into-xml-buffer.swift` fences *both* "no `text(SafeHTML)`
overload on `XMLBuffer`" and "`SafeHTML` is not `CustomStringConvertible`"
— either addition makes the negative compile and trips the test.

**Why:** things that cost time or nearly produced a wrong verdict:

- `swift test --filter "A|B|C" | tail -40` hid the CumulusViewTests bundle
  entirely (each test bundle prints its own "Test run with N tests" line;
  only the last two survived the tail). Always grep `Test run with` and
  count bundles against the filter, or run each bundle's filter separately.
- Hand-building the harness's swiftc line in zsh: `$MM` with `-Xcc …` pairs
  is NOT word-split (zsh default) → "unexpected input file". Use `${=MM}`
  or, for a fixture that only imports CumulusView, drop the module maps
  altogether: `swiftc -typecheck -swift-version 6 -I .build/debug -I
  .build/debug/Modules <fixture>` is enough and shows the raw diagnostic.
- The A5 pinned substring `requires that 'SafeHTML' conform to
  'CustomStringConvertible'` is the 6.4.2 wording (confirmed by the raw
  run; the `note: where 'some CustomStringConvertible' = 'SafeHTML'` points
  at `XMLBuffer.swift:95`). The plan guessed "no exact matches in call";
  6.2/Linux is unverified and is the first thing to re-check when PR B/C
  runs the `swift:6.2-noble` container (plan B10).
- ADR 0012 Consequences says the escaper is shared "through `package`
  helpers"; the implementation made `HTMLBuffer.appendEscaped(_:into:)`
  plain `internal static` because both callers are in CumulusView. That is
  the tighter, correct choice — do not nit the ADR wording (accepted ADR).
- `HTMLBuffer.withUnsafeBytes`'s "only caller is `Rendered`" comment is
  still true: `XMLBuffer`/`TextBuffer` carry their own `[UInt8]` and their
  own `package func withUnsafeBytes`, so the #76 note about a second caller
  does not fire here.

**How to apply:** on PR B/C of #173, re-run `CompileFailTests` on Linux
before trusting the gate, and check that the `docs/issues/m1/README.md`
#173 box is ticked only by PR C (plan: "only C ticks the ledger"). Related:
[[cumulus-view-runtime-probes]], [[cumulus-controller-bridge-review]],
[[cumulus-review-workflow]].

**PR #183 (#179, ADR 0022: XML-forbidden characters become U+FFFD,
2026-11-12) was clean, no Blocking.** The check that settled it, cheaper
and stronger than mutants: `git archive HEAD Sources/CumulusView` and
`git archive master Sources/CumulusView` into the scratchpad, compile each
with one probe `main.swift` into an executable (`swiftc -O -swift-version 6
-package-name cumulus -parse-as-library -D HEADBUILD -o probe-head
head/Sources/CumulusView/*.swift probe/main.swift` — same module, so
`internal`/`private`-adjacent API is reachable; CumulusView has no
dependencies). The probe walks all 1,112,064 scalars in five neighbour
contexts, compares `XMLBuffer.text` to a scalar-level reference, and dumps
`HTMLBuffer.text`/`escape` bytes to a file; `cmp` of the HEAD and master
dumps is the literal proof of "HTMLBuffer output is byte-identical".
About 2 minutes including both builds.

- The Builder replay one-liner in ADR 0022 runs as written from
  `~/Projects/full-stack-vapor/prose-rails` (`bundle exec`, ruby 3.4.4,
  builder 3.3.0) and reproduced the ADR's rows exactly (31 → U+FFFD, 27 C1
  → Windows-1252). Builder also emits `&#10;` for LF in attribute values;
  Cumulus deliberately does not (ADR 0022 scope fence).
- "Whatever is interpolated is well-formed" holds only because the compiler
  refuses `{ }` inside comments, CDATA, DOCTYPE and `<?…?>` (probe:
  `cumulus-template-compiler` on `<!-- { x } -->` exits 1). If that refusal
  is ever relaxed, the `XMLBuffer` doc claim becomes false (`--`, `]]>`).
- Unverified by me: "Linux's `XMLParser` accepts forbidden controls inside
  attribute values" (comment in `Tests/CumulusViewTests/XMLWellFormedness.swift`);
  the orchestrator's container run only shows the suite is green there.
- The task asked for a review file again; constraints still say inline
  only ([[cumulus-review-workflow]]).
