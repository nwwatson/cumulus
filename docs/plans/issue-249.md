# Issue #249: Gap: `cumulus new`'s Note.swift declares `Author`, so `g scaffold Author` writes a duplicate type

## Understanding

`Sources/cumulus/AppTemplate/app/models/Note.swift` declares both
`@Model struct Note` and `@Embedded struct Author`. `cumulus g model Author …`
and `g scaffold Author …` plan `app/models/Author.swift`
(`GeneratorNames.modelPath`), which does not exist in a fresh app, so
`GeneratedFileWriter.write` classifies it `create`; the basename rule (ADR
0034 decision 1) compares file names, not declared types, so it sees nothing.
The fix is a file move inside the app template: `Author` gets its own
`app/models/Author.swift`, and the writer's ordinary `filesExist` refusal
(default policy `.refuse`, whole run, nothing written) then covers it, exactly
as it covers `Note`. No generator code changes.

Probed on this branch (e296309) with `.build/debug/cumulus` in a scratch
`cumulus new` app:

| app state | command | result |
|---|---|---|
| fresh (today) | `g scaffold Author name` | exit 0; writes `Author.swift` and `Author+Draft.swift` beside `Note.swift` — the defect |
| `Author` hand-moved to `app/models/Author.swift` | `g model Author name` | exit 1, `Error: these files already exist with different contents (pass --skip to keep them or --force to overwrite): app/models/Author.swift` |
| same | `g scaffold Author name` | exit 1, same message |
| same | `g scaffold Author name --namespace admin` | exit 1, same message (the model path carries no namespace) |

A checksum of every file in the app was unchanged after the three refused
runs. The emitted model can never be `identical` to the template's file (it is
`@Model("authors")` with an `id`; the template's is `@Embedded`), so the
conflict branch is always the one taken.

`everyTemplateTypeIsReserved` (`Tests/CumulusCLITests/GeneratorNamesTests.swift`)
builds one `declared` set as the union over every `.swift` file under both
templates' `app/` trees and subtracts it from `spelled`. `struct Author` is
matched by its `declaring` regex whichever file holds it, so `Author`
(spelled as `: Author` in `Note.swift`) is still subtracted and the test
passes unchanged; `Author` must not be added to `reservedTypes` to make it
pass, and does not need to be.

## Milestone

M2 (admin CRUD via generators), follow-up to #213 found in the PR #248
review. The Prose need: #218 and later port issues run `cumulus g scaffold`
in an app that began as `cumulus new` output; a generator that exits 0 and
leaves an app that does not build is the failure #213's writer rules exist to
prevent. (Prose itself has an author concept, so `Author` is a name a porter
will plausibly type.)

## ADR Coverage

No new API surface. The behaviour relied on is ADR 0033 decision 2
(create / identical / skip / force, refuse by default) as amended by ADR 0034.
No ADR is edited.

## Files to Touch

- `Sources/cumulus/AppTemplate/app/models/Author.swift` — new. Holds
  `import CumulusData`, the `@Embedded struct Author: Equatable` declaration
  and its existing doc comment (Mongoid `embeds_one` analogue, "hold it
  non-optionally, as `Note.author` does"), moved verbatim from `Note.swift`.
- `Sources/cumulus/AppTemplate/app/models/Note.swift` — remove the `Author`
  declaration and its doc comment. `Note`'s own doc comment stays and must
  still explain embedding: keep the `Author.handle` optional bullet, the
  `Note.fieldPath(\.author.name)` bullet and the memberwise-init example, and
  add one sentence saying `author` is an `@Embedded` value stored inside the
  note's document, declared in `app/models/Author.swift`.
- `Tests/CumulusCLITests/NewCommandTests.swift` — add
  `"app/models/Author.swift"` to `generatedTree` (line ~42);
  `generatesTheTree` compares the generated set to this list exactly, so it
  fails without it.
- `Tests/CumulusCLITests/GenerateModelCommandTests.swift` — new test: in a
  fresh app, `g model Author name` is refused and writes nothing.
- `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift` — new test: in a
  fresh app, `g scaffold Author name` is refused and writes nothing.
- `Tests/CumulusCLITests/GeneratorNamesTests.swift` — add `"Author"` to the
  `stillAcceptedModelNames` argument list and to the `(`Note`, `User`)`
  mention in its doc comment: pins that the name is not reserved and reaches
  the writer.
- `docs/issues/m2/README.md` — tick the `#249` box (line 123), last step.

Checked and deliberately unchanged:

- `Sources/cumulus/GeneratorNames.swift` — `reservedTypes` untouched
  (acceptance criterion). Its doc comment ("The templates' own types (`Note`,
  `User`, `Session`, …) are not listed: a model of the same name meets the
  existing file") becomes true of `Author` without an edit.
- `Sources/cumulus/GeneratedFile.swift`, `GenerateModel.swift`,
  `GenerateScaffold.swift`, `AppGenerator.swift` — no change; `AppGenerator`
  walks the template tree, so the new file is copied with no list to update,
  and `Package.swift` ships the tree as `.copy("AppTemplate")`.
- `Sources/cumulus/AppTemplate/README.md` (line 27, `static var indexes` in
  `app/models/Note.swift`) and `app/config/seeds.swift` (doc example
  `Author(name: "Ada")`) — both still accurate.
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `Author` is
  embedded, not a collection; it is not registered in `app.cumulus.models`.
- `.claude/skills/cumulus-conventions/SKILL.md`, `docs/adr/`,
  `Tests/CumulusCLITests/Goldens/`, `Sources/cumulus/AuthTemplate/` — no
  mention of the template's `Author` or of `Note.swift`'s contents (grepped).
  `bin/bench-rebuild`, `docs/perf/inner-loop.md` and ADR 0017 name
  `Sources/CumulusFixtures/Models/Note.swift`, a different file, which this
  issue does not touch.

## Order of Operations

1. Create `AppTemplate/app/models/Author.swift` and trim `Note.swift` as
   above. Verify: `swift format lint --strict` on both (bin/check lints
   `Sources` recursively, the template included).
2. Add `app/models/Author.swift` to `generatedTree` in `NewCommandTests`.
   Verify: `swift test --filter NewCommandTests`.
3. Add the two refusal tests and the `stillAcceptedModelNames` argument.
   Verify: `swift test --filter CumulusCLITests` — this run also covers
   `everyTemplateTypeIsReserved`, which must pass with no edit to it or to
   `reservedTypes`.
4. Run the gated nested build:
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the
   generated app builds and its tests pass with the model in two files).
