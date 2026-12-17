# Issue #527: Testing: RenderedForm reads a multipart/form-data form with a file input

## Understanding

`RenderedForm` (CumulusTesting) reads one form of a rendered page as a
browser would submit it, so a round-trip test catches a misspelt field
name (ADR 0028 decision 2). Today it throws `.unsupported` for
`enctype="multipart/form-data"` (`Sources/CumulusTesting/RenderedForm.swift:371-375`)
and for any named, enabled `<input type="file">` that belongs to the form
(`:381`). M5 adds file inputs to prose-swift's `post_form` (#450) and to the
settings forms of #447, #448 and #449, so every test that reads those forms
would throw.

The design is settled by **ADR 0085**
(`docs/adr/0085-rendered-form-reads-upload-forms.md`, accepted 2026-12-16).
Its four decisions are the whole change:

1. `enctype="multipart/form-data"` is read, compared case-insensitively.
   `text/plain` and any other value are still refused.
2. A named, enabled file input that belongs to the form adds no text
   entry. `decode(_:)` hands its name to `FormDecoder` as
   `MultipartBody.FileField.emptyInput`.
3. `unsetFields(of:)` does not list a property named by one of the form's
   file inputs.
4. A file input in a form that is not multipart throws the new
   `RenderedFormError.fileInputWithoutMultipart(name:)`.

**Where the issue body and the ADR disagree, the ADR wins.** The issue's
third acceptance criterion ("a form's enctype and file-input names are
readable") is **not** implemented: ADR 0085 rejects public `enctype` and
`fileInputNames` properties, because decisions 3 and 4 already check what a
test would assert with them. The PR body should say so. #526 is a duplicate;
the PR closes both (`Closes #527`, `Closes #526`).

Facts checked for this plan (read from the tree, nothing built):

- **CumulusTesting can reach `MultipartBody.FileField`.** It is a
  `package enum` inside a `package struct` in CumulusCore; CumulusTesting
  depends on CumulusCore directly (`Package.swift:156-161`) and already
  calls the `package` `FormDecoder.decode(_:fromURLEncoded:files:)`, whose
  signature names the type. `Tests/CumulusCoreTests/TestBrowserTests.swift:188`
  matches `.emptyInput` from another target with a plain `import CumulusCore`,
  so the case is reachable without `@testable`.
- **Nothing outside `RenderedFormTests` depends on the refusal.** The two
  refusal strings appear only in `Tests/CumulusCoreTests/RenderedFormTests.swift:232-238`.
  `Sources/cumulus/ScaffoldEmitter.swift`, the `AuthTemplate` tests and the
  scaffold goldens call `RenderedForm(html, id:)` on forms with no
  `enctype` and no file input, and none names `RenderedFormError`. The CLI
  generator does not change, so the `CUMULUS_GENERATOR_BUILD=1` run is not
  needed.
- **How the decoder treats `.emptyInput`** (`Sources/CumulusCore/Forms/FormDecoder.swift:247-300`):
  an `UploadedFile?` property is `nil`; a required `UploadedFile` is
  `DecodingError.valueNotFound`, which maps to `FormError.missing(field:)`;
  a text value and a file part under one name is `typeMismatch`, which maps
  to `FormError.invalid(field:)`.
- A required or optional `UploadedFile` decodes the same way whether or not
  `.emptyInput` is handed over (`keyNotFound` also maps to `.missing`). The
  only observable difference is the text-and-file name clash. That case is
  therefore the one test that proves decision 2's hand-over (see Test
  Strategy).

## Milestone

