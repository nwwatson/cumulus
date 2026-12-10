# Issue #362: Gap: a template property of type [ObjectID: …] warns that BSON is not imported (ADR 0051)

## Understanding

A generated template whose `@template` header has a prop such as
`counts: [ObjectID: Int]` compiles with this warning on Swift 6.4:

```
warning: cannot use conformance of 'ObjectId' to 'Hashable' in a property declaration member of a type not marked '@_implementationOnly'; 'BSON' was not imported by this file
```

The issue asks for the warning to go away, and says either fix amends ADR
0051. I reproduced the warning and probed both options. Four things the issue
states turned out to be different; the plan is written against what the
compiler does.

**1. It is not a template problem.** Any Swift file that imports only
`CumulusData` and declares a stored property whose type needs `ObjectId`'s
`Hashable` conformance gets the same warning. Probed on Swift 6.4.2 against
the real modules:

```swift
import CumulusData

struct LabelRows {
    let counts: [ObjectID: Int]      // warns
    let selected: Set<ObjectID>      // warns
}
```

Templates hit it first because a prop is a stored property. An app's own
row struct holding the ODM's `[ObjectID: Int]` grouped count
(`count(groupedBy:)`, ADR 0013's canonical example) would hit it too. The
issue's sentence "a Swift file that imports only CumulusData doesn't warn"
is true only when the value is a local or a function result.

**2. The cause.** `ObjectID` is `public typealias ObjectID = ObjectId`
(`Sources/CumulusData/Macros.swift`). BSON declares the conformance in an
extension (`extension ObjectId: Hashable, Comparable`,
`.build/checkouts/BSON/Sources/BSON/Types/ObjectId.swift:102`).
`CumulusData` imports `MongoKitten` with a plain `import`, and MongoKitten
re-exports BSON (`@_exported import BSON`). A plain import is not passed on
to a file that imports `CumulusData`, so for that file the BSON module "was
not imported". A three-module stand-in (`Low` declares the struct and the
extension conformance, `Mid` has the typealias, the app file imports `Mid`)
reproduces the exact wording; with the conformance on the struct declaration
instead of an extension there is no warning.

**3. `treatAllWarnings(as: .error)` does not catch it.** The issue says a
warnings-as-errors target fails to build. It does not: `swiftc
-warnings-as-errors` prints this diagnostic as a warning and exits 0
(probed, 6.4.2). The repo's own gate has been passing with it since #166
landed: `Tests/CumulusViewTests/CompiledGoldens/codegen-imported-names.swift`
declares `let authors: [ObjectID: String]`, and the serialized diagnostics of
a current master build
(`.build/out/Intermediates.noindex/cumulus.build/Debug/CumulusViewTests-p.build/Objects-normal/arm64/codegen-imported-names.dia`)
contain the warning. So "the build passes" proves nothing here; the test
must read compiler output.

**4. It is a Swift 6.4 diagnostic.** Swift 6.2.4 (`swift:6.2-noble`) prints
nothing for the same stand-in. The compiler source ties the message to the
check on stored-property layout in non-resilient modules
(`ExportabilityReason::ImplicitlyPublicVarDecl`, origin `MissingImport`), a
check that later toolchains may turn into an error. That is the reason to
fix it now rather than live with the noise.

### Options weighed

