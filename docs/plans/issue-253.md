# Issue #253: Gap: `g scaffold --skip` writes `{ post.bodyHTML }` in a `<textarea>`, which compiles and renders raw when the model's field is `SafeHTML`

Planned 2026-12-08 against `origin/master` 276ca2f. Every "probed" claim below
was run that day on Swift 6.4 (macOS) in a scratch app made by this worktree's
`cumulus new` + `g scaffold`; the swiftc wording was also run on 6.2.4
(`swift:6.2-noble`).

## Understanding

`cumulus g scaffold` types a `text` (and a `string`) field as `String` and
writes `{ post.body }` into the fields component. With `--skip` over an
existing model whose field is `SafeHTML`, that line still compiles, because
`HTMLBuffer.text` has a `SafeHTML` overload that writes the value raw. Inside
a `<textarea>` a stored `</textarea>` then ends the box (ADR 0028 decision 6).
ADR 0033 promises "a compile error at each place the existing model differs";
this is the one place where nothing fails.

The fix is in the generated spelling only: the form control states the type
the spec gave it, with a Swift coercion.

| Spec | Today | Planned |
|---|---|---|
| `body:text` | `{ post.body }</textarea>` | `{ post.body as String }</textarea>` |
| `notes:text?` | `{ post.notes }</textarea>` | `{ post.notes as String? }</textarea>` |
| `title:string` | `value={ post.title }` | `value={ post.title as String }` |
| `subtitle:string?` | `value={ post.subtitle }` | `value={ post.subtitle as String? }` |

Why the `string` input is in scope although the issue's criteria name only the
textarea: the compiler emits the same `buffer.text(expr)` for a quoted
attribute value (probed: `value={ post.title }` becomes
`buffer.raw("… value=\"")`, `buffer.text(post.title)`, `buffer.raw("\">")`).
A `SafeHTML` there is written raw too, and sanitized markup is full of `"`
(`<a href="…">`), so a `string` spec over a `SafeHTML` field is the same
breakout through the attribute. It is the same one-token change in the same
function, so leaving it out would leave a breakout open.

Probed facts the plan rests on:

1. **The template compiler passes the cast through unchanged.**
   `{ post.body as String }` compiles to `buffer.text(post.body as String)`,
   `{ post.notes as String? }` to `buffer.text(post.notes as String?)`, and
   `value={ post.title as String }` to `buffer.text(post.title as String)`
   between the quotes it adds. No compiler change is needed.
2. **A fresh scaffold with the new spelling builds and passes.** A scratch app
   with `Memo title:string body:text notes:text? --namespace admin`, the three
   printed steps applied and the fields component hand-edited to the planned
   output: `swift build --build-tests` printed no `warning:` or `error:` line
   (a same-type `as String` is not a warning; also clean under
   `-warnings-as-errors` on 6.4 and 6.2.4), and `swift test` passed 19 tests
   in 3 suites against a real MongoDB. Rendered HTML is byte-identical, so the
   generated tests need no change.
3. **A `SafeHTML` field fails at the generated line, and the diagnostic names
   the field.** With the model's `body: SafeHTML` and `notes: SafeHTML?`, and
   the other differences fixed by hand, the build fails with exactly:

   ```text
   components.admin.memo_fields.html:7:26: error: cannot convert value of type 'SafeHTML' to type 'String' in coercion
   17 |         buffer.text(memo.body as String)
   components.admin.memo_fields.html:11:26: error: cannot convert value of type 'SafeHTML?' to type 'String?' in coercion
   21 |         buffer.text(memo.notes as String?)
   ```

   - The location is the **`.html` source**, by the generated file's
     `#sourceLocation`: the file is the pragma name (dotted view path,
     `components.admin.memo_fields.html`, not a filesystem path) and the
     **line is the template's line** (7 is `{ memo.body as String }</textarea>`).
     The column (26) is the generated Swift's, as for every template
     diagnostic; never pin it.
   - The **field is named in the snippet**, which swiftc prints from the
     generated Swift (`buffer.text(memo.body as String)`), not in the message
     text. That is what "naming the field" means in the acceptance criteria.
   - The message wording is identical on 6.4 and 6.2.4.
   - On macOS the output carries ANSI colour codes even through a pipe, and
     one sits *inside* the snippet (`buffer.text(␛[4;39mmemo.body␛[0;0m as
     String)`). A test must strip `ESC [ … m` sequences before matching.
4. **swiftc reports in waves.** With the raw `--skip` result (nothing fixed),
   one build may show only the model's or `Draft`'s errors. In the probe the
   `Draft` errors and the two view errors arrived together, but the wave
   before them (a `.presence` on the `SafeHTML` field in the model) hid
   everything else. So a test that wants the view error deterministically
   must make it the *only* error left. That is also the #218 situation: the
   porter fixed what the compiler named and the textarea stayed silent.