M5 (the Prose port's remaining admin surface). The Prose need is the
featured image upload on the post form (#450, phase 4) and the upload
fields on the settings forms (#447, #448, #449). Their existing round-trip
tests read those forms through `RenderedForm`.

## ADR Coverage

ADR 0085 (accepted, extends ADR 0028 decision 2 and ADR 0079) covers all of
it. No new app-developer-facing API: no public member is added, and
`RenderedFormError` is `package`. `PublicTypeNameTests` is unchanged.

## Files to Touch

- `Sources/CumulusTesting/RenderedForm.swift` — accept multipart, collect
  file-input names, hand them to the decoder, leave them out of
  `unsetFields`, add the new error case, and bring the doc comments in line.
- `Tests/CumulusCoreTests/RenderedFormTests.swift` — the two refusal rows
  become acceptance cases; new cases for decisions 1-4.
- `Tests/CumulusFixturesTests/ProfileFormRoundTripTests.swift` (new) — the
  fixture's real upload form (`Sources/CumulusFixtures/views/profiles/edit.html`,
  compiled by the real plugin) read through `RenderedForm`.
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence after the
  round-trip paragraph (near line 213) saying an upload form reads the same
  way (ADR 0085).
- `docs/issues/m5/README.md` — tick the #527 box (line 457).
- `.claude/agent-memory/issue-planner/project_multipart_and_body_stream_facts.md`
  — its line "`RenderedForm` refuses `enctype="multipart/form-data"` and
  file inputs by design" becomes false with this PR; replace it with
  "`RenderedForm` reads an upload form since #527 (ADR 0085): a file input
  decodes as `.emptyInput`; a test that sends a file still builds the body
  with `TestBrowser.multipart`". Agent memory is committed on purpose;
  stage it by explicit path.

Not touched: `Sources/CumulusCore/Forms/FormDecoder.swift`,
`MultipartBody.swift`, `Package.swift`, the CLI templates and goldens, and
ADR 0085 itself.

## Order of Operations

0. `git fetch origin` and check the branch `issue-527-renderedform-upload-forms`
   still holds `docs/adr/0085-rendered-form-reads-upload-forms.md`. If the
   ADR PR has merged, rebase on `origin/master`.

1. **Scanner** (`FormScanner`, same file).
   - Add `var multipart = false` and `var fileInputs: [String] = []`.
   - In `form(_:)`, for the target form: lowercase the `enctype`;
     `application/x-www-form-urlencoded` or no attribute changes nothing;
     `multipart/form-data` sets `multipart = true`; anything else throws
     `.unsupported("enctype=\"…\"")` exactly as now (same text, the value
     as written).
   - In `input(_:)`, `case "file"` appends `name` to `fileInputs` and adds
     no entry. The existing guard already limits this to a named, enabled
     input that `belongs` to the target form; `multiple` needs no code.
   - At the end of `scan()`, after the three existing checks, add:
     if `!multipart`, and `fileInputs` has a first name, throw
     `.fileInputWithoutMultipart(name:)` with that first name.
     **The check must be here, not in `input(_:)`**: an input anywhere on
     the page with `form="<id>"` can come before the `<form>` tag, when the
     enctype is not yet known.
   - `scan()` must give the file-input names back to `RenderedForm.init`
     (return a pair, or read the scanner's property after `scan()`).

2. **`RenderedForm`**.
   - Store the names: `let fileInputs: [String]`, with no access keyword
     (internal). Not `public`, not `package`: ADR 0085 rejects a readable
     property, and the tests pin it through `decode` and `unsetFields`.
   - `decode(_:)` passes
     `files: Dictionary(fileInputs.map { ($0, .emptyInput) }, uniquingKeysWith: { first, _ in first })`.
     Do not use `Dictionary(uniqueKeysWithValues:)`: two file inputs may
     share a name, and that initializer traps.
   - `unsetFields(of:)` skips a label that is in `fileInputs`.
   - `entries`, the subscript and `urlEncodedBody` do not change: text
     fields only.

3. **`RenderedFormError`**: add
   `case fileInputWithoutMultipart(name: String)` with the description

   `The file input "<name>" is in a form without enctype="multipart/form-data", so a browser would send only the file's name.`

   This is true for both shapes that reach it (no `enctype`, and an
   explicit URL-encoded one). A `text/plain` form never reaches it: its
   refusal is thrown at the `<form>` tag, before the end-of-scan check.

4. **Doc comments** in the same file:
   - "What it models": add that a `multipart/form-data` form is read, that
     a named, enabled file input adds no entry and decodes as an input left
     empty (`nil` for `UploadedFile?`), and that `unsetFields` counts its
     name as sent (ADR 0085).
   - "What it refuses": `enctype` becomes "a form `enctype` other than
     `application/x-www-form-urlencoded` or `multipart/form-data`"; the
     file-input item becomes "a named, enabled `<input type="file">` in a
     form that is not multipart".
   - "What it does not model": add a submitter's `formenctype`.
   - The `.unsupported` case comment: drop `<input type="file">`.
   - `decode` and `unsetFields`: one sentence each for decisions 2 and 3.

5. **Tests** (see Test Strategy), then the SKILL.md sentence, the README
   tick and the memory line.

6. **Gate**: `swift format` on the changed files, then
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 527 bin/check`.
   State the result in the PR body. The change is byte-level string code
   with no platform-specific call, so a `swift:6.2-noble` container run is
   not required.

## Test Strategy

Swift Testing, no `@testable` on CumulusTesting, in the idiom the file
already uses. No golden changes; no Mongo.

**`RenderedFormTests` (suite "RenderedForm") — changed cases.** Not a
regression: ADR 0085 turns both refusals into accepted input.

- `refuses`: remove the rows for `enctype="multipart/form-data"` and
  `<input type="file" name="upload">` with `.unsupported`. Add:
  - `<form id="f" enctype="text/plain"></form>` → `.unsupported(#"enctype="text/plain""#)`
    (no row pins this today).
  - `<form id="f"><input type="file" name="upload"></form>` →
    `.fileInputWithoutMultipart(name: "upload")`.
  - The same with an explicit `enctype="application/x-www-form-urlencoded"`.
  - `<input type="file" name="early" form="f"><form id="f"></form>` →
    `.fileInputWithoutMultipart(name: "early")`.
  - Two file inputs, `a` then `b`, no enctype → names `a`.
  - `enctype="text/plain"` with a file input → the `text/plain`
    `.unsupported`, not the new case.
- `acceptsWhatItModels` stays as it is: a disabled file input and a
  nameless one in a URL-encoded form still throw nothing. Add a file input
  inside `f` whose `form="g"` names another form: no throw, no entry.
- `describes`: add a row for the new case's description, whole string.

**New cases in the same suite.**

- "a multipart form submits its text fields only": `enctype="Multipart/Form-Data"`
  with a text input, a file input and a `multiple` file input → entries
  `["b=1"]`, `form["upload"] == nil`. A multipart form with no file input
  reads too. A file input written before the form with `form="f"`, form
  multipart → no throw (the other half of the deferred check).
- "a file input decodes as an input left empty": with
  `struct Upload: Decodable { var title: String; var image: UploadedFile? }`
  the image is `nil`; with a required `UploadedFile` the error is
  `FormError.missing(field: "image")`; two file inputs both named `image`
  decode without trapping.
- "a text field and a file input under one name is invalid, as on the
  server": `<input name="image" value="x">` plus
  `<input type="file" name="image">` decoded into `image: String?` throws
  `FormError.invalid(field: "image")`. **This is the only case that fails
  if `decode` stops passing `files:`**; keep it and say so in its comment.
- "unsetFields counts a file input's name as sent": on the `Upload` draft,
  the correctly named form gives `[]`; with the input named `imag` it gives
  `["image"]`.

Mutants to check by hand before opening the PR, each against the named
case: no `files:` argument (name-clash case); check moved into `input(_:)`
(both `form="f"`-before-form cases); no filter in `unsetFields`
(unsetFields case); `uniqueKeysWithValues` (duplicate-name case).

**`ProfileFormRoundTripTests` (new suite "Profile form round trip",
CumulusFixturesTests, `@testable import CumulusFixtures`).** The
real-plugin proof, like `ReminderFormRoundTripTests`. Render
`ProfilesEdit(profile: nil, errors: []).renderedHTML(context: RenderContext(csrfToken: "test"))`
(no app, no Mongo), then:

- `RenderedForm(html, id: "profile_form")` reads; `decode(ProfilesController.Draft.self)`
  gives `name == ""` and `avatar == nil`; `unsetFields(of:)` is empty;
  `form["_method"] == "patch"`; `form["authenticity_token"] == "test"`.
- The HTML with `name="avatar"` replaced by `name="avatr"` (assert the
  string changed) lists `["avatar"]` in `unsetFields`.
- The HTML with ` enctype="multipart/form-data"` removed (assert the string
  changed) throws `.fileInputWithoutMultipart(name: "avatar")`.

Existing suites that must stay green untouched: `ReminderFormRoundTripTests`,
`ReminderFormRequestTests`, `ProfileUploadRequestTests`, `TestBrowserTests`,
`PublicTypeNameTests`, and the scaffold goldens in `CumulusCLITests`.

## Non-Goals

- No public `enctype` or `fileInputNames` property, and no `package` one
  either (ADR 0085, Rejected). The issue's third criterion is superseded.
- No `RenderedForm.attach(_:to:)` and no multipart body built from the
  form. A test that sends a file keeps using `TestBrowser.multipart(fields:files:)`.
- No `formenctype` on a submitter, and no change to how any other control
  is read.
- No change to `FormDecoder`, `MultipartBody` or the template compiler (it
  must not add the `enctype` itself).
- No edits in prose-swift: the port issues (#450, #447, #448, #449) consume
  this.
- No edit to ADR 0085 or ADR 0028; no new ADR.
- No scaffold or `g auth` template change, so no golden update.

## Risks

- **Rendering `ProfilesEdit` outside a request.** No test does it today
  (`ProfileUploadRequestTests` goes through a running app). The template
  reads `context.flash.notice`, `context.csrfMetaTags` and
  `Routes.profile.path()`. `ReminderFixture.page` renders a similar page
  with a bare `RenderContext(csrfToken:)`, so it should work. If it traps
  or needs an app, render through the suite's existing app helper in
  `ProfileUploadRequestTests` instead and read the response body; keep the
  three assertions.
- **A mutable `entries`.** `entries` is a `package var`; `fileInputs` is
  fixed at init. A framework test that adds a text entry under a file
  input's name gets `.invalid(field:)` from `decode`, which is the server's
  answer too. Nothing to do; do not make `fileInputs` mutable.
- **Parallel sessions.** #447-#450 are planned in sibling worktrees and may
  have plans that work around the refusal. This PR changes no shared file
  other than `docs/issues/m5/README.md`; expect a one-line conflict there.

## Complexity Assessment

low — one source file gains about thirty lines along a path the decoder
already supports, plus table rows and one small fixture suite; the only
subtle point is deferring the decision-4 check to the end of the scan.