5. `bin/check`; state both results in the PR body.
6. Tick `#249` in `docs/issues/m2/README.md` in the same PR.

## Test Strategy

Swift Testing, in the existing suites, using the existing helpers
(`GeneratorTestSupport.withApp`, `.runCommand`, `.snapshot`). No Mongo needed.

- `GenerateModelCommandTests` — new case "refuses a model the fresh app
  already declares (Author), writing nothing": `withApp` (a real
  `cumulus new` tree, nothing planted), snapshot, run
  `["g", "model", "Author", "name", "--directory", app.path]`, expect a throw
  with `CumulusCLI.exitCode(for:) == .failure` and a message ending
  `: app/models/Author.swift`, then expect the snapshot is unchanged. Model
  it on `GenerateScaffoldCommandTests.skipKeepsAnExistingModel`, minus the
  planting — the point is that the template itself supplies the file.
- `GenerateScaffoldCommandTests` — the same case for
  `["g", "scaffold", "Author", "name", …]`; the snapshot comparison is what
  proves no controller, view, routes or test file was written either.
- `GeneratorNamesTests.stillAcceptedModelNames` gains `"Author"`: the name
  passes `GeneratorNames.model`, so the refusal above comes from the writer
  and not from a reserved-name rule.
- `GeneratorNamesTests.everyTemplateTypeIsReserved` — unchanged, must pass.
- `NewCommandTests.generatesTheTree` — list updated; this is the template
  gaining a file, not a regression.
- The gated generate-then-build tests (`CUMULUS_GENERATOR_BUILD=1`) prove the
  `cumulus new` output still builds and passes its own tests; no change to
  them is expected.

No golden under `Tests/CumulusCLITests/Goldens/` changes: none holds
`cumulus new` output.

## Non-Goals

- Adding `Author` (or any template-declared type) to
  `GeneratorNames.reservedTypes`.
- Teaching the writer to detect declared-type clashes (parsing `app/` for
  `struct X`). The one-type-per-file template is the fix; a user who declares
  two types in one file gets the compiler's redeclaration error, as the
  tripwire's comment already says.
- Changing `--skip` / `--force` behaviour. `g scaffold Author --force` will
  replace the embedded `Author` with a `@Model` and break `Note`; that is the
  user's explicit choice, the same as forcing over `Note.swift`.
- Editing `Sources/CumulusFixtures/Models/Note.swift` (the framework's
  fixture, which also holds an `Author`): no generator runs against it.
- Renaming `Author`, dropping it from the sample, or rewording the README or
  seeds example.

## Risks

- Low. The only coupling is `generatedTree`; the template walk and the
  resource copy need no list. The tripwire test was read, not just assumed:
  its `declared` set is a cross-file union.
- The gated nested build is slow (minutes) but is the only proof of the
  fourth acceptance criterion; do not skip it.

## Complexity Assessment

low — one declaration moves to a new template file, one file list gains an
entry, and two small tests pin a refusal the existing writer already makes
(probed).
