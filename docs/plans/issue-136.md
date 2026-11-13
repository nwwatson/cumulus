# Issue #136: Macro diagnostics: redundant conformance, qualified/defaulted id, let defaults, multi-binding, container name

## Understanding

Five declaration shapes an app developer can write under `@Model` /
`@Embedded` either put a swiftc error inside the macro's expansion buffer or
are refused with a message that misnames the problem. All five are visible
from syntax, so the fix lives entirely in `Sources/CumulusDataMacros/`. The
issue is a `kind:chore` follow-up from the review of PR #135 (#102); it
names no Prose file and needs none (not `kind:gap` / `area:port`). Its
blocker, #102, is merged and ticked.

**Baseline, observed (not inferred).** A scratch copy of `HEAD` (a58f16f),
Swift 6.4.2 on macOS, one fixture file added to `CumulusDataTests`:

| shape | what happens today |
|---|---|
| `@Model("a") struct A: Model { var id: ObjectID }` | `macro expansion @Model:1:31: error: redundant conformance of 'A' to protocol 'Model'` |
| `@Embedded struct E: Embedded { var x = 1 }` | `macro expansion @Embedded:1:31: error: redundant conformance of 'E' to protocol 'Embedded'` |
| `var id: CumulusData.ObjectID` | `'@Model' struct … needs a stored property 'id: ObjectID'` on the struct name |
| `var id: ObjectID = ObjectID()` | the same message |
| `let x: Int = 5` | `immutable value 'self.x' may only be initialized once`, in the expansion. It is a definite-initialization error, so it only appears once the file otherwise type-checks — other errors in the module hide it |
| `var a, b: Int` | two errors, `stored property 'a' …` and `stored property 'b' needs a type annotation or a literal initializer '@Model' can read` |
| `var c: String` | three errors in the expansion: `cannot assign to value: 'c' is a 'let' constant`, `cannot assign value of type 'String' to type 'KeyedDecodingContainer<…>'` (in `init(from:)`) **and** `no exact matches in call to instance method 'encode'` (in `encode(to:)`, where the argument `c` is the container) |

**Decisions on the either/or items.** Each was applied to the scratch copy
and run; § Test Strategy quotes the observed output.

