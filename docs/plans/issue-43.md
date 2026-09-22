# Issue #43: Reserve the prop names generated template code uses: buffer, context, render, self

## Understanding

PR #42 (#6, layouts) reserved the prop label `layout` because the generated
`render` declares `var layout = …`, which shadows a prop of that name inside
the body and surfaces as a Swift type error on the template's line. The
issue asks for the same treatment for the *other* names the generated code
declares — candidates `buffer`, `context`, `render`, `self` — but explicitly
asks that the set be **decided by evidence**, not taken from the candidate
list: for each name, does a prop of that name actually collide with the
emitted Swift?

The mechanism is fully in place from #6 and needs no design:
`TemplateProp.reservedLabels` (`Sources/CumulusTemplates/TemplateProp.swift:158`,
today `["layout"]`) is checked in `TemplateProp.parse` after the `children`
guard and throws `ParseError.reservedPropName(label:position:)`; the message
in `ParseError.message` (`ParseError.swift:227-235`) is switched on the label
(a `children` arm, then a default arm that today speaks only of `@layout(…)`).

### What the generated code declares (from `TemplateCodegen.run`/`propertyLines`, `TemplateCodegen.swift:240-360`)

| Emitted text | Kind | Always emitted? |
|---|---|---|
| `struct <TypeName>: Template` / `: Layout` | type | yes |
| `let <label>: <Type>` per prop; `var children: Slot = .empty` | stored members | per header |
| `func render(into buffer: inout HTMLBuffer, context: RenderContext)` | method + two parameters | **yes, every template** |
| `var layout = <expr>` | local in `render` | only with `@layout(…)` (reserved by #6 regardless) |
| `Slot { buffer, context in … }` | closure params (shadow `render`'s on purpose) | `@layout` and component bodies |
| `children.render(into: &buffer, context: context)` | reference | `@children` |
| `<Name>(…).render(into: &buffer, context: context)` | reference | component tags |
| `import CumulusView`; `Slot`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout` | type references | as above |

So the names *declared* inside the struct or its `render` body are exactly:
each prop label, `children`, `render`, `buffer`, `context`, `layout`. Type
names are referenced, not declared. That is the population the probe covers,
plus `self` (issue candidate), `renderedHTML` (the `Template` extension method
`Rendered` calls, `Sources/CumulusCore/Rendered.swift:22`), and a sample of
Swift keywords to see how the pre-existing keyword class behaves.

### Probe method (run 2026-09-22 on this worktree at `13ed6fa`, Swift 6.4)

Every template below was compiled with the built compiler and the generated
Swift type-checked against the built `CumulusView` module with a support file
declaring `Outer: Layout`, `Card: Layout`, `CtxSink(ctx: RenderContext)` and
`BufSink(buf: HTMLBuffer)`:

```
swift build --product cumulus-template-compiler   # Build complete (incremental)
.build/debug/cumulus-template-compiler <in>.html <out>.swift probe/<name>.html
swiftc -typecheck -swift-version 6 -I .build/debug Support.swift <out>.swift
```

Four shapes per label `X`: **bare** `@template(X: String)\n<p>{ X }</p>`;
**layout** `@template(X: String)\n@layout(Outer(title: X))\n<p>{ X }</p>`;
**component** `@template(X: String)\n<Card title={ X }>{ X }</Card>`;
**unused** `@template(X: String)\n<p>hi</p>`. Plus same-type shapes for the
two parameters, function-typed shapes for `render`, and a runtime run
(CumulusView sources compiled into one module with the generated code) where
type-checking alone could not answer.

### Evidence, trimmed

```
--- buffer (bare)            probe.bare-buffer.html:2:16: error: instance method 'text' requires that 'HTMLBuffer' conform to 'CustomStringConvertible'
--- buffer (layout)          probe.layout-buffer.html:2:35: error: cannot convert value of type 'HTMLBuffer' to expected argument type 'String'
                             probe.layout-buffer.html:3:20: error: instance method 'text' requires that 'HTMLBuffer' conform to 'CustomStringConvertible'
--- buffer (component)       probe.component-buffer.html:2:21: error: cannot convert value of type 'HTMLBuffer' to expected argument type 'String'
--- buffer (attr only)       probe.buffer-attr-only.html:2:21: error: cannot convert value of type 'HTMLBuffer' to expected argument type 'String'
--- buffer (unused)          typecheck: OK      (nothing references it, so nothing notices)
--- buffer: HTMLBuffer, <BufSink buf={ buffer } />
                             typecheck: OK; generated `BufSink(buf: buffer)` names the *parameter*.
                             runtime: prop content "PROP", sink printed "[sink saw: \n]" — the render
                             parameter's bytes, not the prop's. Silent wrong value, no diagnostic.

--- context (bare)           probe.bare-context.html:2:16: error: instance method 'text' requires that 'RenderContext' conform to 'CustomStringConvertible'
--- context (layout)         probe.layout-context.html:2:35: error: cannot convert value of type 'RenderContext' to expected argument type 'String'
--- context (@layout only)   probe.context-layout-only.html:2:35: error: cannot convert value of type 'RenderContext' to expected argument type 'String'
--- context (component)      probe.component-context.html:2:21: error: cannot convert value of type 'RenderContext' to expected argument type 'String'
--- context (unused)         typecheck: OK
--- context: RenderContext, <CtxSink ctx={ context } />
                             typecheck: OK; generated `CtxSink(ctx: context).render(into: &buffer, context: context)`
                             — the parameter both times; the prop is dead. (RenderContext has no fields
                             today, so the two values are indistinguishable at runtime, but the emitted
                             Swift shows which one is passed.)

--- render (bare/layout/component/unused)                          typecheck: OK, all four
--- render: @Sendable (Int) -> String, { render(3) }, @layout(Outer(title: render(3))), <Card title={ render(1) }>
                                                                   typecheck: OK
--- render: String, children: Slot, { render } @children           typecheck: OK (Layout conformance holds)
--- runtime: ProbeBareRender(render: "x").renderedHTML()            → "<p>x</p>"
             ProbeFnRenderLayout(render: { "f\($0)" }).renderedHTML() → "f3\n\nf1f3" (correct)
             ProbeRenderSlot(render: "r", children: …).renderedHTML() → "<p>r</p><i>kid</i>"
             A stored property `render` and the method `render(into:context:)` coexist: different
             full names, and the protocol witness still resolves. No collision.

--- self (bare/unused)       probe.lower-self-bare.html:1:9: error: keyword 'self' cannot be used as an identifier here
                             probe.lower-self-unused.html:1:9: error: keyword 'self' cannot be used as an identifier here
                             (reported on the template's header line via the prop's #sourceLocation pragma)
--- `self` (backticked)      template compiler: 1:11: error: Malformed '@template' prop '`self`: String' — write 'label: Type'
                             (TemplateProp.isIdentifier admits no backtick, so an escaped label cannot be declared today)
--- Self / init / in / Type  same class: "keyword 'Self' cannot be used as an identifier here",
                             "keyword 'init' …", "keyword 'in' …",
                             "type member must not be named 'Type', since it would conflict with the 'foo.Type' expression"
                             — all at the template's line 1.

--- renderedHTML (bare)      typecheck: OK; runtime ProbeRenderedHTMLBare(renderedHTML: "x").renderedHTML() → "<p>x</p>"
--- HTMLBuffer / RenderContext / Template / Layout (as labels, all shapes)   typecheck: OK — type positions ignore members
--- Slot (layout)            out/layout-Slot.swift:14:27: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'
--- Slot (component)         probe.component-Slot.html:2:37: same message
--- Slot (bare/unused)       typecheck: OK
```

### The decision

| Name | Verdict | Why |
|---|---|---|
| `buffer` | **in** | Declared as `render`'s `inout HTMLBuffer` parameter (and again by every `Slot { buffer, context in` closure) in every template; the prop is unreachable inside the body. Type mismatch → Swift error on the template line; same type → **silently passes the render buffer instead of the prop**. Exactly `layout`'s class, and worse. |
| `context` | **in** | Declared as `render`'s `RenderContext` parameter in every template; same shadowing, same silent same-type case (the generated `CtxSink(ctx: context)` names the parameter). |
| `render` | **out** | No collision in any shape, including a function-typed prop called from `{ }` and a `Layout`-conforming template: Swift's name for the method is `render(into:context:)`, which does not clash with a property named `render`, and the protocol witness still resolves. Refusing it would ban a legal, working label (the existing `TemplatePropTests.splitsTheIssueExample` and the `parseList` doc comment use `render:` as an example prop on purpose). |
| `self` | **out** | Not a name generated code declares — a Swift keyword. `let self: String` is already refused by swiftc with a clear message ("keyword 'self' cannot be used as an identifier here") at the template's header line, in every shape, including a template that never references it. A backticked `` `self` `` cannot be declared today either (`isIdentifier` refuses it as malformed). Reserving `self` alone would misrepresent the class: `Self`, `init`, `in`, `Type` and every other keyword behave identically. Owning keywords is a separate, whole-class decision — see Non-Goals. |
| `Slot` | out (noted) | Collides only when a `Slot { … }` closure is emitted (`@layout`, component bodies), and it is a *type reference*, not a declaration, so it is outside this issue's class; an upper-camel prop label is not a name anyone writes (swift-format's `AlwaysUseLowerCamelCase` would flag the same in hand-written Swift). Recorded so nobody re-probes it; a maintainer may file it if a real template ever hits it. |
| `renderedHTML`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout` | out | No collision. |
| `children`, `layout` | already in | Unchanged; messages stay byte-identical. |

**Reserved set after this issue: `children` (typed `Slot` only), `layout`,
`buffer`, `context`.**

**Message truth conditions.** Both new messages assert that the generated
template's `render(into:context:)` takes a parameter of that name and that
a prop of that name would be shadowed inside the body. The signature is
emitted unconditionally (`TemplateCodegen.swift:250`), so both clauses are
true for every template shape — headerless, bare, `@layout`, component, and
unused — and the remedy ("rename the prop") always works. Derived from the
emitter, not sampled.

## Milestone

M0 — template compiler (PRD §5, "Template compiler handles the locked
syntax end-to-end with golden tests"; PRD §6 names diagnostics as part of
the critical path). The Prose need is the one #6 established for `layout`:
every Prose page renders through a layout, so a prop shadowed by the
generated `render` is a confusing Swift error on a page line, or — with the
same-type case shown above — a silently wrong render. The M0 ledger row this
ticks is `docs/issues/m0/README.md:122`:
`- [ ] #43 — Reserve the prop names generated code uses: buffer, context, render, self (from #6; before #7)`.

## ADR Coverage

**No new API surface; no ADR and no amendment to 0002 or 0004 is needed.**
This adds no syntax, type or signature: it refuses two already-expressible
header labels with a template-compiler message, exactly as #6 did for
`layout` without an ADR, and as the #5 gates repeatedly ruled for compiler
refusals of expressible markup ("covered by 0002's escaping policy, no ADR").
ADR 0004 already records `children` as a reserved prop name; ADR 0002 says
nothing about header labels and does not need to.

**The Notes' "extends-0004 record"** is the record the #6 plan recommended
(`docs/plans/issue-6.md:541-568`): one short `000N — Where @children is refused, and what the generated struct reserves · extends 0004 (does not supersede it)` covering the `@children` placement rule
and the reserved names. It was not written in #42 and no issue tracks it.
It is **not in scope here and not a blocker**: a docs record that
transcribes rules the compiler already enforces, which under the settled
amendment form (`docs/adr/README.md`: accepted records are never edited; an
addendum is a new record) needs no `/design-api`. Recommend the orchestrator
file it as a separate `kind:chore` docs issue; when it is written, the
reserved set it lists is the one settled above — `children` (as `Slot`),
`layout`, `buffer`, `context` — with `render` and `self` recorded as
deliberately out. The conventions skill (which this issue does update) is
the developer-facing statement of the set in the meantime.

## Files to Touch

- `Sources/CumulusTemplates/TemplateProp.swift` — `reservedLabels` becomes `["layout", "buffer", "context"]`; its `///` (and the type's header comment "Two labels are reserved…") name all four reserved labels and say `buffer`/`context` are `render(into:context:)`'s parameters.
- `Sources/CumulusTemplates/ParseError.swift` — `reservedPropName`'s `///` names the four labels; `message` gains label-specific reasons for `buffer` and `context` while the `children` and `layout` texts stay byte-identical (see step 2 for the shape).
- `Sources/CumulusTemplates/TemplateCodegen.swift` — the `run()` comment beside `Slot { buffer, context in` ("The closure's parameters shadow `render`'s own on purpose", `:252-254`) gains one clause noting the parser reserves both labels so no prop is behind the shadow; no code change.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — new cases for `buffer` and `context` (any type, including their own `HTMLBuffer`/`RenderContext`); `splitsTheIssueExample` keeps `render:` — it now doubles as the proof that `render` stays legal, add a one-line comment saying so.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — in `@Suite("Parser errors")`, beside `aLayoutPropIsReserved`, one test pinning the two new messages' content (label, `render(into:context:)`, "rename") through the real parser.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-reserved-buffer-name/{input.html,expected.diagnostics}` — new diagnostic fixture.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-reserved-context-name/{input.html,expected.diagnostics}` — new diagnostic fixture.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — the "Slots" paragraph (`:99-103`) lists the two new fixtures beside `diagnostic-reserved-layout-name`, with the one-line reason.
- `.claude/skills/cumulus-conventions/SKILL.md` — `:131-132` "`children` and `layout` are reserved prop names" becomes the full set with the one-line reason, and a sentence that `render` is *not* reserved and Swift keywords are refused by Swift itself at the header line.
- `docs/issues/m0/README.md` — tick `:122` (#43) in the same PR.

No change to `Diagnostic`, the golden harness, `CumulusFixtures` views, or
the CLI's `AppTemplate` views (grep confirms no template in the repo declares
a `buffer`, `context`, `render` or `self` prop).

## Order of Operations

1. **Reserve the labels.** `TemplateProp.reservedLabels = ["layout", "buffer", "context"]`. Update the two doc comments in that file. Verify: `swift test --filter CumulusTemplatesTests.TemplatePropTests` still green (no existing test declares either label).
2. **Messages.** In `ParseError.message`, keep the `children` arm verbatim. Restructure the remaining `reservedPropName` arm so the sentence frame is shared and the reason clause is chosen by label — e.g. `"'\(label)' is a reserved prop name — the generated template uses it for \(reason), so a prop of that name would be shadowed inside the body; rename the prop"` with `reason` = `the value of its @layout(…)` for `layout` (this reproduces today's text **byte for byte** — diff it), `the HTML buffer its render(into:context:) writes to` for `buffer`, and `the RenderContext its render(into:context:) receives` for `context`. Exhaustiveness: the last arm must still handle an arbitrary label (Swift requires it); fall through to the `layout` wording only for `layout`, and make any other label impossible by construction (`reservedLabels` and the reason table must agree — say so in a comment, or derive the arm from one table). Verify: `diagnostic-reserved-layout-name` and `-children-name` pass untouched under `swift test --filter CumulusTemplatesTests.GoldenTests`.
3. **Unit tests.** `TemplatePropTests`: `bufferAndContextAreReservedForRendersParameters` (or two cases) asserting `error("buffer: String") == .reservedPropName(label: "buffer", position: Self.origin)`, the same for `"buffer: HTMLBuffer"`, `"context: String"`, `"context: RenderContext"`; and that a label that merely *contains* the word (`bufferSize: Int`, `contextName: String`) still parses. `ParserTests` (`Parser errors`): a parameterized test over `buffer`/`context` mirroring `aLayoutPropIsReserved` — full-template input `@template(buffer: String)\n<p>{ buffer }</p>`, position `1:11`, message contains `'buffer'`, `render(into:context:)` and `rename`.
4. **Goldens.** Create the two fixture directories with `input.html` mirroring the `layout` fixture (`@template(buffer: String)\n<p>{ buffer }</p>`; same for `context`). Bless with `CUMULUS_UPDATE_GOLDENS=1 swift test --skip-build --filter CumulusTemplatesTests.GoldenTests` (after `swift build --build-tests`); update mode writes only `expected.diagnostics` for an error fixture (PR #67 rule) — confirm with `git status --porcelain` that nothing else moved, then read both files by hand: `diagnostic-reserved-buffer-name.html:1:11: error: …` with the caret under column 11.
5. **Docs.** Goldens README Slots paragraph; conventions skill; the `TemplateCodegen.run()` comment. Tick the M0 ledger box.
6. **Gate.** `swift format --in-place --recursive Sources Tests Plugins`, then `bin/check`; state the result in the PR body.

## Test Strategy

- **`TemplatePropTests`** (Swift Testing, `@Suite("Template props")`): the four refused spellings above plus the two "contains-the-word" positives. `splitsTheIssueExample` (unchanged) is the standing proof that `render` remains a legal label.
- **`ParserTests` / `@Suite("Parser errors")`**: message-content assertions through `Parser`, the way `aLayoutPropIsReserved` does — this is where message wording is pinned in this repo.
- **Goldens**: `diagnostic-reserved-buffer-name`, `diagnostic-reserved-context-name` — diagnostic-only fixtures (no stage files), per the README rule that every reachable error case has a `diagnostic-*` fixture. `diagnostic-reserved-layout-name` and `diagnostic-reserved-children-name` must be **byte-identical** after the change (acceptance criterion 3); `git diff --exit-code -- Tests/CumulusTemplatesTests/Goldens/diagnostic-reserved-{layout,children}-name` is the check.
- **No existing golden changes and no existing test changes**: no corpus template, `CumulusFixtures` view, or `AppTemplate` view declares any of the reserved labels (verified by grep), so the corpus is unaffected. Not a regression by construction.
- **Not added**: a `SourceLocationTests`-style swiftc run proving the *old* confusing error, or a runtime test of the silent same-type case — the refusal makes both unreachable, and the evidence lives in this plan.
- ODM/queue/generator suites are untouched; `bin/check` covers the rest.

## Non-Goals

- **Do not reserve `render` or `self`.** The probe shows `render` never collides; `self` (and every other Swift keyword) is already refused by swiftc with a clear message on the header line. If the maintainer wants template-compiler-owned keyword diagnostics, that is a whole-class decision ("refuse any Swift keyword as a prop label" — roughly 90 names, with `Type`/`Protocol` member-name rules on top) deserving its own issue; do not smuggle one keyword in here.
- **Do not reserve `Slot`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout`, `renderedHTML`** — type references and extension members do not collide (only `Slot` does, and only in the shapes recorded above); noted in Understanding so it is not re-probed.
- **Do not add a new `ParseError` case.** `reservedPropName(label:position:)` already carries the label; a `reservedParameterName` sibling would split one concept across two cases and two `position` arms for no reader's benefit.
- **Do not make the reservation conditional** (e.g. only when the template references the label). #6 Decision 4b settled unconditional reservation for `layout`; the unused-shape probe (`typecheck: OK`) shows why a conditional rule would be a trap.
- **Do not escape the generated parameters** (`render(into buffer_: …)`, `` `buffer` ``) to *allow* these labels. ADR 0004 pins `render(into: &buffer, context: context)` and `Slot { buffer, context in` textually; renaming the emitted locals would reopen every `expected.swift` in the corpus and the ADR for a label nobody needs.
- **Do not write the extends-0004 ADR record here.** Separate docs issue (ADR Coverage).
- **Do not touch `TemplateProp.isIdentifier`** (its over-strictness for non-letter heads is a known, separately filed matter — see the #7 amendments) or the `children` guard's ordering.
- **Do not rename the fixture family** (`diagnostic-reserved-*-name` is the established pattern; keep it).

## Risks

- **Message frame refactor vs. byte-identity.** The only real hazard is
  drifting the `layout` or `children` text while restructuring the switch;
  the goldens and `git diff --exit-code` on the two existing fixtures catch it
  mechanically. If the shared-frame refactor proves awkward, three literal
  arms (`children`, `buffer`, `context`, then the existing default) are
  equally acceptable — the criterion is the bytes, not the shape.
- **Reason-table / `reservedLabels` drift.** A future name added to
  `reservedLabels` without a reason arm would silently get the `layout`
  wording. Mitigate with a comment on both sites or, better, a single table
  the set is derived from; a unit test iterating `reservedLabels` and
  asserting each message mentions its own label is cheap insurance.
- **Golden blessing.** Update mode writes only `expected.diagnostics` for an
  error fixture (PR #67); run it with the exact type-name filter
  `CumulusTemplatesTests.GoldenTests` and inspect `git status` — a stray
  stage file beside a diagnostic fixture is the #36/#68 trap.
- No migrations, no data, no external dependencies, no plugin or CLI change.

## Complexity Assessment

**low** — two entries in a `Set`, two label-keyed message clauses, two
diagnostic goldens and a handful of unit tests on a mechanism that #6 built
and tested; the only judgement (which names to reserve) is settled above with
evidence, and it agrees with the issue's `complexity:low` label.

## Amendment (PR #70 review): fall-through guard and render comment

Two non-blocking findings from the review of PR #70 (branch
`issue-43-reserve-generated-prop-names`, `808c369`), folded into the open PR.
Everything above this line is the original plan and is unchanged; this is a
delta on top of the branch, not a replay.

### Finding 1 — `ParseError.message` falls through to the `layout` wording

**State at `808c369`.** `ParseError.swift:233-248`: the non-`children`
`reservedPropName` arm picks a `reason` by an inner `switch label` with
`"buffer"`, `"context"`, and a `default:` that returns the `layout` reason.
`TemplateProp.reservedLabels` (`TemplateProp.swift:166`) is
`["layout", "buffer", "context"]`. The two agree today, but a fourth label
added to the set without a `reason` arm would get "the generated template
uses it for the value of its @layout(…)" — a specific, false sentence — and
`grep -rn reservedLabels Tests` finds nothing that would notice.

**Chosen fix: the test, not the table.** Add one test that iterates
`TemplateProp.reservedLabels` and, for each label, parses `"\(label): String"`,
requires the thrown error to be `.reservedPropName(label:position:)`, and
asserts on the message: it contains `'\(label)'`, and it contains
`@layout(…)` **if and only if** `label == "layout"`. Reasoning:

- It is the smaller change: one test, no source edit, and the `children`
  and `layout` messages cannot move because no source moves — the goldens
  are untouched by construction, which is the criterion the review
  protects.
- It fails loudly in exactly the drift case: a new label with no reason arm
  hits `default:`, its message contains `@layout(…)`, and the iff assertion
  names the offending label in the failure.
- The table refactor (deriving `reservedLabels` from a `[label: reason]`
  dictionary) would make the mistake impossible rather than loud, but it
  moves the `layout` reason string out of `ParseError.message` into
  `TemplateProp`, splits one message across two files, and forces the
  `default:` arm to become a `fatalError`/`preconditionFailure` or an
  `Optional` unwrap — more code, and a source change to a file whose
  bytes the goldens pin. Not worth it for a three-entry set. Record this
  as the deliberate choice in the test's `///` so the next reviewer does not
  re-open it.

The `default:` arm and its comment stay as they are; the test is the guard
the comment promises.

### Finding 2 — the `splitsTheIssueExample` comment overstates what it proves

**State at `808c369`.** `TemplatePropTests.swift:33-35` says the test
"doubles as the standing proof that `render` stays a legal prop label: the
generated method's full name is `render(into:context:)`, which does not
collide with it." The test is `TemplateProp.parseList` only; it proves the
*parser* accepts `render` and says nothing about whether the generated Swift
compiles — which is the whole `render` decision.

**Chosen fix: both halves.** Reword the comment to claim only what the test
shows, and add the compile-level proof where a harness for it already
exists — `SourceLocationTests`, which builds a stub `CumulusView` module
(declaring `Template`, `Slot`, `Layout`, `render(into:context:)`) and runs
`swiftc` on generated code, skipping cleanly when `swiftc` is absent. The
review offered this option; it is cheap because every piece is already
there, and it protects the decision if codegen ever renames the method (the
exact event that would make `render` collide).

- **Comment** on `splitsTheIssueExample`: "`render` is deliberately not a
  reserved label; this test shows the parser accepts it, and
  `SourceLocationTests.aRenderPropCompilesAgainstTheGeneratedMethod`
  shows the generated Swift compiles beside `render(into:context:)`."
- **Test** in `SourceLocationTests`: `aRenderPropCompilesAgainstTheGeneratedMethod`,
  `.enabled(if: swiftcRuns, …)` like its neighbours. Template:
  `@template(render: String, children: Slot)\n<p>{ render }</p>@children` —
  one input that exercises the stored property `render`, its use in an
  interpolation, *and* `Layout` conformance (the witness for
  `render(into:context:)` must still resolve with a property of the same
  base name present). Assert the type-check **succeeds** (`status == 0`,
  with `stderr` in the failure message). This is the inverse of every
  existing case in the suite, so it needs a small helper: extract the
  shared "write generated + models + stub, build the stub module, run
  `-typecheck`" body of `expectTypeError` into a private
  `typecheck(_ template: String) throws -> (status: Int32, stderr: String)`
  and have `expectTypeError` call it; the new test calls it and expects
  `status == 0`. `models.swift` is written unchanged (the template does
  not reference `Post`/`Card`/`Divider`; an unused model is harmless).
  Do not touch `compileToObjects` — its hard-coded source is the `#fileID`
  pin's business.

The suite's header comment ("`CumulusView` is a stub module here on
purpose…") still holds: the property under test is name resolution inside
the generated struct, which the stub's `Template`/`Layout` declarations
reproduce exactly. If a reader might wonder why a *positive* case sits in a
suite named for `#sourceLocation`, add one sentence to the suite's `///`:
it is also where generated code is handed to `swiftc`, so positive
"this shape compiles" pins for compiler decisions live here too.

### Files to touch

- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — new
  `everyReservedLabelGetsItsOwnReason` test iterating
  `TemplateProp.reservedLabels` (accessible via `@testable`), with a `///`
  naming the table refactor as the considered-and-declined alternative;
  reword the `splitsTheIssueExample` `///` as above.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — extract
  `typecheck(_:)` from `expectTypeError`; add
  `aRenderPropCompilesAgainstTheGeneratedMethod`; one sentence in the suite
  `///`.
- Nothing under `Sources/`, `Goldens/`, `SKILL.md` or `docs/issues/` changes.
  (Review non-blocking 3, 4, 5 and 6 are not taken here: 3 is "leave it";
  4 is the orchestrator's docs issue per ADR Coverage above; 5 is a one-word
  nit the maintainer may fold in or not; 6 is memory ownership.)

### Order of steps

1. Add `everyReservedLabelGetsItsOwnReason` to `TemplatePropTests`. Verify
   it passes: `swift test --filter CumulusTemplatesTests.TemplatePropTests`.
   Then prove it bites: temporarily add `"probe"` to `reservedLabels`, rerun,
   confirm the failure message names `probe` and quotes a message containing
   `@layout(…)`; revert. Do not commit the probe.
2. Reword the `splitsTheIssueExample` comment.
3. In `SourceLocationTests`, extract `typecheck(_:)`; rerun the suite to
   confirm every existing negative case still passes unchanged
   (`swift test --filter CumulusTemplatesTests.SourceLocationTests`).
4. Add `aRenderPropCompilesAgainstTheGeneratedMethod`; rerun and confirm
   `status == 0` with empty `stderr`. A positive pin cannot be made to
   "bite" from the template side (every colliding label is refused by the
   parser before swiftc runs), so its bite check is the same one the
   suite's positive `#fileID` case relies on: the failure message prints
   `stderr`, and the pre-#43 collision (`@template(buffer: String)` with
   `reservedLabels` temporarily emptied) can be run once by hand through
   the new `typecheck(_:)` helper to see a non-zero status — do that once,
   quote it in the PR comment, and do not commit it.
5. `swift format --in-place --recursive Sources Tests Plugins`; `bin/check`;
   amend the PR body with the result and a line per finding.

### Verification

- `swift test --filter CumulusTemplatesTests` green; `bin/check` green.
- `git diff origin/master...HEAD --name-status -- Tests/CumulusTemplatesTests/Goldens`
  still shows only `README.md` modified plus the four new
  `diagnostic-reserved-{buffer,context}-name` files — the two existing
  reserved-name goldens are byte-identical (criterion 3 of the issue,
  re-checked after this amendment because nothing in `Sources/` moved).
- Step 1's revert-after-probe is the evidence that finding 1 is closed:
  quote the failure line in the PR comment that answers the review.

### Non-goals (amendment)

- No `[label: reason]` table, no change to `ParseError.swift` or
  `TemplateProp.swift` (reasoning under Finding 1).
- No new harness: the `render` compile pin reuses `SourceLocationTests`'s
  stub module and `swiftc` runner; no `CumulusViewTests/CompiledGoldens`
  entry (that corpus mirrors goldens, and `render` has no golden on
  purpose — it is not a diagnostic and needs no `expected.swift`).
- No test for `self`/keyword labels: swiftc owns that class (Understanding).

### Complexity (amendment)

**low** — two tests and one helper extraction in existing suites; no source
or golden changes.
