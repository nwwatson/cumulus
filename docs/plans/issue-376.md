# Issue #376: Gap: readonlyFields is silently ignored when its type is inferred, and a bad KeyPath traps at first save

## Understanding

`Model.readonlyFields` (ADR 0061, #374) has a `[]` default, and its type,
`[PartialKeyPath<Self>]`, is never what Swift infers for a one-type list. So
`static let readonlyFields = [\Post.subscribersNotifiedAt]` compiles, misses
the requirement, and `save` writes the field. Separately, a KeyPath `save`
cannot honour (`\.typography.headingFont`, `\.id`, a computed property) only
traps at the first `save`.

ADR 0062 (accepted, committed as
`docs/adr/0062-readonly-fields-checked-at-compile-and-boot.md`) settles the
design. Read it before starting; this plan implements exactly it:

1. `@Model` emits `static var readonlyFields: [PartialKeyPath<T>] { [] }`
   when the struct body declares nothing named `readonlyFields`, and the
   protocol extension's default is removed.
2. `@Model` reports an error on a body member named `readonlyFields` that is
   not a `static var`/`static let` annotated `[PartialKeyPath<Self>]` or
   `[PartialKeyPath<T>]` (also `Array<…>`, `Swift.` prefixes).
3. A non-trapping `Model.readonlyFieldsProblem: String?`; the
   `app.cumulus.models` setter and `registerFrameworkModel` trap on it,
   `IndexPreparer.prepare` throws `InvalidReadonlyFields`, `save` keeps
   trapping with the same message.
4. A test pins an unchanged save on the pipeline path.

Everything below was probed on a patched scratch copy of this branch
(Swift 6.4.2 macOS; the declaration forms also in `swift:6.2-noble`). The
whole test suite passed there apart from the pins this plan re-pins.

**Four things the probe found that ADR 0062 does not say. The first is a
required file; the others are flagged for the approver.**

- **`Sources/CumulusData/Macros.swift` must change.** `@Model`'s
  `@attached(extension, names: …)` list needs `named(readonlyFields)`.
  Without it every model fails with `declaration name 'readonlyFields' is
  not covered by macro 'Model'`. ADR 0062's "What it touches" omits it.
- **Hand-written conformers do exist, in tests.** ADR 0062 says "none
  exists". `Tests/CumulusDataTests/ModelTests.swift` has two and six
  `CompileFail/` fixtures have ten between them. Each needs
  `static var readonlyFields: [PartialKeyPath<X>] { [] }` or it stops
  conforming. No source target and no generator template has one.
- **Diagnostic wording differs from the ADR's sample comment, on purpose.**
  The ADR sample reads `… [PartialKeyPath<Post>]' (or 'static let'); as
  written it would not satisfy 'Model' and save would ignore it`. Two
  clauses are false in some shapes:
  - `static let readonlyFields: [PartialKeyPath<Post>] = [\.x]` does not
    compile in Swift 6 mode: `static property 'readonlyFields' is not
    concurrency-safe because non-'Sendable' type '[PartialKeyPath<Post>]'
    may have shared mutable state` (both toolchains). The message must not
    recommend it. The macro still *accepts* the `static let` spelling, as
    ADR 0062 §2 says; the compiler then refuses it loudly.
  - "it would not satisfy 'Model'" is false for a type-alias spelling,
    which §2 also refuses.

  Planned text, true for every refused shape:

  ```
  'readonlyFields' must be declared as 'static var readonlyFields: [PartialKeyPath<Post>]'; '@Model' cannot check any other spelling against the 'Model' requirement
  ```

  If the approver wants the ADR's sample text verbatim instead, only the
  string in `MacroDiagnostic` and the test pins change.
- **The extension rule holds inside the model's module only.** In the same
  module, `extension Post { static let readonlyFields = … }` is `invalid
  redeclaration of 'readonlyFields'` (probed, both toolchains, any type).
  From *another* module it compiles and is silently unused (probed). An app
  is one module, so this needs an app's test target to extend an app model;
  it was equally true before this issue. No fix is planned; the `///` says
  "in the struct body". See Risks.

## Milestone

M3 (PRD §5), before the #314 demo. The Prose need: prose-swift's `Post`
(`subscribersNotifiedAt`) and `Newsletter` (`status`, `scheduledFor`,
`sentAt`, `recipientsCount`) rely on `readonlyFields` so a stale admin `save`
cannot undo a send claim and mail every subscriber twice.

## ADR Coverage

ADR 0062 (accepted 2026-12-12, amends 0061 decision 1). It covers the
changed requirement, the macro diagnostic, the boot check and
`InvalidReadonlyFields`. No ADR edit is part of this issue: the wording
deviation and the cross-module limit above go in the PR body, not into the
accepted ADR (docs/adr/README.md: accepted records are not edited).

## Files to Touch

Sources:

- `Sources/CumulusData/Macros.swift` — add `named(readonlyFields)` to
  `@Model`'s `names:`; add `readonlyFields` to the `///` list of what the
  macro generates, with the body-only rule.
- `Sources/CumulusDataMacros/ModelMacro.swift` — scan the struct body for
  members named `readonlyFields`; diagnose or emit the default member.
- `Sources/CumulusDataMacros/MacroDiagnostic.swift` — one new diagnostic,
  `readonlyFieldsSpelling(_ typeName:)`, id `readonlyFieldsSpelling`.
- `Sources/CumulusData/Model.swift` — delete
  `public static var readonlyFields: [PartialKeyPath<Self>] { [] }` from the
  extension; rewrite the requirement's `///` and the protocol's header
  comment.
- `Sources/CumulusData/Model+Write.swift` — add `readonlyFieldsProblem`;
  `readonlyFieldNames` traps through it.
- `Sources/CumulusData/Models.swift` — the `models` setter and
  `registerFrameworkModel` trap on a problem; `///` updated.
- `Sources/CumulusData/IndexPreparer.swift` — `prepare` throws
  `InvalidReadonlyFields` first; the type is declared here beside
  `IndexPrepareError`; `prepare`'s `///` says so.

Tests:

- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — 16 expansion pins
  gain the emitted member; new diagnostic and accepted-spelling cases.
- `Tests/CumulusDataTests/ModelTests.swift` — both hand conformers declare
  `readonlyFields`; the header comment says why.
- `Tests/CumulusDataTests/CompileFail/or-nested-text.swift`,
  `wrong-root-index-keypath.swift`, `wrong-root-keypath.swift`,
  `validation-wrong-root-keypath.swift`, `update-all-without-changes.swift`,
  `query-type-names-beside-vapor.swift` — every hand conformer declares
  `readonlyFields`.
- `Tests/CumulusDataTests/CompileFail/readonly-fields-in-extension.swift`
  (new) — real `@Model`, the declaration in an extension.
- `Tests/CumulusDataTests/CompileFail/readonly-fields-inferred-type.swift`
  (new) — real `@Model`, an unannotated `static let` in the body.
- `Tests/CumulusDataTests/CompileFail/readonly-fields-hand-conformance.swift`
  (new) — a hand conformer without the member does not conform.
- `Tests/CumulusDataTests/CompileFailTests.swift` — pass the macro plugin
  to `swiftc`; three new cases; header comment names them.
- `Tests/CumulusDataTests/ReadonlyFieldsIntegrationTests.swift` — re-pin the
  trap message; add problem, boot-trap, prepare-throw and unchanged-save
  cases.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet after the
  "Bulk writes and walks" bullet (the skill is silent on `readonlyFields`
  today).
- `docs/issues/m3/README.md` — add the #376 box directly under the #366
  line.

Not touched, checked: `Sources/cumulus` generator templates and
`Tests/CumulusCLITests/Goldens` (all use `@Model`, none declares
`readonlyFields`, goldens hold source not expansions); `EmbeddedMacro`;
`docs/adr/*`; prose-swift (builds unchanged, see step 9).

## Order of Operations

Step 0. `git fetch && git rebase origin/master` if the branch has drifted.

1. **Macro: check and emit.** In `ModelMacro.expansion`, after
   `StoredProperties` and the `missingID` check, classify the body as
   absent / declared / refused:
   - Walk `structDecl.memberBlock.members`.
   - A `VariableDeclSyntax` binding whose pattern is `readonlyFields` (or
     `` `readonlyFields` ``) is accepted only when the declaration has the
     `static` modifier and the binding's own type annotation, whitespace
     removed, is one of: `[K]`, `Array<K>`, `Swift.Array<K>` where `K` is
     `PartialKeyPath<R>` or `Swift.PartialKeyPath<R>` and `R` is `Self`,
     the struct's name token, or `type.trimmedDescription` without
     whitespace (`Outer.M` for a nested struct). Build the accepted set as
     explicit strings; do no substring replacement.
   - Any other binding of that name, and any other member whose
     `asProtocol(NamedDeclSyntax.self)?.name.text` is `readonlyFields`
     (a `func`, a nested type, a `typealias`), is diagnosed with
     `MacroDiagnostic.readonlyFieldsSpelling(structDecl.name.text)`,
     anchored at the name (`binding.pattern` / `named.name`).
   - Refused: return `[]` like every other diagnostic (extend the existing
     `guard`). The check runs even when another diagnostic fired, so all
     are reported at once.
   - Absent: append
     `"\(properties.access)static var readonlyFields: [PartialKeyPath<\(typeName)>] {\n    []\n}"`
     after `fieldPath` and before `stampTimestamps`. `properties.access`
     gives `public `/`package ` as for `collection`.
   - Declared: emit nothing.

   Soundness does not rest on this syntactic check: with the default gone,
   an accepted declaration that does not really satisfy the requirement is
   a `does not conform to protocol 'Model'` error, never a silent miss.
   The check exists so the error is on the developer's line with a remedy.
   Members inside `#if` are not seen; the emitted default then collides
   (`macro expansion @Model:…: invalid redeclaration`, probed), which is
   loud and needs no handling.

   Verify: `swift build --target CumulusDataMacros`.
2. **Macro declaration.** Add `named(readonlyFields)` in `Macros.swift`
   (between `named(fieldPath)` and `named(stampTimestamps)`), update its
   `///`.
3. **Requirement.** In `Model.swift` remove the default. Rewrite the
   requirement's `///`: no "Defaults to none"; `@Model` supplies an empty
   list when the struct body declares none; it must be declared in the
   struct body with exactly this annotation (an extension is a
   redeclaration error, another spelling is a `@Model` error); a KeyPath
   that is not a top-level stored field other than `id` stops the app when
   the model is registered in `app.cumulus.models`, `db prepare` reports it
   as an error, and an unregistered model traps at its first save; "a debug
   build prints the message, a release build stops without it (ADR 0021)".
   Fix the protocol header sentence that lists what defaults to none.
4. **Hand conformers.** Add
   `static var readonlyFields: [PartialKeyPath<X>] { [] }` to the two
   structs in `ModelTests.swift` and the ten in the six fixtures listed
   above. Verify: `swift build --build-tests` is clean. (In the probe,
   `ModelTests.swift` was the only compile failure in the whole tree after
   steps 1-3; the fixtures fail at test time, not build time.)
5. **Resolution.** In `Model+Write.swift`, one private resolver walks
   `readonlyFields` in order and stops at the first problem; checks in this
   order per KeyPath:
   - `fieldPath(keyPath)` is `nil`:
     `"\(Self.self).readonlyFields: \(keyPath) is not a stored field of \(Self.self); a computed property, an array element and a path through an optional are not (ADR 0061 §1, ADR 0062)"`
   - the path is `_id`:
     `"\(Self.self).readonlyFields: \(keyPath) is _id, which save never changes; remove it (ADR 0061 §1, ADR 0062)"`
   - the path contains `.` (ADR 0062's sample, verbatim shape):
     `"\(Self.self).readonlyFields: \(keyPath) is \(path), which is not a top-level stored field save can leave alone (ADR 0061 §1, ADR 0062)"`

   `static var readonlyFieldsProblem: String?` (internal) returns the
   message or `nil`. `readonlyFieldNames` returns the names or
   `preconditionFailure(message)`. It no longer calls `Condition.path`, so
   a computed property now gets the first message instead of `Condition`'s
   query message. `save` is unchanged.
6. **Boot.** In `Models.swift`:
   - `models` setter: for each new value, `if let problem =
     model.readonlyFieldsProblem { preconditionFailure(problem) }`, then
     store.
   - `registerFrameworkModel`: same check before appending.
   - `///` on `models`: a model left out gets no indexes *and no boot check
     of its `readonlyFields`*; setting the list stops the app on a bad
     readonly KeyPath (message in debug builds only).
7. **Prepare.** In `IndexPreparer.swift`:
   - `package struct InvalidReadonlyFields: Error, Sendable, Equatable,
     CustomStringConvertible { package let message: String }` with
     `description` returning `message`. `package`, like `IndexPreparer` and
     `IndexPrepareError`: no caller outside the package can reach it, so it
     adds no public name (ADR 0023 audit not triggered).
   - First statement of `prepare`: for each model, throw
     `InvalidReadonlyFields(message:)` on a problem. `DatabasePrepareCommand`
     already prints `error: \(error)` and exits 1; no change there.
8. **Tests** (see Test Strategy), then the SKILL bullet and the ledger box:
   - SKILL bullet, in the house voice: `readonlyFields` (ADR 0061, 0062) —
     `static var readonlyFields: [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }`
     in the struct body, spelled exactly so; `save` leaves those fields as
     stored, `create`/`insert`/`updateAll` still write them; another
     spelling or an extension is a compile error; a path that is not a
     top-level stored field stops the app at `app.cumulus.models = …`.
   - Ledger: `- [x] #376 — Gap: readonlyFields is silently ignored when its
     type is inferred, and a bad KeyPath traps at first save (ADR 0062;
     found reviewing #374)`.
9. **prose-swift proof.** prose-swift's local checkout is on a stale branch
   and must not be touched. Build its `origin/master` against this branch
   in a scratch directory:

   ```sh
   T=$(mktemp -d)
   git -C ~/Projects/full-stack-vapor/prose-swift fetch origin
   mkdir $T/prose-swift $T/cumulus
   git -C ~/Projects/full-stack-vapor/prose-swift archive origin/master | tar -x -C $T/prose-swift
   git archive "$(git write-tree)" | tar -x -C $T/cumulus   # after `git add -A` of the work, or use HEAD once committed
   (cd $T/prose-swift && swift build --build-tests && swift test)
   ```

   Probed with the scratch patch: `swift build --build-tests` completes
   (128 s). `Post.swift:60` and `Newsletter.swift:73` both declare
   `static var readonlyFields: [PartialKeyPath<…>] { … }` in the struct
   body, so neither changes. Then confirm the fields are kept: prose-swift's
   own claim tests pass in `swift test` (they need MongoDB). State the
   result in the PR body.
10. **Gate.** `swift format` the changed files, `bin/check` on the default
    database. Then the Linux probe: the tree piped by `tar` (no `.build`)
    into `swift:6.2-noble`, `swift build --build-tests` and
    `swift test --filter CompileFailTests` on its native filesystem. The
    three new fixtures are the only Linux proof of the macro's behaviour
    (`CumulusDataMacrosTests` is not built on Linux).

## Test Strategy

**Macro expansion tests** (`ModelMacroTests.swift`, Swift Testing,
`expandsTo`):

- Re-pin, not a regression: the 16 expansion cases in
  `ModelMacroExpansionTests` gain, after `fieldPath`'s closing brace and
  before `stampTimestamps` where present:

  ```swift
      static var readonlyFields: [PartialKeyPath<Category>] {
          []
      }
  ```

  with `public ` on `publicStructGetsPublicMembers` and
  `publicStructWithQualifiedDateGetsPublicStamper`, and `Outer.M` as the
  root on `nestedModelNamesNoTypeOrDefault`. Take the exact text from the
  tool's `-`/`+` diff. The 25 other cases (diagnostics, `@Embedded`) are
  unaffected.
- New, suite `@Model diagnostics` — each expects the struct unchanged, no
  extension, and one `DiagnosticSpec` with the full message at the member's
  name (line and column from the tool's output):
  - `static let readonlyFields = [\Post.at]` (no annotation);
  - `static var readonlyFields: [KeyPath<Post, Date?>] { … }`;
  - `static var readonlyFields: [WritableKeyPath<Post, Date?>] { … }`;
  - `static var readonlyFields: [PartialKeyPath<Other>] { … }` (another root);
  - `var readonlyFields: [PartialKeyPath<Post>] { … }` (instance);
  - `static func readonlyFields() -> [PartialKeyPath<Post>]`;
  - `static var readonlyFields: Paths { … }` (a type alias).
- New, suite `@Model expansion` — accepted spellings emit no
  `readonlyFields` member: `[PartialKeyPath<Post>]`,
  `[PartialKeyPath<Self>]`, `Array<PartialKeyPath<Post>>`,
  `Swift.Array<Swift.PartialKeyPath<Post>>`, a `static let` with the
  annotation, and a nested struct spelled `[PartialKeyPath<Outer.M>]`.
  One full expansion pin plus a small helper-free set of short structs is
  enough; do not add six full-length pins if one parameterised source with
  an `id`-only struct keeps each under 40 lines.

**Compile-fail fixtures** (`CompileFailTests`, real `swiftc`):

- Harness change: `typecheckArguments(for:)` appends
  `-load-plugin-executable <debug>/<tool>#CumulusDataMacros` when the tool
  exists, where `<tool>` is `CumulusDataMacros-tool` (Linux native build,
  probed) or `CumulusDataMacros` (macOS, probed). Each negative's existing
  positive control proves the plugin loaded: without it `@Model` does not
  expand and the control fails.
- `readonly-fields-in-extension.swift`: `@Model("posts") struct Post` with
  `var at: Date?`; `extension Post { static let readonlyFields = [\Post.at]
  // COMPILE-FAIL }` with the marked line on its own line. Naming:
  `invalid redeclaration of 'readonlyFields'`. Probed: error at the marked
  line, both toolchains.
- `readonly-fields-inferred-type.swift`: the same declaration inside the
  struct body. Naming: `'readonlyFields' must be declared as`,
  `[PartialKeyPath<Post>]`. Probed at the marked line, both toolchains.
- `readonly-fields-hand-conformance.swift`: a struct with `id`, `title` and
  `fieldPath`, then `extension Post: Model {}  // COMPILE-FAIL`. Naming:
  `does not conform to protocol 'Model'`,
  `protocol requires property 'readonlyFields'`. Probed on macOS. This is
  the pin that fails if the `[]` default is ever put back; nothing else
  would.
- The six edited fixtures keep passing; their controls prove the added
  member is right.

**Runtime tests** (`ReadonlyFieldsIntegrationTests.swift`):

- Add a third probe model beside `Kiln` and `Shelf`: a `@Model` with a
  computed `var size: Int { tags.count }` and
  `readonlyFields { [\.size] }`.
- Suite `readonlyFields traps` (no MongoDB needed):
  - `readonlyFieldsProblem` for each probe model, no trap: `Kiln` →
    has prefix `Kiln.readonlyFields: ` and contains
    `is glaze.colour, which is not a top-level stored field`; `Shelf` →
    prefix and `is _id, which save never changes`; the computed one →
    prefix and `is not a stored field of`; `Claimable` → `nil`. Never
    assert the KeyPath's own rendering: a computed component prints
    `\Rack.size` on macOS and `<computed 0x…>` on Linux.
  - Re-pin `embeddedPathTraps`: the stderr assertion becomes
    `Kiln.readonlyFields: ` and `is glaze.colour, which is not a top-level
    stored field`, inside the existing `#if DEBUG`. Not a regression: the
    message gained the KeyPath and ADR 0062.
  - New `computedPathTraps` on `readonlyFieldNames`: debug stderr contains
    the model name and `readonlyFields` (the issue's nit).
  - New boot trap: `#expect(processExitsWith: .failure, observing:
    [\.standardErrorContent]) { try await withApp { app in
    app.cumulus.models = [<bad model>.self] } }`; debug stderr contains
    `<Model>.readonlyFields: `. Probed: stderr starts
    `CumulusData/Models.swift:…: Fatal error: Rack.readonlyFields: …`.
  - New framework trap: the same with
    `app.cumulus.registerFrameworkModel(<bad model>.self)`.
  - `idTraps` stays.
- Suite `Readonly fields integration` (real MongoDB, skips when absent):
  - `prepare` throws: drop `readonly_probe`, call
    `IndexPreparer.prepare(models: [Claimable.self, Kiln.self], …)`,
    expect `InvalidReadonlyFields` whose message has the `Kiln` prefix,
    then `IndexPreparer.listedIndexes(of: Claimable.collection, on: db)`
    is `nil`: the valid model listed first was not prepared, so the check
    ran before the server was touched. This case does its own setup; it
    cannot use `withClaimables`, which prepares first.
  - Unchanged save on the pipeline path: create at clock `t0`, `save` at
    `t0` (this first save *does* modify: `$mergeObjects` moves the readonly
    fields to the end), then witness through the driver that an identical
    `Claimable.replacementKeeping(["claimedAt", "count"], of: post)` update
    reports `updatableCount == 1` and `updatedCount == 0`, then `save` at
    `t0` again and expect no throw. Probed: the witness is `1 / 0`, the
    save succeeds, and the mutant `guard reply.updatedCount > 0` makes it
    throw `ModelNotFound`. Without the witness and the same clock the test
    would pass on a save that modified something.
- Existing suites that set `app.cumulus.models` or call `prepare` with
  valid models are the positive control (all passed in the probe).

`ModelTests` keeps pinning the pluralised `collection` default; only its
conformers change.

## Non-Goals

- No edit to ADR 0061, 0062 or 0013's expansion listing.
- No fix for the cross-module extension (a runtime probe cannot see a
  static that is not the witness; ADR 0062 rejected that route).
- No `try app.cumulus.checkModels()`, no throwing setter, no change to
  `DatabasePrepareCommand`'s output or exit codes.
- Do not make `InvalidReadonlyFields` or `readonlyFieldsProblem` public.
- Do not give `indexes`/`validations` the same treatment; their inferred
  types match the requirement.
- Do not teach the macro generic argument lists (`[PartialKeyPath<Box<T>>]`
  is refused; `Self` and `Box` are accepted and say the same thing).
- Do not change `replacementKeeping`, field order, or `save`'s control flow.
- Do not change `Condition.path` or its message.
- Do not change prose-swift or its local checkout; do not add
  `readonlyFields` to generator templates.
- Do not reword the trap to `fatalError` to print in release builds
  (ADR 0021).

## Risks

- **The macro `names:` list.** Forgetting `named(readonlyFields)` fails
  every model in every target at once; do step 2 with step 1.
- **Wording deviation** from the ADR's sample message (Understanding). It
  needs the approver's nod; the fallback is a one-string change.
- **Cross-module extension** stays silent (Understanding). Mention it in
  the PR body as a known limit of ADR 0062 §1's "any extension collides".
- **Plugin path in the compile-fail harness** is a build-layout detail
  like the module maps the harness already reads. The controls fail loudly
  if it moves. The third fixture's note text
  (`protocol requires property 'readonlyFields'`) was probed on macOS
  only; confirm it in the container run of step 10.
- **Trap messages print in debug builds only.** Every stderr assertion
  stays inside `#if DEBUG`, and no doc comment may say "stops with a
  message" without "in a debug build".
- **Apps that already ran `g auth`/scaffold** are unaffected: they use
  `@Model`. An app with a hand-written `Model` conformer (none known)
  stops compiling until it declares the member; that is ADR 0062 §1.
- **A model registered twice or in tests with a bad list** now stops the
  test process at the setter instead of at `save`; exit tests are the only
  way to observe it.
- **Shared test database.** The new integration cases write only
  `readonly_probe`, which this suite already owns and drops.

## Complexity Assessment

medium — the design is settled and probed end to end, but it spans the
macro, the protocol, three runtime entry points, 16 re-pinned expansions,
a harness change for real-macro compile-fail fixtures, and a Linux
container check.

## Amendment — review round 1 (PR #377)

The reviewer raised one Blocking finding, which this plan now closes. The orchestrator has already updated ADR 0062 §1 to match.

1. **Instance twin.**
   - In `Sources/CumulusDataMacros/ModelMacro.swift`, always emit an unavailable instance member alongside the static one. Emit it both when the default static member is emitted (`.absent`) and when the body declares the static member (`.declared`). Use `properties.access` for its access level:
     ```swift
     @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<T>]' in the struct body")
     var readonlyFields: Never {
         fatalError()
     }
     ```
   - Confirm that the conformance, `T.readonlyFields`, the emitted `init(from:)`/`encode(to:)` and `fieldPath` are unaffected.
   - Confirm that warnings-as-errors stays clean, both in the expansion and at the use sites.
   - If `fatalError()` in an unavailable getter warns, use whatever body compiles cleanly, and report what you chose.
2. **`@Model`'s `names:`.** `named(readonlyFields)` already covers the twin, since it is the same name. Verify this.
3. **Re-pin.** Re-pin the macro expansion tests, including the accepted-spelling (`.declared`) tests, which now expect the twin.
4. **New compile-fail fixture** `Tests/CumulusDataTests/CompileFail/readonly-fields-instance-in-extension.swift`. It contains `extension M { var readonlyFields: [PartialKeyPath<M>] { [] } }` and expects `invalid redeclaration of 'readonlyFields'`. Add a test for it in `CompileFailTests.swift`.
5. **Docs.**
   - `Sources/CumulusData/Macros.swift` and the `Model.readonlyFields` `///` in `Model.swift` must state the real rule: `readonlyFields` counts only when declared in the struct body.
   - Same-module extensions, static or instance, are redeclaration errors.
   - Other-module extensions and protocol-extension or constrained-extension defaults are silently unused. These are known limits, per ADR 0062 §1.
   - Update the cumulus-conventions SKILL bullet if it says otherwise.
6. **Not in scope:**
   - Should-fix 2 (release-build trap message): this is recorded in ADR 0062 §3 and follows ADR 0021.
   - Should-fix 3 (misspelt name).
   - The nits.