- **Item 2 — accept both forms.** `var id: CumulusData.ObjectID` and
  `var id: ObjectID = ObjectID()` (and the two combined) expand. Neither
  refusal had a reason: the qualified spelling is the same type, and a
  defaulted id is what lets `Post(title: "x")` omit the id in the memberwise
  initializer, which is the declaration a Rails developer reaches for. A
  message would have to say "remove the default" with no reason to give.
  One rule comes with it: **`@Model`'s `id` is always decoded with `decode`,
  never `decodeIfPresent … ?? <default>`**. The default mints an id for a
  new value; a stored document always has `_id`, and a decode that lacks it
  (a projection, a hand-built JSON body) must keep throwing rather than
  silently produce a fresh id that a later save would insert as a second
  document. `@Embedded` is unaffected: there `id` is an ordinary field and
  its default applies as for any other.
  `ObjectId` (MongoKitten's spelling) stays refused with the existing
  message, which is true of it and names the fix.
- **Item 4 — diagnose, do not expand.** One error per multi-binding
  declaration: `'@Model' reads one stored property per declaration; declare
  'a', 'b' separately`. Applying the shared annotation means reimplementing
  Swift's rule for which bindings a trailing annotation covers
  (`var a, b: Int`, `var a = 1, b: Int`, `var a: Int, b = 2`), for a style
  no Prose model uses — more magic than it is worth. The issue's suggested
  wording ("one stored property per line") is not used because
  `var a: Int; var b: Int` on one line is fine; "per declaration" is true
  of every shape.
- **Item 5 — qualify with `self.`, keep the container named `c`.** The
  generated `init(from:)` assigns `self.<name> = try c.…` and the generated
  `encode(to:)` passes `self.<name>`. Renaming the container only moves the
  collision to another name, and a compiler-unique name
  (`context.makeUniqueName`) would put `__macro_local_…` on every line of
  every pin and of ADR 0013's listing. `self.` is needed in **both**
  functions — the baseline table shows `encode(to:)` breaks too, which the
  issue's text ("assign through `self.<name> = …`") does not mention.

**Item 3** has no choice: report at the binding, expand nothing. Wording in
the repo's quoting style rather than the issue's backticks: `stored property
'x' is a 'let' with a default value, which '@Model' cannot decode; declare
it with 'var'`.

**Item 1** has no choice either, but has a trap the issue does not name:
the test helper `expandsTo` builds `MacroSpec(type:)` with no conformances,
and swift-syntax's test `MacroSystem` passes that list verbatim as
`conformingTo`. Once the macro honours `protocols`, every existing pin
would lose its `: CumulusData.Model` clause unless the helper passes the
conformance. The helper change is part of this issue.

**Interpretation flagged.** Acceptance criterion 2 allows the `Category`
pin to change "where item 5's fix alters the generated assignments". This
plan reads that as covering the `encode(to:)` argument lines as well as the
`init(from:)` assignments, because the fix is incomplete without them.
Nothing else in the pin changes (the conformance clause, `CodingKeys`,
`fieldPath` are byte-identical).

**Truth conditions of the messages** (derived from every path through the
scan, not sampled):

| message | shapes that reach it | every clause true? | remedy works? |
|---|---|---|---|
| `…reads one stored property per declaration; declare 'a', 'b' separately` | any non-`static` `var`/`let` with two or more bindings (`var a, b: Int`; `var p = 1, q = 2`; `let a = 1, b = 2`). Computed properties cannot be multi-binding; `static` is skipped before the check | yes | yes |
| `…'x' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'` | a single-binding, non-`static`, stored `let` with an initializer, annotated or not | yes — it is Swift's own rule (synthesized `Decodable` skips such a property with a warning) | yes |
| `…needs a stored property 'id: ObjectID'` | no instance property `id`; `id` computed or `static`; `id` of another type (`String`, `ObjectId`, `ObjectID?`) | yes | yes |

The third row is why the missing-id check changes shape: today
`var id, other: ObjectID` and `var id = ObjectID()` would get the scan's
diagnostic *and* "needs a stored property 'id'", and the second is false or
redundant there. New rule: **the missing-id error is not reported when the
scan already reported a diagnostic on a binding named `id`** (multi-binding
or unreadable). `let id: ObjectID = ObjectID()` gets the `let` diagnostic
only — its id is otherwise valid.

## Milestone

M1 (Read path — ODM + Prose public pages). The Prose need is the model
layer every M1 page reads through: #102 shipped `@Model`/`@Embedded`, and
its review found these five shapes. No Prose model (draft 21) contains
them; the pull is that the port's models are the first Cumulus models
anyone writes, and a wrong or buffer-located error on a first declaration
is a cost the port pays in every later model issue. The issue is already
on the M1 ledger (`docs/issues/m1/README.md`, "Follow-ups filed during
M1").

## ADR Coverage

**No new app-developer-facing API, so no ADR is required.** No type,
function, macro parameter or attribute is added; `@Model` and `@Embedded`
keep their signatures and their `@attached(extension, conformances:, names:)`
declarations. ADR 0013 covers everything touched: §1 (the macro, its
generated members, its compile-time diagnostics) and "What `@Model` expands
to".

Two things an implementer or reviewer might take for ADR matters, with the
position this plan takes:

- **The `id`-is-always-required decode rule** narrows ADR 0013 §1's
  "`init(from:)` applies declared defaults to missing keys" for one
  property that ADR 0013 could not have had in mind (a defaulted `id` was
  refused until now). It is recorded in the `@Model` doc comment and the
  conventions skill, and pinned by tests. **Settled by the maintainer
  (2026-11-12): accept the defaulted `id`, treat the rule as a consequence
  of ADR 0013, no new ADR.** Review should not reopen this; refusing a
  defaulted `id` was considered and declined.
- **The `self.` prefix** makes the pinned expansion differ from ADR 0013's
  listing in one more way. The listing is illustrative and the pin already
  differs from it (`BasicFormat` layout, the `_cumulusEmbeddedFieldPath`
  lines); accepted ADRs are not edited for sample drift
  (`docs/adr/README.md`). The suite comment (criterion 3) is where the
  difference is stated.

## Files to Touch

- `Sources/CumulusDataMacros/StoredProperties.swift` — the scan: one
  diagnostic per multi-binding declaration (item 4); `let` + initializer
  diagnostic (item 3); expose "was anything reported" and "which binding
  names were reported" instead of a failable `init?` so `ModelMacro` can
  apply the missing-id rule. Emitters: `self.`-qualified assignments in
  `init(from:)` and `self.`-qualified arguments in `encode(to:)` (item 5);
  `init(from:)` takes the id key so `@Model`'s `id` ignores its default
  (item 2).
- `Sources/CumulusDataMacros/MacroDiagnostic.swift` — two new cases,
  `multipleBindings` and `letWithDefault`, each documented like its
  neighbours; `missingID`'s doc comment updated to the shapes that still
  reach it.
- `Sources/CumulusDataMacros/ModelMacro.swift` — replace the separate
  syntax walk for `id` (lines 24–32) with a check on the scanned property:
  non-optional, type spelled `ObjectID` or `CumulusData.ObjectID`, default
  allowed; suppress `missingID` when the scan already reported `id`; emit
  `: CumulusData.Model` only when `protocols` is non-empty (item 1).
- `Sources/CumulusDataMacros/EmbeddedMacro.swift` — emit
  `: CumulusData.Embedded` only when `protocols` is non-empty; adapt to the
  non-failable scan.
- `Sources/CumulusData/Macros.swift` — doc comments only: `@Model`'s `id`
  may be qualified and may carry a default, which is not applied on decode;
  one stored property per declaration; a `let` cannot carry a default. Same
  two sentences for `@Embedded` where they apply.
- `Tests/CumulusDataMacrosTests/MacroTesting.swift` — `expandsTo` passes
  the conformance the compiler would (`Model` / `Embedded`) by default and
  takes a parameter to pass none (the hand-written-conformance case).
- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — suite comment
  (criterion 3); five existing expansion pins re-blessed for `self.`; new
  expansion and diagnostic tests (§ Test Strategy).
- `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift` — two existing
  pins re-blessed for `self.`; new tests.
- `Tests/CumulusDataTests/ModelMacroTests.swift` — real-compiler fixtures
  and a runtime suite for the shapes that now expand; this is the only
  proof that runs on Linux (the macro-expansion target is macOS-only,
  `Package.swift` lines 205–214).
- `.claude/skills/cumulus-conventions/SKILL.md` — "ODM idioms", the Models
  bullet: one clause saying `id` may be declared `= ObjectID()` and that
  this default is for new values only.
- `docs/issues/m1/README.md` — tick the #136 box (line 127), in the same
  PR.

No change to `Package.swift`, to `Sources/CumulusData/Model.swift` /
`Embedded.swift`, to the fixture app, or to `Sources/cumulus/AppTemplate`
(the generator is untouched, so the generator build is not required).

## Order of Operations

0. Fetch and rebase on `origin/master`; confirm
   `Sources/CumulusDataMacros/` is unchanged from a58f16f (the line numbers
   above assume it).
1. **Test helper first.** Give `expandsTo` its conformance parameter,
   defaulting to passing `Model` for the `Model` spec and `Embedded` for
   the `Embedded` spec. Run `swift test --filter CumulusDataMacrosTests`:
   all 14 existing tests still pass, because the macro still ignores
   `protocols`. This isolates the helper change from the macro change.
2. **Item 1.** Both macros emit the inheritance clause only when
   `protocols` is non-empty; the clause text stays the hard-coded
   `CumulusData.Model` / `CumulusData.Embedded` (do not echo the compiler's
   spelling of `protocols` — the pin depends on the qualified name). Add
   the two "hand-written conformance emits no clause" expansion tests.
   Existing pins unchanged.
3. **Item 5.** `self.` in both emitters. Re-bless the seven existing
   expansion pins: in each, every `init(from:)` assignment gains `self.` on
   the left and every `encode(to:)` call gains `self.` on its first
   argument; nothing else moves. Add the property-named-`c` pin.
4. **Scan restructure, items 3 and 4.** Make the scan report without
   failing construction, record the reported binding names, add the two
   diagnostics. Order inside the loop: skip `static`; multi-binding →
   one diagnostic anchored at the binding list, then next declaration;
   skip computed; `let` with initializer → diagnostic anchored at the
   binding; then the existing readability check, independently (a
   `let y = Status.draft` reports both, since both must be fixed). Both
   macros return no extension when anything was reported, as today.
5. **Item 2.** `ModelMacro` judges `id` from the scanned properties;
   `init(from:)` emits plain `decode` for `@Model`'s `id` whatever its
   default; `missingID` suppression rule. A side effect to keep, not to
   "fix": `var id: ObjectID { didSet { … } }` is a stored property and is
   now accepted (the old walk refused any accessor block).
6. Real-compiler fixtures and the runtime suite in
   `Tests/CumulusDataTests/ModelMacroTests.swift`.
7. Doc comments (`Macros.swift`, `MacroDiagnostic.swift`), the suite
   comment, the conventions-skill clause.
8. Tick the ledger box. `swift format --in-place` on the touched files
   (line length is 110 — the new diagnostic strings need wrapping in the
   tests), then `bin/check`.
9. Linux: `CumulusDataTests` is where items 1, 2 and 5 are compiled by the
   real 6.2 compiler. Run that suite in a `swift:6.2-noble` container on
   its native filesystem (pipe `git archive "$(git write-tree)"` in; do not
   bind-mount) and record the result in the PR body, per CLAUDE.md. The
   planner's patched copy passed there (§ Risks); this step confirms the
   real branch does.

## Test Strategy

All Swift Testing. No goldens are involved (no template-compiler change),
no Mongo is needed (the runtime tests use `BSONEncoder`/`BSONDecoder`
directly, as the existing suite does), and no generator changes.

**Existing pins that change, and why that is not a regression.** Seven
expansion tests — `categoryExpandsAsInADR0013`,
`publicStructGetsPublicMembers`, `letPropertiesAreStored`,
`optionalWithDefaultDecodesIfPresentThenDefaults`,
`computedAndStaticAreSkipped` (ModelMacroTests) and
`typographyExpandsWithFieldKeyPaths`, `idIsNotRenamed` (EmbeddedMacroTests)
— change only by the `self.` prefix described in step 3; criterion 2
permits it for `Category` and the other six follow from the same emitter.
The seven existing diagnostic tests must pass **unchanged**; if one moves,
the missing-id rule was implemented wrongly.

**New in `Tests/CumulusDataMacrosTests/ModelMacroTests.swift`.**

`@Suite("@Model expansion")`:

- `handWrittenConformanceEmitsNoClause`, with the helper passing no
  conformances. This one test also pins items 2 and 5; the planner's
  patched copy produced exactly this for
  `@Model("things") struct Thing: Model { var id: CumulusData.ObjectID = ObjectID(); var c: String }`:

  ```
  extension Thing {
      static var collection: String {
          "things"
      }

      enum CodingKeys: String, CodingKey {
          case id = "_id", c
      }

      init(from decoder: any Decoder) throws {
          let c = try decoder.container(keyedBy: CodingKeys.self)
          self.id = try c.decode(CumulusData.ObjectID.self, forKey: .id)
          self.c = try c.decode(String.self, forKey: .c)
      }

      func encode(to encoder: any Encoder) throws {
          var c = encoder.container(keyedBy: CodingKeys.self)
          try c.encode(self.id, forKey: .id)
          try c.encode(self.c, forKey: .c)
      }

      static func fieldPath(_ keyPath: PartialKeyPath<Thing>) -> CumulusData.FieldPath? {
          if keyPath == \Thing.id {
              return "_id"
          }
          if keyPath == \Thing.c {
              return "c"
          }
          if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \Thing.c, prefix: "c") {
              return path
          }
          return nil
      }
  }
  ```

  The line to look at is `self.id = try c.decode(…)`: no `decodeIfPresent`,
  no `?? ObjectID()`. Prefer splitting this into three tests named for what
  each pins (`handWrittenConformanceEmitsNoClause`,
  `defaultedQualifiedIDStaysRequired`, `propertyNamedCDoesNotShadowTheContainer`)
  if the single pin reads as overloaded; the content is the same.

`@Suite("@Model diagnostics")` — each expands to the source minus the
attribute. Lines and columns below are from the patched copy; the struct
header is line 2, members start on line 3, four-space indent:

| test | member line(s) | diagnostics, in order |
|---|---|---|
| `refusesMultipleBindings` | `var id: ObjectID` / `private var a, b: Int` / `var p = 1, q = 2` | at the first binding name of each declaration (column 17 for the `private var` line, 9 for the other): `'@Model' reads one stored property per declaration; declare 'a', 'b' separately`, then the same for `'p', 'q'` |
| `refusesALetWithADefault` | `var id: ObjectID` / `let x: Int = 5` / `let y = Status.draft` | column 9 of each: the `let` message for `x`; the `let` message for `y` followed by the existing unreadable message for `y` |
| `multiBindingIDIsNotAlsoReportedMissing` | `var id, other: ObjectID` | exactly one: `…declare 'id', 'other' separately` at 3:9 |
| `unreadableIDIsNotAlsoReportedMissing` | `var id = ObjectID()` | exactly one: the unreadable message for `id` at 3:9 |
| `letIDWithADefaultIsReportedOnce` | `let id: ObjectID = ObjectID()` | exactly one: the `let` message for `id` at 3:9 |
| `refusesTheDriverSpellingOfTheIDType` | `var id: ObjectId = ObjectId()` | exactly one: the existing missing-id message at 2:8 — pins that accepting a default did not widen the accepted *types* |

The `let` message, verbatim: `stored property 'x' is a 'let' with a default
value, which '@Model' cannot decode; declare it with 'var'`.

**New in `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift`.**

- `handWrittenConformanceEmitsNoClause` — `@Embedded struct E: Embedded, Equatable { var x = 1 }`
  with no conformances passed expands to `extension E {` with the usual
  five members.
- `defaultedIDIsAnOrdinaryField` — `@Embedded struct Link { var id: String = "" }`
  pins `self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""`:
  the required-id rule is `@Model`'s alone.
- `refusesMultipleBindings` and `refusesALetWithADefault` — one shape each,
  pinning that the message says `'@Embedded'`.

**New in `Tests/CumulusDataTests/ModelMacroTests.swift`** (compiled on both
platforms; the build itself is the proof for items 1 and 5):

- File-private fixtures: a `@Model` struct that also writes `: Model,
  Equatable`, declares `var id: CumulusData.ObjectID = ObjectID()`, and has
  stored properties named `c`, `decoder` and `encoder`; an `@Embedded`
  struct that also writes `: Embedded, Equatable` with a property `c`; and
  a `@Model` struct that writes `: Codable` only (the macro must still add
  `Model`).
- `@Suite("@Model declaration shapes")`:
  - `handWrittenConformanceCompilesAndRoundTrips` — encode, assert
    `"_id"` and `"c"` keys, decode back equal; `fieldPath(\.c)` is `"c"`.
  - `defaultedIDIsOmittedFromTheMemberwiseInitializer` — construct without
    `id:`; two values get different ids.
  - `defaultedIDIsStillRequiredOnDecode` — remove `_id` from the encoded
    document; decoding throws. This is the behavioural pin for the item 2
    rule; a mutant that drops the special case makes it fail.
  - `codableOnlyStructStillGetsTheModelConformance` — use the third fixture
    as `any Model.Type` and read `collection`.

The planner ran this fixture set and a test of this shape against the
patched copy on macOS (6.4.2) and in `swift:6.2-noble` (6.2.4): the module
built and the test passed on both.

**Mutant check to run before opening the PR.** Temporarily make each macro
emit the clause unconditionally: the `CumulusDataTests` target must stop
compiling with `redundant conformance`. Temporarily drop `self.` from
`encode(to:)` only: the target must stop compiling on the `c` fixture.
State both in the PR body.

**Gate.** `bin/check` (format lint, `swift build --build-tests`,
`swift test`). `CumulusDataMacrosTests` goes from 14 tests to at least 24.

## Non-Goals

- **The optional-`@Embedded` diagnostic** (#134, closed by ADR 0021) and
  **skipping composition attempts for scalar properties** — both named out
  of scope by the issue.
- **Applying a shared annotation to every binding** of `var a, b: Int`.
  Decided against above; do not implement it "since the scan is open".
- **Accepting more spellings of the id type** (`ObjectId`, `BSON.ObjectId`,
  `MongoKitten.ObjectId`, a typealias). Only `ObjectID` and
  `CumulusData.ObjectID`.
- **Renaming the container**, using `context.makeUniqueName`, or qualifying
  `self.` only for a property literally named `c`. One uniform emitter.
- **Editing ADR 0013's listing** to show `self.`. Accepted ADRs are not
  edited.
- **Using the spelling in `protocols`** for the emitted clause, or
  conforming to anything but the macro's own protocol.
- **Tuple patterns.** `var (a, b) = (1, 2)` keeps today's unreadable
  message. Its remedy is not quite right for a tuple, but it is not one of
  the five items.
- **A static member used unqualified as a default.** Found while probing:
  `static let d = 3; var x: Int = d` is valid Swift, and the generated
  `?? d` fails in the expansion with `static member 'd' cannot be used on
  instance of type '…'` (`macro expansion @Model:13:60`). It is the same
  class of defect as these five but is not in the issue and has no
  syntax-only fix as simple as the others (the macro cannot tell a static
  member from a global). Do not fix it here; it deserves its own follow-up
  issue with a box under "Follow-ups filed during M1".
- **Compile-fail fixtures under `Tests/CumulusDataTests/CompileFail/`.**
  Macro diagnostics are pinned by `assertMacroExpansion` with line and
  column; a second swiftc-driven harness for the same strings is
  duplication.
- **Any change to the fixture app, `cumulus new`'s `Note.swift`, or
  prose-swift models** to use a defaulted id. Adoption is the port's call.

## Risks

- **The helper's default is load-bearing.** If step 1 is skipped or the
  default is "no conformances", every expansion pin loses its clause and
  the obvious "fix" is to re-bless them all — which would pin the
  hand-written-conformance output as the normal one. Do step 1 first and
  check that the existing pins still say `: CumulusData.Model`.
- **What the compiler passes in `protocols` is observed, not documented
  here.** With the patched macro, a struct with a hand-written `: Model`
  built (so `protocols` was empty there) and a struct with `: Codable`
  only built and was usable as `any Model.Type` (so it was non-empty
  there). Observed on both toolchains: Swift 6.4.2 on macOS, and 6.2.4 in
  `swift:6.2-noble` on the container's native filesystem, where the same
  fixture file compiled and its round-trip test passed. Step 9 repeats
  this on the real branch; if the hand-written-`: Model` fixture ever fails
  with `redundant conformance`, stop and report rather than working around
  it.
- **The `let` baseline error is easy to miss.** `may only be initialized
  once` is emitted after type checking, so in a module with any other
  error it does not print. Anyone re-probing the baseline should isolate
  the shape.
- **The scan's shape changes for both macros.** `StoredProperties` is
  shared; turning the failable initializer into "properties plus what was
  reported" touches both call sites. The seven unchanged diagnostic tests
  are the guard.
- **Whitespace in a qualified type.** The id check compares the type's
  text; `CumulusData . ObjectID` is legal Swift. Compare with whitespace
  removed, or match the syntax node, so an oddly formatted declaration is
  not reported as missing.
- **`self.` and a local named `c`.** A default expression that mentions a
  global or static named `c` or `decoder` would resolve to the generated
  local in `init(from:)`. Not introduced by this change (the locals exist
  today) and not fixed by it; it belongs with the static-default follow-up
  above.
- **Macro tests do not run on Linux.** Only the `CumulusDataTests`
  fixtures exercise the new expansion there; do not move item 1's or
  item 5's proof entirely into `CumulusDataMacrosTests`.

## Complexity Assessment

low — agreed with the label, at its upper edge: about 75 changed lines
across four small macro files (the planner's scratch patch was 73), no new
dependency, API or ADR, and every behaviour was run before being planned;
what lifts it above a typical low is that seven pins are re-blessed, the
test helper must change before the macro does, and the missing-id check
has to be reshaped so two diagnostics do not contradict each other.
