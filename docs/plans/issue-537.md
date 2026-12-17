# Issue #537: Templates: a template cannot name Attachment (CumulusCore) in its header

## Understanding

A generated template imports `Foundation`, `CumulusData` and `CumulusView`
(ADR 0051). `Attachment` is declared in CumulusCore, so
`@template(image: Attachment)` fails with "cannot find type 'Attachment' in
scope". ADR 0086 (accepted 2026-12-16, already on this branch) settles the
fix: CumulusData re-exports that one name with a scoped import, as ADR 0060
did for `ObjectId`. This plan builds ADR 0086 and nothing more.

The issue's first criterion (the ADR) is already met by commit `f158e57`.

Probed while planning (Swift 6.4.4, macOS, a scratch module holding only
`@_exported import struct CumulusCore.Attachment`, typechecked against this
worktree's `.build`):

- A file importing only that module, Foundation and CumulusView stores
  `Attachment`, `Attachment?` and `[String: Attachment]` and reads `.url`
  and `.filename`, warning-free.
- `PrivateAttachment`, `AttachmentStore` and `Request` still fail with
  "cannot find type '…' in scope".
- Beside `import Testing`, bare `Attachment` resolves to CumulusCore's type
  with no ambiguity error (a scoped import outranks a whole-module one).
  `CumulusCore.Attachment` also compiles without `import CumulusCore`.
- Inside `extension RichText`, bare `Attachment` is still
  `RichText.Attachment`.

The real CumulusData was not rebuilt for the probe; step 2's tests are the
proof.

## Milestone

M5. Pulled by #450 (Prose's featured image): the `ResponsiveImage` component
and ADR 0075's `BlobFigure` take an `Attachment` prop. #447, #448 and #449
need the same.

## ADR Coverage

ADR 0086 (`docs/adr/0086-cumulusdata-re-exports-attachment.md`), accepted. It
extends ADR 0051 decision 2 and ADR 0060. No other API surface.

## Files to Touch

- `Sources/CumulusData/Macros.swift` — add
  `@_exported import struct CumulusCore.Attachment` with a short comment
  citing ADR 0086, placed so swift-format's import ordering accepts it
  (`CumulusCore` sorts before `MongoKitten`). CumulusData already depends on
  CumulusCore.
- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — the test "the only
  re-export is the scoped ObjectId import" (about line 406) pins the exact
  list of `@_exported` lines under `Sources/`. It will fail until the list
  holds both lines. Update the expected array, the test's display name and
  its comment (ADR 0060 and ADR 0086 each authorise one line).
- `Tests/CumulusDataTests/CompileFail/attachment-only-name-from-core.swift`
  — new fixture, described under Test Strategy.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one new test for that
  fixture, and one sentence in the suite's doc comment beside the
  `driver-document-not-reexported.swift` mention.
- `Tests/CumulusTemplatesTests/Goldens/codegen-attachment-prop/` — new
  golden: `input.html` plus generated `expected.tokens`, `expected.ast`,
  `expected.swift`.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-attachment-prop.swift` —
  byte-identical copy of that `expected.swift`. Compiling it is the proof
  that a template header naming `Attachment` and `Attachment?` builds.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — bump
  `expectedMirroredCount` from 34 to 35 and add one render test.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — one row in the fixture
  table, under `codegen-imported-names`.
- `docs/adr/0051-template-imports.md` — one italic pointer note at the end
  of decision 2, in the form decision 3 already carries for ADR 0060.
- `docs/adr/0060-objectid-conformances-reach-app-files.md` — one italic
  pointer note on decision 4 ("the only `@_exported`"): ADR 0086 adds a
  second line.
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — extend the
  existing pointer note at line 31 to say the test now pins two lines.
- `.claude/skills/cumulus-conventions/SKILL.md` — in the paragraph at line
  342 ("Every generated file imports…"), add that a template also names
  `Attachment`, which CumulusData re-exports (ADR 0086).
- `docs/issues/m5/README.md` — add `- [x] #537 — Gap: a template cannot name
  `Attachment` in its header (found building #450) — ADR 0086` directly
  after the #527 line (line 461).

## Order of Operations

1. Write the compile-fail fixture and its test. Run
   `swift build --build-tests && swift test --filter CompileFailTests`. The
   new test must fail on its control with "cannot find type 'Attachment' in
   scope". That is the red state.
2. Add the import line to `Macros.swift`. Run `swift format` on it. Rebuild
   and rerun: the new test passes.
3. Update the `DriverBoundaryTests` pin. Run
   `swift test --filter DriverBoundaryTests`.
4. Add the golden: write `input.html`, generate the expectations with
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests`, read
   them by hand (`/golden` rules), copy `expected.swift` to
   `CompiledGoldens/codegen-attachment-prop.swift`, bump the count, add the
   render test and the README row. Run
   `swift test --filter CumulusViewTests` and
   `swift test --filter CumulusTemplatesTests`.
5. Add the pointer notes, the SKILL.md sentence and the ledger box.
6. Run the gate:
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 537 bin/check`.
   State the result in the PR body.

## Test Strategy

This follows #362 / ADR 0060, which proved its re-export with a compile-fail
fixture, the exact-line boundary pin and a compiled golden.

- **`CompileFailTests`, new test "no CumulusCore name but Attachment comes
  with CumulusData".** Fixture
  `attachment-only-name-from-core.swift` imports only `CumulusData` (no
  Foundation, CumulusCore, CumulusView or Vapor). Its control declares

  ```swift
  struct ImageProps {
      let image: Attachment
      let fallback: Attachment?
  }
  ```

  and its one marked line is
  `func export(_ file: PrivateAttachment) {}  // COMPILE-FAIL`. The test
  calls `expectCompileFailure(fixture:naming:)` with
  `["cannot find type 'PrivateAttachment' in scope"]`. The harness's control
  (the file without the marked line) must typecheck warning-free, which
  covers criterion 2 for stored properties, and a template prop is a stored
  property. The marked line covers criterion 3. `CompileFail/` is already
  excluded from the target in `Package.swift`.
- **`DriverBoundaryTests`**: the exact-list pin now holds two lines, so a
  third or a widened re-export still fails. This is the wider half of
  criterion 3.
- **Golden `codegen-attachment-prop`** (`CumulusTemplatesTests` golden
  harness, plus `CompiledGoldenParityTests`). Suggested input:

  ```html
  @template(image: Attachment, fallback: Attachment?)
  <!-- CumulusData re-exports Attachment (ADR 0086): a prop names it, optional or not -->
  <img src={ image.url } alt={ image.filename }>
  @if let fallback = fallback {
    <p>{ fallback.filename }</p>
  }
  ```

  Keep the comment brace-free. The compiled copy sits in `CumulusViewTests`,
  which links CumulusData and not CumulusCore directly, so it builds only if
  the re-export works.
- **`CompiledGoldenTests`, new render test** "a template names Attachment in
  a prop". `Attachment` has no public memberwise initializer, so build the
  value by decoding:
  `JSONDecoder().decode(Attachment.self, from: Data(#"{"key":"0123456789abcdef0123456789abcdef","filename":"a.png","contentType":"image/png","byteSize":1}"#.utf8))`.
  Render once with `fallback: nil` and once with a value. Expect
  `src="/uploads/0123456789abcdef0123456789abcdef/original.png"`,
  `alt="a.png"`, and the `<p>` only in the second. The file imports
  `Testing`; bare `Attachment` resolved to CumulusCore's type in the probe.
  If the real build disagrees, write `CumulusCore.Attachment` and say so in
  the PR body.

Existing tests that change: the `DriverBoundaryTests` expected list and
`expectedMirroredCount`. Both are pins that exist to be moved deliberately
when a re-export or a golden is added, so neither is a regression. No
existing golden changes: codegen is untouched.

Nothing else is expected to move:

- `PublicTypeNameTests` scans `public` type declarations. An import line is
  not one, and `Attachment` is already in CumulusCore's scanned surface.
- No test or fixture declares its own `Attachment`. Tests spell
  `CumulusCore.Attachment` or `RichText.Attachment`, and both keep working.
  `CumulusFixtures/Models/Profile.swift` imports both modules; that is the
  same declaration seen twice, not an ambiguity.
- Generators: nothing under `Sources/cumulus` names `Attachment` and no
  emitted file changes, so the generator goldens are untouched. The
  generator check (`CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests`) is not required. Running it is optional.

No MongoDB is needed by any new test.

## Non-Goals

- No change to `TemplateCodegen`'s import list. ADR 0086 rejects adding
  `import CumulusCore` to the preamble.
- No other re-export: not `PrivateAttachment`, `AttachmentVariant`,
  `ImageTransform`, `AttachmentKey` or `UploadedFile`. Each later need gets
  its own record.
- Do not remove `import CumulusCore` from `Profile.swift`, the app template
  or any test, and do not rewrite `CumulusCore.Attachment` spellings in
  tests to the bare name.
- Do not change the fixture app's views. The compiled golden is the
  template proof.
- Do not edit ADR 0086, or the bodies of ADRs 0051, 0060 and 0015 beyond the
  pointer notes.
- No prose-swift change. `ResponsiveImage` and `BlobFigure` belong to #450.

## Risks

- The probe used a scratch module, not the rebuilt CumulusData. If the real
  module behaves differently beside `import Testing`, only the render test's
  spelling changes.
- An app test file that imports `Testing` and CumulusData and means Swift
  Testing's `Attachment` by the bare name would now get CumulusCore's type.
  None exists in this repo or in the generator templates. Mention it in the
  PR body.
- Swift 6.2.4 on Linux was not probed. The same mechanism is already in use
  there for `ObjectId`, so a container run is not required.
- The golden harness refuses stray stage files and `bin/check` refuses to run
  with `CUMULUS_UPDATE_GOLDENS` set. Unset it before the gate.

## Complexity Assessment

low — one import line, with two moved pins, one fixture and one small golden
to prove it.