## Milestone

M2 (admin CRUD, PRD §5). The Prose need is #218, the admin posts port, which
ran `cumulus g scaffold Post … bodyHTML:text … --namespace admin --skip` over
prose-swift's `Post` (`bodyHTML: SafeHTML`) and found this as divergence
row 11. Follow-up to #213; listed under it in `docs/issues/m2/README.md`.

## ADR Coverage

**No new API surface.** The change is the text of generated app files; no
framework type, function or CLI flag is added. `/design-api` is not needed.

One short **extends record** is still written in this PR, because accepted
ADRs are never edited (`docs/adr/README.md`) and two of them show the old
spelling: ADR 0033's `post_fields.html` sample and its type table, and
ADR 0028 decision 6, which names `{ post.bodyHTML.value }` as the fix a
developer now meets through a compile error. The precedent is ADR 0034
decision 3 ("`apply` assigns through `self`"), a generated-spelling change
recorded the same way.

- **Number: 0036**, not 0035. `0035-g-auth-extends-an-existing-current.md`
  exists on the open branches of PR #264 and PR #266. Re-check at
  implementation time with `ls docs/adr` and
  `git ls-tree -r --name-only origin/<branch> docs/adr` for each open PR
  branch; take the first number none of them uses.
- Header: `**Status:** accepted · <date> · extends 0033 (the type table; the
  fields-component sample; the `--skip` verdict) and 0028 (decision 6)`.