| Option | Silences the warning | Fixes app Swift files | What an app file gains | Cost |
|---|---|---|---|---|
| (a) codegen emits `import BSON` | yes (probed) | no | every public BSON name in every template, `Document` and `Primitive` included | app target imports a module of a package it does not declare; a driver import in generated app code, against ADR 0015; every expected-Swift golden and `CompiledGoldens/` copy changes |
| (a') codegen emits `import struct BSON.ObjectId` | yes (probed) | no | the name `ObjectId` in templates | same as (a) except the name leak |
| (b) `@_exported import struct MongoKitten.ObjectId` in CumulusData | yes (probed, real modules, both toolchains) | yes | the name `ObjectId` wherever `CumulusData` is imported | one `@_exported` line in `Sources/`, against ADR 0015's "`@_exported` is absent" pin |
| (b') `@_exported import MongoKitten` or `BSON` whole | yes | yes | the whole driver surface | defeats ADR 0013 §12 and ADR 0024's accepted clashes (`FieldPath`, `Group`) become live |

**Recommendation: (b).** Reasons:

- It fixes the cause, for templates and for app Swift files, with one line
  and no change to codegen or any golden.
- ADR 0013 §12 already says `ObjectID` is "re-exported so apps never import
  MongoKitten". The typealias re-exports the name but not the module its
  conformances come from; (b) finishes what §12 intended.
- It goes through `MongoKitten`, a product `CumulusData` already declares in
  `Package.swift`. Spelling it `BSON.ObjectId` also works, but BSON is a
  separate package (`orlandos-nl/BSON`) that cumulus does not declare.
- Option (a) makes every app target import a module it reaches only through
  a transitive package, which works in SwiftPM today by accident of search
  paths, and it leaves app-written structs warning.
- The cost is that `ObjectId` (BSON's spelling) becomes writable next to
  `ObjectID`. It is the same type, already the one driver type ADR 0015
  allows on the public surface, and it already appears in diagnostics.
  Nothing else comes through: with the line in place `Document` and
  `Primitive` still fail with "cannot find type" in a file that imports only
  `CumulusData` (probed on both toolchains).

**Probed results for (b)**, in a scratch copy of master with the one line
added and a fixture template `@template(counts: [ObjectID: Int], id: ObjectID)`:

- macOS 6.4.2: `swift build --build-tests` passes; no `.dia` file under the
  build contains "was not imported by this file" (the `CompiledGoldens` copy
  and the fixture template included); `swift format lint --strict` accepts
  the line placed directly after `import MongoKitten`.
- Linux 6.2.4, container-native filesystem: `swift build --target
  CumulusData` passes under warnings-as-errors; a file with
  `[ObjectID: Int]`, `Set<ObjectID>` and `ObjectId` typechecks; `Document`
  fails with "cannot find type 'Document' in scope".
- `swift test --filter DriverBoundaryTests`: exactly one failure,
  `nothing re-exports the driver` (`@_exported found:
  ["Sources/CumulusData/Macros.swift:2"]`). `CompileFailTests`,
  `PublicTypeNameTests` and `CompiledGoldenTests` pass unchanged.

## Milestone

M3 (jobs, mail, subscribers). Prose needs:
`app/views/admin/subscriber_labels/index.html.erb` lines 17 and 45
(`@subscriber_counts.fetch(label.id, 0)`) and
`app/views/admin/mailing_lists/index.html.erb` lines 16 and 48
(`@subscriber_counts.fetch(list.id, 0)`), both hashes keyed by id, set in
`Admin::SubscriberLabelsController#index` and
`Admin::MailingListsController#index`. ADR 0051 names the second as its own
pulling need. The port of #309 works around it by passing `[AdminLabelRow]`;
the ledger line for #362 already exists at `docs/issues/m3/README.md:162`.

## ADR Coverage

No new API to design, so no `/design-api`. An app developer writes nothing
new; the change is that code ADR 0051 already shows
(`subscriberCounts: [ObjectID: Int]`) compiles without a warning.

It does need a short record, written in this PR, because it changes two
settled statements:

- ADR 0051 decision 3: "neither module `@_exported`s anything, so BSON's
  `ObjectId` and MongoKitten's names do not leak in".
- ADR 0015: "Nothing in `Sources/` re-exports the driver (`@_exported` is
  absent)", with the instruction that a new hit "requires a further record
  extending 0013 §12, not an allowlist edit".

Accepted ADRs are not rewritten (`docs/adr/README.md`). Add the new record
and one italic pointer note after each contradicted sentence, the form ADR
0029 and ADR 0042 already use. If the reviewer decides the visible
`ObjectId` name is a surface decision that wants `/design-api`, the pipeline
stops there; I do not think it is.

Number: the next free one. `ls docs/adr` ends at 0058 today (0053 and 0055
are unused gaps; no branch on origin and no sibling worktree holds 0053,
0055 or 0059). Re-run `ls docs/adr` and
`git ls-tree -r --name-only origin/<branch> docs/adr` for open PRs before
naming the file; the text below assumes 0059.

### Text of `docs/adr/0059-objectid-conformances-reach-app-files.md`

```markdown
# 0059 — CumulusData re-exports `ObjectId`, so its conformances reach app files

**Status:** accepted · <date of the PR> · extends 0051 decision 3, 0015 and 0013 §12 (supersedes none)

Issue #362. Found porting #309.

## Pulling need (M3)

Prose's `admin/subscriber_labels/index.html.erb` and
`admin/mailing_lists/index.html.erb` read `@subscriber_counts.fetch(id, 0)`,
a hash keyed by record id. ADR 0051 made the Swift form writable:

    @template(labels: [SubscriberLabel], counts: [ObjectID: Int])

On Swift 6.4 that line compiles with a warning:

    cannot use conformance of 'ObjectId' to 'Hashable' in a property
    declaration member of a type not marked '@_implementationOnly'; 'BSON'
    was not imported by this file

It is not special to templates. Any file that imports only CumulusData and
stores a `[ObjectID: …]` or `Set<ObjectID>` in a struct gets it. A prop is a
stored property, so templates met it first.

## Why it happens

`ObjectID` is a typealias for BSON's `ObjectId`. BSON declares `Hashable` in
an extension. CumulusData imported MongoKitten with a plain `import`, which
is not passed on to files that import CumulusData, so the module that
declares the conformance was not imported by the app's file. Swift 6.4
checks this for stored properties; Swift 6.2 does not. The diagnostic is a
warning that `-warnings-as-errors` does not raise, so `treatAllWarnings(as:
.error)` never failed on it, and the compiler may make it an error later.

## The decision

1. `Sources/CumulusData/Macros.swift` carries one scoped re-export, beside
   the typealias it serves:

       @_exported import struct MongoKitten.ObjectId

   A file that imports CumulusData now imports the module that declares
   `ObjectId`'s conformances. Nothing changes in codegen: the three imports
   of ADR 0051 decision 1 stand.
2. **What an app can see that it could not before:** the name `ObjectId`.
   It is the same type as `ObjectID`. Apps write `ObjectID`; generators,
   docs and the fixture app keep that spelling.
3. **What still does not come through:** every other BSON and MongoKitten
   name. `Document`, `Primitive` and `MongoDatabase` fail with "cannot find
   type" in a file that imports only CumulusData. An app that uses
   `db.mongo` still writes `import MongoKitten` (ADR 0013 §12).
4. **This is the only `@_exported` in `Sources/`.** `DriverBoundaryTests`
   pins the exact line and file. Another one needs another record.
5. It names `MongoKitten`, a product CumulusData already declares, and not
   `BSON`, a separate package that cumulus's `Package.swift` does not name.

## What this changes in earlier records

- ADR 0051 decision 3 said neither module `@_exported`s anything and BSON's
  `ObjectId` does not leak in. CumulusData now re-exports that one name. The
  rest of the decision holds: an app type named `ObjectId` would still win,
  and no Foundation name is involved.
- ADR 0015 said `@_exported` is absent from `Sources/`. It is now present
  once. The inventory table is unchanged: `ObjectId` was already its first
  row, allowed because BSON is the wire format.
- ADR 0013 §12 said `ObjectID` is "re-exported so apps never import
  MongoKitten". This record makes that true for the conformances as well as
  the name.

## Rails analogue and the divergence

None. Ruby has no per-file imports; a constant's methods are available
wherever the constant is. Swift resolves conformances through the modules a
file imports, so the framework has to pass the import on.

## Rejected

- **Codegen emits `import BSON` (or `import struct BSON.ObjectId`).** It
  silences the warning in templates only. An app struct with the same
  stored property still warns. Every app target would import a module of a
  package it does not declare, and generated app code would carry a driver
  import, which ADR 0015 keeps out of apps. The whole-module form also puts
  `Document` in every template, the collision ADR 0051 decision 2 avoided.
- **`@_exported import MongoKitten` (or `BSON`) whole.** Puts the driver's
  whole surface in every app file and makes the two accepted clashes of ADR
  0024 (`FieldPath`, `Group`) ambiguous everywhere.
- **`ObjectID` as a Cumulus struct wrapping `ObjectId`.** Removes the
  import question, and rewrites every model, query and macro expansion for
  a warning. No Prose need.
- **Leave it; the port passes row structs.** The same warning appears in
  the row struct as soon as it stores the map, and the diagnostic is one a
  later compiler may raise to an error.

## Consequences

- One line in CumulusData. No golden changes.
- `ObjectId` is spellable in app code. Review should prefer `ObjectID`.
- Verified on Swift 6.4.2 (macOS) and 6.2.4 (Linux). On 6.2.4 the warning
  never existed, so the no-warning tests pass there before and after; the
  "nothing else leaks" test is meaningful on both.
```

Before committing the record, check each claim in it against the tree
(`grep -rn "@_exported" Sources` returns exactly one line; the quoted
sentences of 0051, 0015 and 0013 still read as quoted; `MongoDatabase` in
decision 3 was not probed by the planner, only `Document` and `Primitive`
were, so probe it or drop it) and replace `<date of the PR>`.

## Files to Touch

- `Sources/CumulusData/Macros.swift` — add `@_exported import struct MongoKitten.ObjectId` directly under `import MongoKitten`, with a `//` comment naming ADR 0059 and why; extend the `///` on `ObjectID` to say the conformances travel with `import CumulusData` and that `ObjectId` is the same type.
- `docs/adr/0059-objectid-conformances-reach-app-files.md` — new record, text above.
- `docs/adr/README.md` — index line for 0059.
- `docs/adr/0051-template-imports.md` — one italic pointer note after decision 3: `*(ADR 0059: CumulusData now re-exports the one name `ObjectId`, by a scoped import, so its conformances reach template files.)*`
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — one italic pointer note after "(`@_exported` is absent)": `*(ADR 0059: one scoped re-export, of `ObjectId`, now sits in `Macros.swift`; the test pins that exact line.)*`
- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — `nothingReExportsTheDriver` stops requiring zero `@_exported` lines and requires exactly one, in `Sources/CumulusData/Macros.swift`, with the exact text; rename the test's display string to match.
- `Tests/CumulusDataTests/CompileFail/objectid-keyed-stored-property.swift` — new must-compile fixture: an app file that imports only `CumulusData` and stores `[ObjectID: Int]` and `Set<ObjectID>`.
- `Tests/CumulusDataTests/CompileFail/driver-document-not-reexported.swift` — new compile-fail fixture: `Document` is not in scope; its control spells `ObjectId`.
- `Tests/CumulusDataTests/CompileFailTests.swift` — a no-warning helper (status 0 and no `warning:` in stderr), three new tests, and the suite's header comment names the new fixtures.
- `docs/issues/m3/README.md` — tick the #362 box (line 162) and append "ADR 0059".

Not touched: `Sources/CumulusTemplates/**`, every golden, `Package.swift`.

## Order of Operations

1. `git fetch origin && git rebase origin/master`; run `swift build
   --build-tests` once so `.build/debug` exists (the compile-fixture tests
   read it).
2. Write the two fixtures and the three tests first (details in Test
   Strategy). Run `swift test --filter CompileFailTests`. On macOS 6.4 the
   expected state is: the two no-warning tests fail naming "was not
   imported by this file", and the `Document` test fails because its control
   cannot find `ObjectId`. That is the red state; do not go on if they pass.
3. Add the `@_exported` line and the doc comment to
   `Sources/CumulusData/Macros.swift`. `swift build --build-tests`, then
   `swift test --filter CompileFailTests`: all green.
4. Run `swift test --filter DriverBoundaryTests`: exactly one failure,
   `nothing re-exports the driver`. Change that test to pin the one line.
   Re-run: green.
5. Write ADR 0059, the README index line and the two pointer notes.
6. Tick the ledger line.
7. Mutants, each reverted after (see the table in Test Strategy).
8. Linux: in a `swift:6.2-noble` container on its native filesystem (tar
   the tree in without `.build`; do not bind-mount), run `swift build
   --build-tests` and `swift test --filter
   "CompileFailTests|DriverBoundaryTests"`. `swift build --target
   CumulusData` alone took 148 s cold in my run. The `Corrupted JSON` line
   from the macro plugin is the known noise of ADR 0017.
9. `bin/check`; state the result in the PR body. The PR body also says: the
   warning was never fatal under warnings-as-errors (finding 3), the
   `CompiledGoldens` copy had been emitting it on every build, and how the
   record's claims were checked.

## Test Strategy

No golden changes. Codegen is untouched, so no file under
`Tests/CumulusTemplatesTests/Goldens/` or
`Tests/CumulusViewTests/CompiledGoldens/` may change; a diff there means the
implementer took option (a) by mistake. No MongoDB is involved.

All new tests live in the existing `@Suite("Compile-fail fixtures")`
(`CompileFailTests`), gated `.enabled(if: swiftcRuns, "swiftc is not
available")` like their neighbours. They typecheck against the real built
modules through the existing `typecheckArguments(for:)` and `swiftc(_:)`.

**Helper.** `expectCompiles(fixture:)` checks only the exit status under
`-warnings-as-errors`, which this diagnostic passes. Add

```swift
static func expectCompilesWithoutWarnings(_ file: URL, sourceLocation: SourceLocation = #_sourceLocation) throws
```

It runs `swiftc(typecheckArguments(for: file) + ["-warnings-as-errors"])`
and expects `status == 0` and `!stderr.contains("warning:")`, printing
stderr on failure. Give it a `///` that says why status alone is not enough.
Have `expectCompiles(fixture:)` call it, so the existing
`query-type-names-beside-vapor.swift` gets the stronger check too (probed:
it prints no warning today, so this is not a regression).

**Tests.**

1. `"a stored property keyed by ObjectID compiles without a warning"` —
   `expectCompiles(fixture: "objectid-keyed-stored-property.swift")`. The
   fixture, with a header comment in the style of
   `query-type-names-beside-vapor.swift` (what it pins, #362, ADR 0059, must
   not import MongoKitten or BSON):

   ```swift
   import CumulusData

   struct LabelRows {
       let counts: [ObjectID: Int]
       let selected: Set<ObjectID>
   }
   ```

2. `"a generated template with an ObjectID-keyed prop compiles without a
   warning"` — `expectCompilesWithoutWarnings` on
   `Tests/CumulusViewTests/CompiledGoldens/codegen-imported-names.swift`
   (built from `packageRoot`). That file is a byte-identical copy of real
   codegen output, kept so by `CompiledGoldenTests`, and it declares
   `let authors: [ObjectID: String]`. This is the issue's case, on generated
   code, against the real `CumulusData` and `CumulusView`. Probed: it prints
   the warning on master and nothing with the fix.
3. `"no driver name but ObjectId comes with CumulusData"` —
   `expectCompileFailure(fixture: "driver-document-not-reexported.swift",
   naming: ["cannot find type 'Document' in scope"])`. The fixture:

   ```swift
   import CumulusData

   func sameType(_ id: ObjectID) -> ObjectId { id }
   func rawStage(_ stage: Document) {}  // COMPILE-FAIL
   ```

   Probed with the fix: the marked line fails at `4:24` with that message,
   and the control (the file without it) typechecks, which also pins that
   `ObjectId` and `ObjectID` are one type. The fixture must not import
   Foundation or Vapor.

**Changed test.** `DriverBoundaryTests.nothingReExportsTheDriver`: collect
every stripped line under `Sources` that contains `@_exported` as
`"<file>: <collapsed text>"` and expect the list to equal
`["Sources/CumulusData/Macros.swift: @_exported import struct MongoKitten.ObjectId"]`.
Keep the existing `#expect(files.contains("Sources/CumulusData/Database.swift"))`
guard. Display name: `"the only re-export is the scoped ObjectId import"`.
This replaces "none" with "exactly this one", which ADR 0059 authorises; it
is a tightened pin, not a loosened one, because a second `@_exported` or a
widened one still fails.

**Mutants** (run each, confirm, revert):

| Mutant | Must fail |
|---|---|
| delete the `@_exported` line | tests 1 and 2 on Swift 6.4 (they pass on 6.2.4, where the diagnostic does not exist); test 3's control on both toolchains (`cannot find type 'ObjectId'`); the driver-boundary pin |
| widen to `@_exported import MongoKitten` | test 3 (the fixture compiles); the driver-boundary pin |
| spell it `@_exported import struct BSON.ObjectId` | the driver-boundary pin only |

**Existing suites that must stay green untouched:** `PublicTypeNameTests`,
`CompiledGoldenTests`, `SourceLocationTests`, the golden harness. Probed
with the fix in place: `CompileFailTests`, `PublicTypeNameTests` and
`CompiledGoldenTests` pass; the other two do not read CumulusData.

All files under `Tests/CumulusDataTests/CompileFail/` are linted by
`bin/check` (110 columns, 4-space indent) although the target excludes them.

## Non-Goals

- Do not change `TemplateCodegen`'s preamble or any golden. The fix is in
  CumulusData.
- Do not add `BSON` to `Package.swift`, and do not write `import BSON`
  anywhere.
- Do not re-export anything else (`Document`, `Primitive`, whole modules),
  and do not add a scoped re-export "for symmetry" in CumulusQueue or
  CumulusCore.
- Do not turn `ObjectID` into a wrapper struct.
- Do not edit the body of ADR 0051, 0015 or 0013 beyond the two pointer
  notes.
- Do not add a fixture template to `Sources/CumulusFixtures/views` as the
  proof. The build passes with or without the warning, so it would prove
  nothing; test 2 reads the compiler's output instead.
- Do not change the prose-swift port (`AdminLabelRow` and friends). Going
  back to `[ObjectID: Int]` props is port work for a later port issue.
- Do not try to make the build fail on this diagnostic with compiler flags
  (`-enable-upcoming-feature`, `-Werror <group>`). If wanted, file it as a
  follow-up.

## Risks

- `@_exported` is an underscored attribute. Vapor and MongoKitten both
  depend on it, including the scoped form, and it behaved identically on
  6.2.4 and 6.4.2. Tests 1 to 3 would show a toolchain changing it.
- The no-warning tests cannot fail on Swift 6.2.4. A Linux-only run does not
  prove the fix; the macOS run does. Say so in the test's doc comment.
- `!stderr.contains("warning:")` will also fail on any unrelated warning the
  toolchain prints for these files. None today on either toolchain. That is
  the intended strictness; the failure message prints stderr.
- Test 2 reads a file owned by another test target. If
  `codegen-imported-names` is renamed or loses its `[ObjectID: …]` prop the
  test goes vacuous. Guard it: `#require` that the file's text contains
  `[ObjectID:` before typechecking.
- The compile-fixture tests read `.build/debug`; a stale build gives stale
  answers. Always `swift build --build-tests` after touching
  `Macros.swift` and before `swift test --skip-build`.
- ADR number 0059 may be taken by the time this is implemented.

## Complexity Assessment

low — one source line, one ADR record with two pointer notes, one changed
pin and three small tests on an existing harness; the fix and the planned
fixtures were probed on both toolchains.
