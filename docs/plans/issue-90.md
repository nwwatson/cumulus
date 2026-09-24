# Issue #90: SourceLocationTests: pin that swiftc refuses a keyword-named prop (self) on the template's header line

## Understanding

ADR 0008 ("Deliberately not reserved") states three refusals that only
`swiftc` enforces — a keyword label such as `self`, the member name
`Type`, and the shape-dependent `Slot` collision — and its only evidence
for each is the #43 probe transcript re-run for #71. The ADR itself says
"not yet by a test; #90 asks for the pin". This issue adds the pins.

**The issue was widened after filing.** The owner's comment on #90 (from
the #92 review of #71; drafted as "Follow-up C" in
`docs/plans/issue-71.md`) adds two more cases beside the `self` one, so
the scope planned here is:

1. `@template(self: String)` — swiftc error on the template's **header
   line**, text contains `keyword 'self' cannot be used as an identifier`.
2. `@template(Type: String)` — header line, text contains
   `type member must not be named 'Type'` (a different message; asserted
   separately).
3. `@template(Slot: String)` + `@layout(…)` — error in the **generated
   file** (`layout.children = Slot {` is emitted after `#sourceLocation()`,
   outside any pragma), text contains
   `use of 'Slot' refers to instance method rather than struct 'Slot'`.
4. `@template(Slot: String)` + a component body — the same text, but on
   the **template's tag line** (the body sits inside the tag's pragma).

Plus one positive counterpart the ADR states and the negatives would
otherwise misrepresent: a `Slot` label in a bare template typechecks.
The #92 review made "collides only in shape X" flattened into "collides"
a blocking finding; pinning the bare shape keeps the two `Slot` negatives
honest about being shape-dependent.

All four negatives go beside `aRenderPropCompilesAgainstTheGeneratedMethod`
in `SourceLocationTests`, gated `.enabled(if: swiftcRuns)`, using the
existing `expectTypeError(in:reportedAt:naming:)` helper unchanged.

**Probe already done for this plan (2026-09-24), both toolchains agree
byte-for-byte.** Local: `Apple Swift version 6.4 (swiftlang-6.4.0.34.1)`.
Container: `swift:6.2-noble` = `Swift version 6.2.4 (swift-6.2.4-RELEASE)`
(docker is at `/usr/local/bin/docker`, the image is already pulled). The
generated Swift came from the real `cumulus-template-compiler` product
against the test's own stub `CumulusView` + `models` (copied verbatim
from `SourceLocationTests`); the CLI names the pragma `posts.show.html`
where the in-process `TemplateCompiler(source:path:)` the test uses
defaults `pragmaFile` to `path` (`posts/show.html`) — only that spelling
differs from what the test will see.

```
--- self (@template(self: String)\n<p>hi</p>)
posts.show.html:1:9: error: keyword 'self' cannot be used as an identifier here
posts.show.html:1:9: error: property declaration does not bind any variables
--- Type (@template(Type: String)\n<p>hi</p>)
posts.show.html:1:9: error: type member must not be named 'Type', since it would conflict with the 'foo.Type' expression
--- Slot, @layout (@template(Slot: String)\n@layout(Card(title: "x"))\n<p>hi</p>)
slot-layout-min.swift:14:27: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'
--- Slot, component body (@template(Slot: String)\n<Card title="x">\n  y\n</Card>)
posts.show.html:2:36: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'
--- Slot, bare (@template(Slot: String)\n<p>hi</p>)
swiftc -typecheck exit 0
```

