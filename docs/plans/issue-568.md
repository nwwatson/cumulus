# Issue #568: View: TurboStream.remove action (per ADR 0063; pulled by #466)

Planned on branch `issue-568-turbostream-remove`, cut from origin/master at
`1e478ea`.

## Understanding

`TurboStream` (CumulusView) has three factories: `append(_:_:)`,
`append(_:text:)` and `replace(_:_:)`. The AI chat port (#466) needs a fourth.
Prose's answer to a sent chat message is
`prose-rails/app/views/admin/ai/messages/create.turbo_stream.erb`:

```erb
<%# Remove empty state if present %>
<%= turbo_stream.remove "ai-empty-state" %>

<%# Append user message %>
<%= turbo_stream.append "ai-messages" do %>
  <%= render "admin/ai/messages/message", message: @message %>
<% end %>
```

Read from the Prose source, not the issue summary:

- The target is a plain string id. Prose's other `remove`
  (`admin/subscriber_labelings_controller.rb:24`) passes a record, which
  turbo-rails turns into a `dom_id`. ADR 0063 decision 1 already settles that
  the target is a `String` and there is no `dom_id` helper, so this issue adds
  one `String` factory only.
- "If present": the element may be absent (the second message of a chat).
  Turbo's `remove` is `this.targetElements.forEach(e => e.remove())` in the
  vendored 8.0.23 (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`),
  so a missing target is a no-op and it never reads a `<template>`. Nothing
  on the server needs to know whether the element exists.
- turbo-rails renders it as
  `<turbo-stream action="remove" target="ai-empty-state"></turbo-stream>`,
  with no `<template>` child. The issue asks for the same bytes.

What changes:

1. `TurboStream.remove(_ target: String) -> TurboStream`, rendering
   `<turbo-stream action="remove" target="…"></turbo-stream>` with the target
   attribute-escaped.
2. `RenderedTurboStreams` (CumulusTesting) reads that element back. Today its
   scanner requires `"><template>` after the target, so any body holding a
   `remove` throws. This is the only behavioural work outside CumulusView.
3. `FormOutcome.stream` and `streams.broadcast(to:_:)` both call
   `TurboStream.render(into:context:)` in a loop and need **no source change**;
   the criterion "works both as a stream response and in a broadcast" is met
   by tests, not by new code.

One decision the issue leaves open, settled here: **what `html` a read-back
`remove` carries.** The element type stays
`(action: String, target: String, html: String)`; a `remove` reads back with
`html == ""`. Changing the tuple (an optional `html`, a fourth field) would
break every existing test that reads `streams[0].html` and is not needed: a
test tells a `remove` from an empty `append` by `action`.

A second decision: **the reader ties the shape to the action.** After the
target, the scanner expects `"></turbo-stream>` when the action is `remove`
and `"><template>` otherwise. So a `remove` that carries a `<template>` and
an `append` with none both still throw. That keeps the type's documented
contract ("reads the markup `TurboStream` writes and nothing else") and
leaves every existing error case unchanged.

The issue is implementable as written. No prerequisite is missing.

## Milestone

**M5** (docs/PRD.md §5). The Prose need: the admin AI chat (#466, draft 39)
removes the `ai-empty-state` placeholder when the first message is sent
(`create.turbo_stream.erb:2`). #466 is blocked on this; without it the port
would need a workaround in prose-swift.

## ADR Coverage

**ADR 0063, decision 1** covers it: "`remove`, `prepend`, `update`, `before`
and `after` are added when a port pulls one; each is one more case with the
same rendering." The ADR's own survey lists Prose's two `remove`s as M5 work.
No new ADR and no `/design-api` run.

Two details go slightly past the ADR's sentence and are implementation
facts, not new API design:

- "The same rendering" is true of the opening tag and the escaped target; a
  `remove` has no `<template>`, as in turbo-rails. The issue's first
  acceptance criterion states this, so it is specified.
- ADR 0063 decision 7 describes `RenderedTurboStreams` as reading back
  `(action, target, html)`. That shape is kept; `html` is `""` for `remove`.

ADR 0071 (broadcasts) needs nothing: decision 7 there constrains *content*
(no raw-HTML factory, text is escaped), and `remove` carries no content.

Do **not** edit ADR 0063 or 0071 (accepted ADRs are not edited;
`docs/adr/README.md`). The PR body cites decision 1.

## Files to Touch

- `Sources/CumulusView/TurboStream.swift` — add the `remove` case to the
  private `Action` enum, make the stored content optional
  (`(any Template)?`, `nil` only for `remove`), add
  `public static func remove(_ target: String) -> TurboStream` with `///`
  docs naming `turbo_stream.remove(target)`, and make `render` write
  `"></turbo-stream>` after the escaped target when there is no content.
  Update the type's doc comment: its last paragraph says "Only `append` and
  `replace`, the two actions M4 uses"; the `render` doc comment describes one
  shape and must describe both.
- `Sources/CumulusTesting/RenderedTurboStreams.swift` — the scanner branches
  on the action after reading the target: `remove` expects
  `"></turbo-stream>` and yields `html: ""`; every other action takes today's
  path unchanged. Update the type's doc comment (the "Each element is…" and
  "The body is zero or more…" paragraphs) to say a `remove` has no
  `<template>` and reads back with an empty `html`. No public name or
  signature changes.
- `Tests/CumulusViewTests/TurboStreamTests.swift` — rendering cases for
  `remove` (listed in Test Strategy).
- `Tests/CumulusCoreTests/RenderedTurboStreamsTests.swift` — read-back cases
  and new rows in the "not streams throws" argument list.
- `Tests/CumulusCoreTests/TurboStreamOutcomeTests.swift` — one new `kind` in
  the private `ShoutsController.create` switch and one test: `remove` in a
  stream response.
- `Tests/CumulusCoreTests/BroadcastsTests.swift` — one test: `remove` through
  `streams.broadcast(to:_:)`, read with `streams.record`.
- `.claude/skills/cumulus-conventions/SKILL.md` — line 659 says "Only
  `TurboStream.append(_:_:)` and `.replace(_:_:)`"; name `.remove(_:)` too
  and say it reads back with an empty `html`. This file is the app-facing
  documentation, so the sentence would otherwise be false.
- `docs/issues/m5/README.md` — add and tick a box for #568 (it has none):
  under "Wave 2: framework builds", after the #548 line, in the same form as
  its neighbours:
  `- [x] #568 — Gap: \`TurboStream.remove\` (ADR 0063 decision 1; found planning #466; blocks #466)`.
  In the dependency table near the end of the file, the row
  `| 39 | #466 | #433, #440, #447 |` gains `#568`.
- `docs/plans/issue-568.md` — this plan (already written).

Files read and deliberately **not** touched: `Sources/CumulusCore/FormOutcome.swift`
(`streamResponse` loops over `render`), `Sources/CumulusCore/Streams/Streams.swift`
(`broadcast` does the same), `Sources/CumulusCore/Streams/ServerSentEvents.swift`
(frames whatever HTML it is given), `Sources/CumulusTesting/StreamRecording.swift`
(`received()` joins messages and hands them to `RenderedTurboStreams`),
`Tests/CumulusDataTests/PublicTypeNameTests.swift` (no new public type).

## Order of Operations

0. `git fetch origin && git rebase origin/master` on
   `issue-568-turbostream-remove`. Work only in the worktree; never in the
   shared checkout `/Users/nwwatson/Projects/full-stack-vapor/cumulus`.
1. **Render.** In `TurboStream.swift`: add `case remove` to `Action`; change
   `content` to `(any Template)?` and the private initializer to match; add
   the `remove(_:)` factory; in `render`, add the `remove` opening literal
   (`<turbo-stream action="remove" target="`) to the `switch`, then after
   `buffer.escaped(target)` write `"></turbo-stream>` and return when content
   is `nil`, otherwise today's `"><template>` … `</template></turbo-stream>`.
   Keep the `switch` exhaustive with no `default`, so a later action is a
   compile error until it is given a literal. Verify:
   `swift build --target CumulusView`.
2. **Render tests.** Add the `TurboStreamTests` cases. Verify:
   `swift test --filter TurboStreamTests`.
3. **Read-back.** In `TurboStreamScanner.scan()`: after the target is read,
   `if action == "remove"` expect a new literal `"></turbo-stream>` and append
   `(action, target, "")`; else run the existing four lines. Add the literal
   as a `private static let` beside the others. The existing `expect` helper
   already gives the right errors: a body cut short inside the literal is
   `.unterminated`, anything else is `.unexpected` with the byte offset.
4. **Read-back tests.** Add the `RenderedTurboStreamsTests` cases. Verify:
   `swift test --filter RenderedTurboStreamsTests`.
5. **Stream response test.** Add `case "remove"` to `ShoutsController.create`
   returning
   `.stream(.remove("shout_empty"), .append("shouts", ShoutRow(text: "hi")), orRedirect: RoutePath("/page"))`
   and the test. Verify: `swift test --filter TurboStreamOutcomeTests`.
6. **Broadcast test.** Add the `BroadcastsTests` case. Verify:
   `swift test --filter BroadcastsTests`.
7. **Docs.** The two doc comments (steps 1 and 3 may already have done
   them), SKILL.md line 659, and the M5 ledger box plus the table row.
8. `swift format --in-place` on the touched Swift files, then the gate:
   `bin/check`, with the test Mongo on the shared `cumulus-test-mongo`
   container (`CUMULUS_TEST_MONGO_URL` as that container is configured;
   default `mongodb://localhost:27017/cumulus_test`). State the result in the
   PR body. The CLI generator is not touched, so the
   `CUMULUS_GENERATOR_BUILD=1` run is not needed.

## Test Strategy

All Swift Testing; no goldens (the template compiler is untouched), no Mongo
(these four suites need none; `bin/check` as a whole uses the shared test
container). No existing test or golden changes meaning: every current case
keeps passing unmodified, because non-`remove` actions take the old path.

**`TurboStreamTests`** (`Tests/CumulusViewTests/TurboStreamTests.swift`,
suite "TurboStream"), using the file's existing `rendered(_:)` helper and
`Row`:

- `removeRendersWithNoTemplate` — "remove renders a turbo-stream element with
  no template":
  `rendered(.remove("ai-empty-state")) == #"<turbo-stream action="remove" target="ai-empty-state"></turbo-stream>"#`.
  A whole-string comparison, so it also proves there is no `<template>`.
- `removeTargetIsAttributeEscaped` — "remove's target is attribute-escaped":
  `rendered(.remove(#"a"b<c&d"#)) == #"<turbo-stream action="remove" target="a&quot;b&lt;c&amp;d"></turbo-stream>"#`
  (the same input the existing `targetIsAttributeEscaped` uses for `append`).
- `removeRendersInOrderWithOthers` — "a remove and an append render back to
  back, in order": `rendered(.remove("e"), .append("a", Row(text: "1")))`
  equals the two elements concatenated. This is the issue's own example
  shape.

**`RenderedTurboStreamsTests`** (`Tests/CumulusCoreTests/RenderedTurboStreamsTests.swift`,
suite "RenderedTurboStreams"), using the file's `rendered(_:)` and `Markup`:

- `removeReadsBack` — "a remove reads back as its action and target, with
  empty html": one `.remove("ai-empty-state")`; `count == 1`,
  `action == "remove"`, `target == "ai-empty-state"`, `html == ""`.
- `removeAmongOthers` — "a remove between other streams reads back in
  order": `rendered(.append("a", Markup("<li>1</li>")), .remove("e"), .replace("b", Markup("<p>2</p>")))`;
  actions `["append", "remove", "replace"]`, targets `["a", "e", "b"]`, html
  `["<li>1</li>", "", "<p>2</p>"]`. Putting the `remove` in the middle proves
  the scanner resumes at the right byte on both sides; a body ending in a
  `remove` is covered by `removeReadsBack`.
- `removeEscapedTargetIsDecoded` — "a remove's escaped target is decoded":
  `.remove(#"a"b<c&d'e>"#)` reads back with that exact target.
- New rows in the existing `notStreamsThrows` argument list:
  - `#"<turbo-stream action="remove" target="a"><template>x</template></turbo-stream>"#`
    (a `remove` with a template is not what `TurboStream` writes);
  - `#"<turbo-stream action="append" target="a"></turbo-stream>"#`
    (a template-less element is only a `remove`);
  - `#"<turbo-stream action="remove" target="a">"#` (cut short);
  - `#"<turbo-stream action="remove" target="a"></turbo-stream>tail"#`.

  The second row is the pin for the "shape tied to action" decision: an
  implementation that accepted a missing template for any action would pass
  everything else and fail only there.

**`TurboStreamOutcomeTests`** (`Tests/CumulusCoreTests/TurboStreamOutcomeTests.swift`,
suite "FormOutcome.stream"):

- `streamAnswersARemove` — "a remove in a stream answer reaches the body
  before the stream that follows it": inside `withShoutApp`, get a
  `formTokenBrowser`, `POST /shouts?kind=remove` with
  `browser.turboStreamHeaders`; expect status 200, the raw header
  `text/vnd.turbo-stream.html; charset=utf-8`, and
  `RenderedTurboStreams(response.body.string)` with actions
  `["remove", "append"]`, targets `["shout_empty", "shouts"]`,
  `streams[0].html == ""`. Also assert the body `hasPrefix`
  `#"<turbo-stream action="remove" target="shout_empty"></turbo-stream>"#`,
  so the wire bytes are pinned independently of the reader. Then the same
  POST with `browser.headers` answers 303 to `/page` (the fallback is
  unchanged by the new action).

**`BroadcastsTests`** (`Tests/CumulusCoreTests/BroadcastsTests.swift`, suite
"Broadcasts"):

- `broadcastCarriesARemove` — "a broadcast carries a remove, read back from a
  recording": inside `withStreamApp`,
  `let recording = app.cumulus.streams.record(.alpha)`, then
  `app.cumulus.streams.broadcast(to: .alpha, .remove("gone"), .append("a", text: "x"))`
  and `try recording.received()`; actions `["remove", "append"]`, targets
  `["gone", "a"]`, html `["", "x"]`. Follow the file's rule stated at its
  top: concrete types only, names no other file in the target uses. If
  `withStreamApp` turns out not to support `record` + `broadcast` without a
  request (the existing `broadcastContextHasNoTokenOrImportmap` uses
  `withAssetsApp` instead), use the `openStreams` form of
  `broadcastReachesOnlyItsStream` and read `responses[0].parsed.streams()`;
  either satisfies the criterion.

`CumulusQueueTests` gets no case: that target does not link CumulusView and
the path under test is the same `broadcast` call.

**Mutants worth running once by hand** (each should fail a named test):
render writes `<template></template>` for `remove` → `removeRendersWithNoTemplate`;
render skips `escaped` for `remove` → `removeTargetIsAttributeEscaped`;
scanner accepts template-less for any action → the `append` row of
`notStreamsThrows`.

## Non-Goals

- **No other actions.** `prepend`, `update`, `before`, `after` wait for a
  port that pulls one (ADR 0063 decision 1). `refresh` and custom actions
  stay out.
- **No `dom_id` helper and no model overload** (`remove(post)`), even though
  Prose's second `remove` passes a record. ADR 0063 decision 1 rejects it.
- **No `targets:` (CSS selector) form** (`turbo_stream.remove_all`). Nothing
  in Prose uses it.
- **No change to the `RenderedTurboStreams` element type**: no optional
  `html`, no `hasTemplate` field, no typed action enum.
- **No refactor of `TurboStream` into a public enum or a case-per-action
  payload type.** One optional stored property is enough.
- **No edit to ADR 0063 or ADR 0071**, and no new ADR.
- **No change to `FormOutcome`, `Streams.broadcast`, `ServerSentEvents` or
  `StreamRecording`.**
- **No fixture-app use of `remove`** (`Sources/CumulusFixtures`): the fixture
  reminders flow has no element to remove, and inventing one is speculative.
- **No prose-swift change.** Using `.remove("ai-empty-state")` is #466's.
- **No scaffold or generator change**; generated code does not stream.

## Risks

- **Optional content and Swift 6.2.** `(any Template)?` in a `Sendable`
  struct is ordinary, but the repo has one known 6.2.4 compiler hang around
  existentials (`some` over a file-private type passed to an `any` route
  parameter, #194). This change does not touch that shape; the tests must
  keep using concrete return types in `CumulusCoreTests`, as the files
  already say. If a Linux check is wanted, a `swift:6.2-noble` container
  build of `CumulusView` and `CumulusTesting` is enough; it is not required
  by this plan.
- **Warnings are errors.** If the implementer unwraps content with a pattern
  that leaves an unused binding or an unreachable `default`, the build
  fails. Keep the `switch` on `Action` exhaustive.
- **`RenderedTurboStreams` doc comment drift.** The type's long comment
  states its grammar precisely and tests elsewhere rely on "anything else
  throws". Update the comment in the same commit as the scanner.
- **`html == ""` is ambiguous with an empty `append`** by that field alone.
  Accepted: `action` disambiguates, and the SKILL.md line says so.
- **Ledger merge conflicts.** `docs/issues/m5/README.md` is edited by most
  M5 PRs; rebase (step 0) before editing it and keep the edit to two lines.

## Complexity Assessment

**low** — one enum case, one factory and one render branch in CumulusView,
one branch in the test reader, and about ten small test cases; no new type,
no ADR, no Mongo, no generator or template-compiler work. Agrees with the
issue's `complexity:low` label.