- Content (about 25 lines): the four-row table above; why (the `SafeHTML`
  overload makes the old line compile and render raw in a textarea and in a
  quoted attribute); what the developer sees (the diagnostic in fact 3, with
  the note that the field is in the snippet and the line is the template's);
  the fix they write (`{ post.bodyHTML.value }`, ADR 0028 decision 6); what
  is unchanged (the item component, `int`/`double`, see Non-Goals); rejected:
  a `String`-only helper function (new API for one generator) and escaping
  `SafeHTML` in textareas inside the compiler (changes ADR 0002's rule that
  the type decides).

## Files to Touch

- `Sources/cumulus/ScaffoldEmitter.swift` — in `control(_:)`, the `.string`
  and `.text` arms write `<value> as String` / `as String?` (the function's
  existing `optional` string gives the `?`); a `///` line on the function
  says why and cites the new ADR. Nothing else in the emitter changes.
- `Tests/CumulusCLITests/Goldens/scaffold-admin-post/app/views/components/admin/post_fields.html`
  — refreshed: `title` input and `body` textarea gain `as String`.
- `Tests/CumulusCLITests/Goldens/scaffold-admin-stock-item/app/views/components/admin/stock_item_fields.html`
  — refreshed: `title`, `sku` (`as String`), `subtitle` (`as String?`),
  `body` (`as String`), `notes` (`as String?`).
- `Tests/CumulusCLITests/Goldens/scaffold-gadget/app/views/components/gadget_fields.html`
  — refreshed: `name` input gains `as String`.
- `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift` — update the
  textarea pin in `fieldsMatchTheDraft`, add one emitter test, and add the
  `--skip` phase to the gated nested build (Test Strategy).
- `docs/adr/0036-scaffold-form-controls-state-their-type.md` — the extends
  record (ADR Coverage). File name may follow the number rule above.
- `docs/adr/README.md` — one index line for the new record.
- `docs/issues/m2/README.md` — tick `#253` (line 124) and nothing else.
- `.claude/agent-memory/issue-planner/` — already updated by the planner;
  stage those paths explicitly in the commit (the directory is versioned on
  purpose).

Not touched: `Sources/cumulus/AuthGenerator.swift`, `AuthTemplate*`
(PR #264 owns them), `Sources/CumulusTemplates/**`, `Sources/CumulusView/**`,
every other golden file (15 files across the three sets stay byte-identical),
prose-swift.

## Order of Operations

0. `git fetch origin && git rebase origin/master`. Confirm
   `Sources/cumulus/ScaffoldEmitter.swift` still has the `.text` arm reading
   `"{ \(value(field)) }</textarea>"` and that `docs/adr` has no 0036.
1. **Tests first.** In `GenerateScaffoldCommandTests.swift`:
   - change the last `#expect` of `fieldsMatchTheDraft` to
     `"<textarea id=\"body\" name=\"body\">\n{ stockItem.body as String }</textarea>"`;
   - add the emitter test `formControlsStateTheSpecType` (Test Strategy).
   Run `swift test --filter CumulusCLITests`: these two and the three
   `matchesTheGoldens` cases fail. That is the expected red.
2. **Emitter.** Edit the two arms of `control(_:)`. Verify:
   `swift test --filter CumulusCLITests` now fails only in
   `matchesTheGoldens`.
3. **Goldens.** `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusCLITests`,
   then unset the variable. `git status --short Tests/CumulusCLITests/Goldens`
   must list exactly the three `*_fields.html` files; `git diff` on them must
   show 2 + 5 + 1 changed lines, each differing only by ` as String` or
   ` as String?` before the closing ` }`. Read every hunk; put the hunk list
   in the PR body. Any other changed golden is a bug in step 2, not something
   to bless.
4. **Nested build.** Add the `--skip` phase to
   `generatedScaffoldBuildsAndItsTestsPass` (Test Strategy), then run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
   MongoDB up. Then the mutant check: put the old `.text` arm back, re-run
   only that test, confirm it fails with the "build succeeded" message, and
   restore. Record both runs in the PR body.
5. **ADR record** and its `docs/adr/README.md` index line.
6. **Ledger.** Tick `#253` in `docs/issues/m2/README.md`.
7. **Gate.** `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. State
   both results in the PR body. Commit message says it serves M2.

## Test Strategy

All in `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift`, suite
`cumulus g scaffold` (Swift Testing).

**Goldens (`matchesTheGoldens`, three sets).** Refreshed as in step 3. This is
a deliberate change of generated text, not a regression: the rendered HTML is
identical (probed), only the template source differs.

**Existing test changed.** `fieldsMatchTheDraft` pins the textarea's value
line; its string changes to the new spelling. The rest of the test (field
order against `Draft`) is untouched and must still pass.

**New emitter test** — `@Test("string and text controls state the spec's
type; the item component does not")`, `formControlsStateTheSpecType`, built
like `fieldsMatchTheDraft` from `["StockItem"] + Self.everyType`:

- `fieldsComponent()` contains each of
  `value={ stockItem.title as String }`,
  `value={ stockItem.subtitle as String? }`,
  `{ stockItem.body as String }</textarea>`,
  `{ stockItem.notes as String? }</textarea>`,
  `value={ stockItem.sku as String }`;
- `fieldsComponent()` contains ` as ` exactly five times (so `int`, `double`,
  `datetime` and `references` controls did not gain one);
- `itemComponent()` does not contain ` as `.

**Nested build, fresh scaffold (existing, gated by
`CUMULUS_GENERATOR_BUILD=1`).** `generatedScaffoldBuildsAndItsTestsPass`
already generates `StockItem` with every field type, lints, builds with
tests, and runs the generated suites against MongoDB. Unchanged assertions;
it now proves the new spelling compiles for `String` and `String?` in both
controls and that `Admin stock items`, `Admin stock item forms` and the other
suites still pass. This is acceptance criterion 2.

**Nested build, `--skip` over a `SafeHTML` model (new phase in the same
test).** A second cold build would cost about four minutes; a warm rebuild of
the same app costs seconds (4–15 s probed), so the phase runs at the end of
the existing test, in the same app. It must run **after** `swift test`,
because it leaves the app unbuildable: restructure the tail so the database
part is `if databaseReachable { … }` instead of `guard … else { return }`,
and call a private static helper (suggested name
`skipOverASafeHTMLModelFailsAtTheControl(app:)`) last. The helper:

1. Writes `app/models/Memo.swift` by hand, as an existing app would have it:
   `import CumulusData`, `import CumulusView`, `import Foundation`;
   `@Model("memos") struct Memo: Equatable` with `id: ObjectID`,
   `title: String`, `body: SafeHTML`, `notes: SafeHTML?`, `createdAt`,
   `updatedAt`; and an `extension Memo { init() }` that fills them
   (`body: SafeHTML(trusted: "")`, `notes: nil`). No `validations` on the
   `SafeHTML` fields. `import CumulusView` is required: nothing re-exports
   `SafeHTML`.
2. Runs `g scaffold Memo title:string body:text notes:text? --namespace admin
   --skip --directory <app>` through `GeneratorTestSupport.runCommand`, and
   checks `app/models/Memo.swift` still holds the hand-written bytes.
3. Makes the fixes ADR 0033 already forces by compile error, so the control
   is the only difference left: in `app/models/Memo+Draft.swift` replace
   `self.body = draft.body` with `self.body = SafeHTML(trusted: draft.body)`
   and `self.notes = draft.notes` with
   `self.notes = draft.notes.map { SafeHTML(trusted: $0) }`, and add
   `import CumulusView`. `#require` that each replaced string was present.
4. Runs `swift build --package-path <app>` — **without** `--build-tests`:
   the generated `AdminMemosTests.swift` builds `Memo.filled` from `String`s
   and cannot compile against this model, which is ADR 0033's promised error
   and not this issue's subject.
5. Expects, on the output with ANSI escapes stripped
   (`ESC [ digits-and-semicolons m`):
   - `build.status != 0`, with the failure message "the build succeeded: a
     SafeHTML field compiled inside the generated textarea";
   - `components.admin.memo_fields.html:<n>:` where `<n>` is computed in the
     test as the 1-based index of the line
     `{ memo.body as String }</textarea>` in the generated
     `app/views/components/admin/memo_fields.html`, and the same for
     `{ memo.notes as String? }</textarea>`;
   - `cannot convert value of type 'SafeHTML' to type 'String' in coercion`
     and `cannot convert value of type 'SafeHTML?' to type 'String?' in
     coercion`;
   - `buffer.text(memo.body as String)` and
     `buffer.text(memo.notes as String?)` — the field, named;
   - the count of lines containing `: error: ` that do not start with
     `components.admin.memo_fields.html:` is zero (the control is the only
     thing failing; the `error: Build failed` summary line has no
     `: error: `, check that against the real output and loosen the filter,
     not the intent, if the backend prints another summary).

   The `title` input needs no failing case of its own: the two textareas pin
   the mechanism, and the emitter test pins that the input uses it.

**Mutant check (run once by the implementer, not committed).** With the old
`.text` arm restored, the new phase must fail on `build.status != 0`. Before
this change the step-4 build succeeds; that is the bug.

**Linux.** `CumulusCLITests` runs on Linux, and CI is disabled. The wording
was probed identical on 6.2.4. If Docker is reachable, run the gated test
once in `swift:6.2-noble` on its native filesystem (pipe `git archive` in;
MongoDB at `host.docker.internal`) and say so in the PR body; if not, say it
was not run. A clean container build may print the harmless
`Internal Error: dataCorrupted … "Corrupted JSON"` line (ADR 0017).

## Non-Goals

- **The item component stays `{ post.body }`.** It writes into element text
  on the show and index pages. For a `SafeHTML` field raw output there is
  what the type means (ADR 0002), and the markup cannot break out of
  anything. A cast would turn a correct page into a compile error.
- **`int` and `double` inputs stay `value={ post.quantity }`.** A field
  holding markup is spec'd `text` or `string`; nobody specs `int` over a
  `SafeHTML` field, and any other mismatched type is escaped. `datetime`,
  `references` and `bool` already fail to compile against `SafeHTML`
  (`.datetimeLocal`, `.hexString`, `@if`).
- **No template-compiler or `HTMLBuffer` change.** Refusing or escaping
  `SafeHTML` inside `<textarea>` or an attribute value in the framework would
  protect hand-written templates too, but it changes ADR 0002/0005 behaviour
  and needs `/design-api`. Suggest a follow-up issue: "`SafeHTML` in a
  `<textarea>` or a quoted attribute value is written raw (hand-written
  templates)". Do not file it from this PR without asking.
- **No `String`-only helper** (`context.plain(…)`, a `textareaValue`
  function): new API for one generator.
- **No edit to ADR 0033 or ADR 0028.** The extends record carries the change.
- **No `AuthGenerator` / `AuthTemplate` change** (PR #264), although
  `form_errors.html` is shared: it has no field interpolation.
- **No prose-swift change.** Its fields component already writes
  `{ post.bodyHTML.value }` and pins it with a `RenderedForm` test.
- **No comment in the generated `.html`** explaining the cast: an HTML
  comment ships to the browser.
- **No new golden set** for the `--skip` case: the generated text does not
  depend on the model on disk; the nested build is the proof.

## Risks

- **Error waves.** If the hand-written model or the `Draft` fix in the new
  phase has a mistake, swiftc may report only that and the test fails on the
  "only error" count with a clear output. Keep the model minimal as listed.
- **ANSI codes.** Matching unstripped output fails on macOS (a code sits
  inside the snippet). `NO_COLOR=1 TERM=dumb` also removed them in the probe,
  but stripping in the test does not depend on the backend honouring it.
- **Build backend differences.** macOS 6.4 builds through the SwiftBuild
  backend (`builtin-SwiftPerFileCompile` lines); 6.2 on Linux uses the native
  one. The assertions use only swiftc's own text, which both print.
- **ADR number race** with PR #264/#266 (0035). Take 0036 or the next free
  one at implementation time.
- **Nested build time.** The gated test grows by one scaffold run and one
  warm, failing `swift build` (seconds). Its `≈4 min` note stays true.
- **Readers of generated apps** now see `as String` in the form. The ADR
  record and the `///` on `control(_:)` are where that is explained.

## Complexity Assessment

low — a two-arm change in one emitter function with three one-file golden
refreshes; the only real work is the gated `--skip` build phase, whose model
text, fixes, expected diagnostics and timings were all probed for this plan.