Identical output on 6.2.4 (same lines, same columns). The `self` case
carries a secondary `property declaration does not bind any variables`
error on the same line; it is not asserted. `@template(Slot: String,
children: Slot)` (the issue comment's spelling) behaves the same but
makes the template compiler warn about an unrendered `children: Slot`;
the plan uses the minimal shapes above so the template compiles clean.

**One acceptance box conflicts with a house rule and is declined.** "ADR
0008 cites the new test as evidence" asks for an edit to an accepted
ADR; `docs/adr/README.md` says records are "never edited after
acceptance", and the #54 and #74 plans declined the same kind of box on
that ground (recorded decision in `.claude/agent-memory/issue-planner/
project_adr_nits_declined.md`). The ADR already carries the forward
pointer — "not yet by a test; #90 asks for the pin" — which resolves to
the new tests once #90 closes with them. Satisfy the box by naming the
five test cases in the PR body and in the #90 closing comment, not by
editing the ADR. If the orchestrator overrules, the edit is confined to
the two sentences ending "#90 asks for the pin" / "not yet pinned by a
test" in ADR 0008's "Deliberately not reserved" list; nothing else in the
record changes.

## Milestone

**M0 — Compiler + skeleton** (docs/PRD.md §5). Prose need: every Prose
view's `@template(…)` header is compiled to a Swift stored property, and
the port relies on `swiftc` — not the template compiler — to refuse a
label Swift cannot declare, at the template's line. ADR 0008 records that
rule; this issue turns its probe-only evidence into a test so the
"reported at the header line" claim cannot silently regress when codegen
or the pragma layout changes. It is a chore filed from #71's review,
listed under M0 in `docs/issues/m0/README.md` (line 138).

## ADR Coverage

**No new API surface.** The tests pin behaviour ADR 0008 (accepted,
extends 0004) already states under "Deliberately not reserved": `self`
and the other keywords (`keyword '<name>' cannot be used as an identifier
here`), `Type` (`type member must not be named 'Type'…`), and the `Slot`
collision with its two reporting locations. Nothing here adds, reserves,
or narrows a label; the template compiler is not touched. No
`/design-api` needed. The ADR is not edited (see Understanding).

## Files to Touch

- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — five new
  `@Test` cases under the existing `// MARK: Reserved prop names (#43)`
  section, directly after `aRenderPropCompilesAgainstTheGeneratedMethod`;
  no helper changes.
- `docs/issues/m0/README.md` — tick the `#90` box (line 138).

Not touched, on purpose:

- `docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md` —
  accepted record; edit declined (Understanding). Record the decision in
  the PR body.
- `.claude/skills/cumulus-conventions/SKILL.md` — its keyword bullet
  ("refused by `swiftc` itself, on the template's header line") is still
  true and names no test; leave it.
- `Sources/CumulusTemplates/**`, any golden directory — no compiler
  behaviour changes; a golden diff on this PR is a regression.

## Order of Operations

1. **Re-run the probe on both toolchains and keep the output for the PR
   body** (acceptance box 4). Recipe, all in the scratchpad, none of it
   committed:
   - `swift build --product cumulus-template-compiler` (≈5 s warm).
   - Write the five templates above as `kw-lower-self.html`,
     `kw-type.html`, `slot-layout.html`, `slot-component.html`,
     `slot-bare.html` (case-safe names — the macOS scratch filesystem is
     case-insensitive). Write `CumulusView.swift` and `models.swift` by
     copying `stubRuntime` and `models` from `SourceLocationTests`
     verbatim.
   - `.build/debug/cumulus-template-compiler X.html X.swift posts/show.html`
     for each.
   - `swiftc -emit-module -module-name CumulusView -parse-as-library
     -emit-module-path CumulusView.swiftmodule CumulusView.swift`, then
     `swiftc -typecheck -I . X.swift models.swift` for each; keep the
     `error:` lines and the `swiftc -version` line.
   - Same script via `docker run --rm -v "$PWD":/w -w /w swift:6.2-noble
     bash run.sh` (seconds; the stub module needs no `-package-name`).
   - Expected: exactly the transcript in Understanding, from both. If a
     toolchain's wording differs, quote what you saw with its version in
     the PR body and pin only the substring both share — do not pick one.
2. **Add the five tests** to `SourceLocationTests`, after
   `aRenderPropCompilesAgainstTheGeneratedMethod`, in this order, each
   with the suite's `.enabled(if: swiftcRuns, "swiftc is not available")`
   trait and a `///` comment naming the ADR 0008 bullet it pins:
   - `aKeywordPropIsRefusedBySwiftcOnTheHeaderLine` — display name
     "a prop named after a keyword is refused by swiftc at the header
     line"; `expectTypeError(in: "@template(self: String)\n<p>hi</p>",
     reportedAt: "posts/show.html:1:", naming: "keyword 'self' cannot be
     used as an identifier")`. Comment: the secondary "property
     declaration does not bind any variables" error is Swift's, not
     asserted.
   - `aTypePropIsRefusedBySwiftcOnTheHeaderLine` — "a prop named Type is
     refused by swiftc at the header line with the metatype message";
     `in: "@template(Type: String)\n<p>hi</p>"`, `reportedAt:
     "posts/show.html:1:"`, `naming: "type member must not be named
     'Type'"`. Comment: `Type` is not a keyword, so it is a different
     diagnostic from the case above and is asserted separately.
   - `aSlotPropCollidesWithTheLayoutSlotInTheGeneratedFile` — "a Slot
     prop collides with the layout's Slot closure, reported in the
     generated file"; `in: "@template(Slot: String)\n@layout(Card(title:
     \"x\"))\n<p>hi</p>"`, `reportedAt: "generated.swift:"`, `naming:
     "use of 'Slot' refers to instance method rather than struct 'Slot'"`.
     Comment: `layout.children = Slot {` is emitted after
     `#sourceLocation()`, so this is the one refusal in the suite that
     lands in the generated file; the line is deliberately not pinned (it
     is codegen layout, not the claim), and "instance method" is swiftc's
     wording for a stored `let` — quote it, do not correct it.
   - `aSlotPropCollidesWithAComponentBodyAtTheTagsLine` — "a Slot prop
     collides with a component body's Slot closure at the tag's line";
     `in: "@template(Slot: String)\n<Card title=\"x\">\n  y\n</Card>"`,
     `reportedAt: "posts/show.html:2:"`, same `naming:`. Comment: the
     body sits inside the tag's pragma, so the same message lands on the
     template.
   - `aSlotPropCompilesInABareTemplate` — "a Slot prop compiles in a
     template that emits no Slot closure"; `typecheck("@template(Slot:
     String)\n<p>hi</p>")`, `#expect(result.status == 0, "\(result.stderr)")`
     — the same shape as `aRenderPropCompilesAgainstTheGeneratedMethod`.
     Comment: the honest half of the two above — the collision is
     shape-dependent, as ADR 0008 says, not a blanket refusal.
   Extend the `// MARK: Reserved prop names (#43)` banner comment with one
   line: "#90 pins the refusals ADR 0008 leaves to swiftc."
3. `swift test --filter SourceLocationTests` — all fourteen cases pass
   (nine existing + five new).
4. `swift format lint --strict --recursive Sources Tests Plugins`, then
   `bin/check`. State the result in the PR body.
5. Tick `#90` in `docs/issues/m0/README.md` in the same commit.
6. PR body: both toolchains' probe output (step 1), the `bin/check`
   result, and the sentence declining the ADR edit with the README rule
   and the five test names as the evidence the ADR's "#90 asks for the
   pin" pointer now resolves to. Repeat the test names in the #90 closing
   comment.

## Test Strategy

Swift Testing, suite `SourceLocationTests` ("Source location"), the
suite the codegen contract designates for proof that generated Swift
does *not* compile (never a golden directory: the harness pins what the
template compiler emits, which is valid-looking Swift either way, and a
non-compiling copy would break the compiled corpus in
`Tests/CumulusViewTests/CompiledGoldens/`).

- Negatives use the existing `expectTypeError`, which requires a non-zero
  `swiftc -typecheck` status and a diagnostic line that starts with the
  `reportedAt:` prefix, has `error:` after it, and contains `naming:` —
  so "file:line is the header line" and "text contains …" are one
  assertion each, as the issue asks. Prefixes: `posts/show.html:1:` (the
  header), `posts/show.html:2:` (the tag), `generated.swift:` (the
  `@layout` shape; line unpinned).
- The positive uses `typecheck` directly, as
  `aRenderPropCompilesAgainstTheGeneratedMethod` does.
- All gated `.enabled(if: swiftcRuns)`; without a toolchain the suite
  skips cleanly, matching the Mongo suites' courtesy.
- The template side: every input must compile through
  `TemplateCompiler` (the helper `#require`s `result.swift`). Verified in
  the probe — `TemplateProp` admits `self`, `Type` and `Slot` as labels,
  and the chosen shapes raise no template-compiler warning.
- Wording is pinned on both toolchains before it lands (step 1);
  `bin/check` runs the suite on the local 6.4 only, so the container
  probe is the Linux evidence. Running `swift test --filter
  SourceLocationTests` inside `swift:6.2-noble` is optional and not
  required by the issue (it rebuilds the whole test bundle).
- No existing test changes. No golden changes — `git diff --stat master
  -- Sources Tests/CumulusTemplatesTests/Goldens` must be empty; a diff
  there is a regression, not a refresh.

## Non-Goals

- **Do not reserve `self`, `Type`, keywords or `Slot` in the template
  compiler.** ADR 0008 records that owning the keyword class is "a
  separate decision, not taken" and that `Slot` stays out with a known
  collision. No new `ParseError`/`TemplatePropTests` case, no new
  `diagnostic-*` golden.
- **Do not edit ADR 0008** (or 0004/0005), even to flip "not yet by a
  test" — declined per `docs/adr/README.md`; see Understanding. Do not
  add an `extends` record either: there is no decision here.
- **Do not pin `Self`, `init`, `in` or every keyword** — the ADR's claim
  for other keywords is "by construction of that message"; one keyword
  pins the class. Do not pin the secondary `property declaration does not
  bind any variables` line.
- **Do not pin a column** anywhere, and do not pin the generated-file
  line number in the `@layout` shape — both are codegen layout
  (`TemplateCodegen`, "What `#sourceLocation` can and cannot do").
- **Do not change `expectTypeError`/`typecheck`/`swiftc`** helpers, the
  stub runtime, or `models`; the existing `Card` (a `Layout` with a slot)
  is all the shapes need.
- **Do not move the `@layout` collision onto the template line** by
  wrapping `layout.children = Slot {` in a pragma — that is a codegen
  change with golden fallout and belongs to its own issue if anyone wants
  it. The test documents the current location; it does not endorse it.
- **Do not touch the conventions skill** (#91 owns its `@switch` bullet).
- **Do not run the probe against the real `CumulusView` module** as a
  test — the suite deliberately uses the stub (its header comment says
  why); the plan's own probe used the same stub and the message names
  `module 'CumulusView'` identically.

## Risks

- **Toolchain wording drift.** The pins quote swiftc; a future toolchain
  rewording `keyword 'self' cannot be used as an identifier` or the
  `Type`/`Slot` messages fails the tests. That is the pin's purpose; the
  substrings chosen are the shortest phrases both 6.2.4 and 6.4 share,
  and the fix at that time is to re-probe and shorten, not to drop the
  test.
- **Two errors on one line** (`self`): `expectTypeError` searches every
  stderr line for the prefix + expected text, so the secondary error
  cannot mask the primary; no risk, noted so nobody "fixes" it.
- **`reportedAt: "generated.swift:"`** couples the test to the helper's
  private file name. Acceptable — both live in the same file — but the
  doc comment should say so, and a future helper rename must update it.
- **Container probe.** Docker and the `swift:6.2-noble` image are present
  on this machine (verified 2026-09-24); if the implementer's machine
  lacks them, the PR body must say so and quote only the local wording —
  the acceptance box requires both, so that PR is not mergeable until
  someone runs the container half.
- **ADR box declined.** A reviewer may push back on not editing ADR 0008;
  the README rule and the two precedents are the answer, recorded in the
  PR body up front so it is not re-litigated in review.

## Complexity Assessment

**low** — five test cases built on an unchanged helper, wording already
probed on both toolchains in this plan, no source or golden changes; the
widening comment (Type, Slot × 2, plus the bare-shape positive) adds
cases, not mechanism, so the `complexity:low` label still holds.
