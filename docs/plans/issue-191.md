# Issue #191: Gap: a nested @Model/@Embedded struct can't name its enclosing type's members bare

## Understanding

A `@Model` or `@Embedded` struct nested in another type may name the outer
type's members bare (`var k: Kind = .a`, `var x: Int = o`). Swift resolves
those names in the struct's body. The macro copies the property's type and
its default expression into `init(from:)`, which it emits in
`extension Outer.Inner`, and an extension of a nested type cannot see the
enclosing type's members. The error lands in the expansion buffer.

The issue leaves the outcome open: a fix, a diagnostic, or a documented
limit. **This plan chooses a fix, and it needs no qualification at all:
`init(from:)` stops spelling the property's type and stops copying the
default.** The reasons and the evidence follow. The issue is `kind:gap` but
names no Prose file and says no Prose model nests a type, so there is no
Rails behaviour to plan against.

Read `docs/plans/issue-186.md` first. It explains the machinery this plan
removes.

### Baseline, observed

A scratch copy of `master` at 729ce1b, Swift 6.4.2 on macOS, with this
fixture added to `CumulusDataTests`:

```swift
struct PO {
    enum Kind: String, Codable { case a, b }
    static let o = 3

    @Embedded
    struct Inner {
        var k: Kind = .a
        var x: Int = o
    }

    @Model("pm")
    struct M {
        var id: ObjectID
        var k: Kind
        var ks: [Kind] = []
        var ko: Kind?
        var x: Int = o
    }
}
```

| line | error today |
|---|---|
| `Inner.k` | `macro expansion @Embedded:8:40: error: cannot find 'Kind' in scope` |
| `Inner.x` | `macro expansion @Embedded:9:65: error: cannot find 'o' in scope` |
| `M.k` | `macro expansion @Model:13:31: error: cannot find 'Kind' in scope` |
| `M.ks` | `macro expansion @Model:14:42: error: cannot find 'Kind' in scope`, plus `14:41: cannot convert value of type '[Element]' to expected argument type '[PO.Kind].Type'` |
| `M.ko` | `macro expansion @Model:15:41: error: cannot find 'Kind' in scope` |
| `M.x` | `macro expansion @Model:16:65: error: cannot find 'o' in scope` |

The issue's claim holds. The only two places the expansion spells a
user-written type or expression are the `decode(<Type>.self, …)` argument
and the `?? <default>` operand, both in `init(from:)`. `encode(to:)`,
`fieldPath` and `fieldKeyPaths` use `self.<name>` and
`\Outer.Inner.<name>` only, and those already resolve.

### Why not qualify the names (probed)

The macro is an extension macro only (`@attached(extension, …)` in
`Sources/CumulusData/Macros.swift`). `context.lexicalContext` is populated
for it by the real compiler: for `PO.Inner` it holds one element, and that
element is `struct PO {}`. **The member block is stripped.** The macro
learns the parent's name, which the `type` argument (`PO.Inner`, a
`MemberTypeSyntax`) already gave it. It does not learn that `PO` declares
`Kind` or `o`.

So the macro cannot tell `Kind` the member of `PO` from `Kind` a
module-level type. Rewriting `Kind` to `PO.Kind` blindly would break every
nested struct that names a module-level type. A diagnostic has the same
problem: it would have to refuse every bare non-standard type name in a
nested struct, and most of those are valid. Neither is sound.

### Why not a member macro (not probed)

Members emitted into the struct's body would resolve outer names. This
route was rejected without a probe, on two settled grounds:

- ADR 0013 puts everything in an extension because "an initializer in the
  struct body would suppress the memberwise initializer".
- It adds a second `@attached(member, names: …)` role to two public macro
  declarations. That is new macro API and would go to `/design-api`.

### The fix (probed)

Two Swift facts make the spelling unnecessary:

1. **A type can be inferred from the assignment target.** A generic local
   function `func required<T: Decodable>(_ key: CodingKeys) throws -> T`
   called as `self.k = try required(.k)` takes `T` from the property.
2. **A property's own initial value already runs in an initializer declared
   in an extension.** When `init(from:)` starts, every property with a
   default already holds it. A missing key can leave it alone:
   `self.x = try optional(.x) ?? self.x`. Reading an initialized stored
   property of a struct before the rest are initialized is accepted.

The new `init(from:)`, as the patched scratch macro emitted it for ADR
0013's `Category` (minus `slug`):

```swift
init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func required<T: Decodable>(_ key: CodingKeys) throws -> T {
        try c.decode(T.self, forKey: key)
    }
    func optional<T: Decodable>(_ key: CodingKeys) throws -> T? {
        try c.decodeIfPresent(T.self, forKey: key)
    }
    self.id = try required(.id)
    self.name = try required(.name)
    self.description = try optional(.description)
    self.position = try optional(.position) ?? self.position
}
```

What was run, on the patched scratch copy:

- macOS, Swift 6.4.2: `swift build --build-tests` clean under the repo's
  warnings-as-errors. The baseline fixture compiles and decodes correctly.
  So do a sibling nested type named bare (`var inner: Inner = Inner()`,
  `[Inner]`, `[String: Kind]`), a composed path
  (`PO.M.fieldPath(\PO.M.inner.x) == "inner.x"`), and the memberwise
  initializer (`PO.M(id:k:)`).
- macOS: every suite outside `CumulusDataMacrosTests` passed unchanged,
  1,410 tests, with MongoDB up. That includes
  `Tests/CumulusDataTests/ModelMacroDefaultTests.swift`, #186's runtime
  proof.
- `swift:6.2-noble` (6.2.4), native filesystem: the whole tree built with
  tests (174 s) and `swift test --filter "ProbeNested|ModelMacro"` passed,
  13 tests. That run had the baseline fixture and the `PG.N` fixture below,
  not the sibling-type additions.
- Plain Swift, both toolchains: a struct named `T`, and a struct with its
  own `required`/`optional` methods, compile and decode with these local
  functions. Properties named `required`, `optional`, `decoder` work (they
  are assigned through `self.`).
- Type-check time for a 120-property struct: 0.29–0.30 s new, 0.37–0.46 s
  old. No cost.
- A property type that is not `Decodable` still gets an error that names
  it, in the expansion buffer as today: `local function 'required' requires
  that 'NotCodable' conform to 'Decodable'`. Same text on both toolchains.

**Default evaluation does not get more eager.** Today a default is
evaluated once per decode by the property's own initializer, and a second
time by `?? <default>` when the key is missing (probed with a counting
function: present = 1, missing = 2, debug and `-O`, both toolchains). The
new shape evaluates it once in both cases.

### What the fix does to #186

The default is no longer copied, so nothing user-written is spliced into
generated code. Three things follow, and this is the interpretation to
flag:

- #186's `Self.<static>` rewrite and its `makeUniqueName` renames have
  nothing left to do. This plan **removes** them. The issue lists #186's
  shapes as out of scope; they are not re-solved here, their mechanism is
  retired and their behaviour stays pinned by the unchanged
  `ModelMacroDefaultTests`.
- Two shapes #186 left failing now work: a default naming a static
  declared in an extension bare (`var b: Int = late`), and a default that
  reaches a static through an expression (`var a: Int = lim + 1`). Both
  were compiled and run in the scratch copy (`PG.N`). The `@Model` doc
  comment's two sentences about `Self.limit` become false and are
  replaced.
- **Every expansion pin changes**: all 21 in `CumulusDataMacrosTests`
  (15 `@Model`, 6 `@Embedded`), in the `init(from:)` block only. That is
  not a regression: the diff is the fix. § Test Strategy lists them.

### The alternative, if the maintainer declines the re-pin

Emitting the new shape only for nested structs (when `type` is a
`MemberTypeSyntax`) would leave all 21 pins untouched. It is not planned:
it keeps two `init(from:)` shapes and #186's machinery for good, and the
nested shape would be the less-tested one. A documented limit (two doc
sentences saying "qualify enclosing-type names") also satisfies the
acceptance criteria and is the cheapest outcome. Either is a decision for
the approval gate, not for the implementer.

## Milestone

M1 (Public Prose, read-only; `docs/PRD.md` §5). The issue is on the M1
ledger (`docs/issues/m1/README.md`, "Follow-ups filed during M1"). The
Prose need is the model layer every M1 page reads through. No Prose model
nests a type, and the issue says so. The pull is the one #136 and #186
had: valid model declarations whose errors point into generated code.

## ADR Coverage

**No new API surface. No `/design-api` needed.**

- The public macro declarations do not change. `@attached(extension,
  conformances:, names:)` stays as written for both macros. `required` and
  `optional` are local functions inside `init(from:)`; locals need no
  `names:` entry. Nothing is added to `CumulusData`'s public surface.
- ADR 0013 (`docs/adr/0013-odm-surface.md`) covers what is touched: §1 and
  "What `@Model` expands to". Its decisions hold: an extension, and an
  `init(from:)` that applies declared defaults to missing keys.
- The ADR's listing shows `c.decode(ObjectID.self, …)` and `?? 0`. After
  this change the generated body differs from the listing. The listing
  already drifted in #136 (`self.` assignments). Accepted ADRs are not
  edited (`docs/adr/README.md`). If the reviewer wants the new shape on
  record, that is a short `extends` record, not an edit; this plan does
  not write one.

## Files to Touch

- `Sources/CumulusDataMacros/StoredProperties.swift` — the whole fix.
  - `initFromDecoder` emits the type-free shape and loses its `context`
    parameter.
  - Removed: `staticPropertyNames(of:)`, `defaultValue(of:statics:)`, the
    `statics` parameter of `read`, and `StoredProperty.defaultIdentifiers`.
  - `StoredProperty.defaultValue: String?` becomes `hasDefault: Bool`
    (the text has no reader left).
  - Doc comments on the changed members.
  - The scratch patch was 37 lines added, 69 removed (392 → 358 lines).
- `Sources/CumulusDataMacros/ModelMacro.swift` — call
  `initFromDecoder(idKey: "_id")` without `in: context`.
- `Sources/CumulusDataMacros/EmbeddedMacro.swift` — call
  `initFromDecoder(idKey: nil)` without `in: context`.
- `Sources/CumulusData/Macros.swift` — `@Model` doc comment: replace the
  paragraph "A default may be a bare name of a `static` member … write the
  default `Self.member` there" with one that says a default is never
  copied into generated code, so it may name anything the struct's own
  body can, including members of an enclosing type. `@Embedded` doc
  comment: one sentence that the struct may be nested in another type and
  name that type's members bare.
- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — re-pin 15
  expansion tests, rename two, delete one, add one nested pin, and update
  the file's header comment (it describes the old `init(from:)`).
- `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift` — re-pin 6
  expansion tests, rename one, delete one, add one nested pin.
- `Tests/CumulusDataTests/NestedModelMacroTests.swift` — **new file.**
  Real-compiler fixtures and a runtime suite for nested structs. The only
  proof that runs on Linux; `CumulusDataMacrosTests` is macOS-only
  (`Package.swift`, the `#if !os(Linux)` block).
- `Tests/CumulusDataTests/ModelMacroDefaultTests.swift` — comments only:
  the two comments that say the macro "renames" locals and "qualifies with
  `Self.`" describe the retired mechanism. Fixtures and assertions do not
  change. Optionally add `var r: Int = late` (bare extension static) and
  `var t: Int = d + 1` to `StaticDefaults`, with their assertions, to pin
  the two newly working shapes.
- `docs/issues/m1/README.md` — tick the #191 box in the same PR.

Not touched: `Package.swift`, `MacroDiagnostic.swift` (no new or changed
diagnostic), `MacroTesting.swift`, `Sources/CumulusData/Embedded.swift`,
`docs/adr/*`, the conventions skill, `Sources/cumulus/AppTemplate`.

## Order of Operations

0. Fetch and rebase on `origin/master`. Confirm
   `Sources/CumulusDataMacros/` is unchanged from 729ce1b.
1. **Emit the new shape.** Rewrite `initFromDecoder(idKey:)`:
   - First line, unchanged: `let c = try decoder.container(keyedBy:
     CodingKeys.self)`. The signature is always
     `init(from decoder: any Decoder) throws`.
   - Then the `required` function, only if some property uses it. Then
     the `optional` function, only if some property uses it. In that
     order. Bodies as in § Understanding.
   - Then one assignment per property, in declaration order:
     - `@Model`'s `id` (`idKey != nil` and key `id`): `self.id = try
       required(.id)`, whether or not it declares a default. A missing
       `_id` must still throw.
     - has a default (optional or not): `self.x = try optional(.x) ??
       self.x`.
     - optional, no default: `self.x = try optional(.x)`.
     - otherwise: `self.x = try required(.x)`.
   - `access` goes on the `init` only, as today.
   Run `swift build --build-tests`. `CumulusDataTests` must compile and
   pass before any pin is touched; that is the proof existing behaviour is
   kept.
2. **Remove the dead machinery** listed in § Files to Touch and update the
   two call sites. Build again.
3. **Re-pin** the 21 expansion tests (§ Test Strategy). Take each expected
   block from the tool's `-`/`+` diff, do not hand-write it.
4. Add the two nested pins to `CumulusDataMacrosTests`.
5. Add `Tests/CumulusDataTests/NestedModelMacroTests.swift`.
6. Doc comments: `Macros.swift`, `StoredProperties.swift`, the test-file
   comments.
7. Run the mutant checks in § Test Strategy.
8. Tick the ledger box. `swift format --in-place` on the touched files,
   then `bin/check`.
9. Linux: `swift build --build-tests` and `swift test --skip-build
   --filter "ModelMacro"` in a `swift:6.2-noble` container on its native
   filesystem. Pipe the tree in
   (`git archive "$(git write-tree)" | docker run --rm -i swift:6.2-noble
   …`); do not bind-mount. Budget 10 minutes. `Internal Error:
   dataCorrupted …` is harmless (ADR 0017). Record the result in the PR
   body.
10. Because the code every generated model compiles has changed, also run
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` and
    state the result. The generator itself is not edited.

## Test Strategy

All Swift Testing. No goldens (no template-compiler change), no new Mongo
test (the runtime tests use `BSONDecoder` directly, as the existing
suites do), no generator change.

**`CumulusDataMacrosTests` — re-pinned, and why that is not a
regression.** These 21 pins change in their `init(from:)` block and
nowhere else. `encode(to:)`, `CodingKeys`, `fieldPath`, `fieldKeyPaths`,
`stampTimestamps` and the extension header must stay byte-identical; if
any of those moves, the change is wrong.

- `@Model expansion`: `categoryExpandsAsInADR0013`,
  `publicStructGetsPublicMembers`, `letPropertiesAreStored`,
  `optionalWithDefaultDecodesIfPresentThenDefaults`,
  `computedAndStaticAreSkipped`, `handWrittenConformanceEmitsNoClause`,
  `staticMemberDefaultIsQualifiedWithSelf`,
  `defaultNamingAGeneratedLocalRenamesIt`,
  `anyMentionOfALocalNameRenamesIt`, `stampsBothTimestamps`,
  `stampsCreatedAtAlone`, `stampsUpdatedAtAlone`,
  `publicStructWithQualifiedDateGetsPublicStamper`,
  `unstampableTimestampsEmitNoStamper`, `nonDateTimestampEmitsNoStamper`.
- `@Embedded expansion`: `typographyExpandsWithFieldKeyPaths`,
  `idIsNotRenamed`, `handWrittenConformanceEmitsNoClause`,
  `defaultedIDIsAnOrdinaryField`,
  `staticNamedLikeTheContainerIsQualifiedNotRenamed`,
  `onlyTheNamedLocalIsRenamed`.

Five of those are #186's and their names state a mechanism that no longer
exists:

| today | becomes |
|---|---|
| `staticMemberDefaultIsQualifiedWithSelf` | `staticMemberDefaultIsNotCopied` — same source; every defaulted line is `try optional(.x) ?? self.x` |
| `defaultNamingAGeneratedLocalRenamesIt` | `defaultNamingAGeneratedLocalIsNotCopied` — same source; `c` and `decoder` keep their names |
| `anyMentionOfALocalNameRenamesIt` | deleted — it pinned the token scan, which is gone |
| `staticNamedLikeTheContainerIsQualifiedNotRenamed` | `staticNamedLikeTheContainerIsNotCopied` |
| `onlyTheNamedLocalIsRenamed` | deleted — it pinned per-name renaming, which is gone |

The compile-and-run behaviour of all five shapes stays pinned by
`ModelMacroDefaultTests`, whose fixtures and assertions do not change.

The diagnostics suites (14 `@Model`, 4 `@Embedded` tests) passed unchanged
against the patched copy and must stay unchanged.

**`CumulusDataMacrosTests` — new.**

- `@Embedded expansion`, `nestedStructNamesNoTypeOrDefault`. Source: a
  `struct Outer` holding `enum Kind`, `static let o = 3`, and `@Embedded
  struct Inner` with `var k: Kind = .a`, `var x: Int = o`,
  `var maybe: Kind?`, `let fixed: [Kind]`. Observed in the patched copy:

  ```
  extension Outer.Inner: CumulusData.Embedded {
      …
      init(from decoder: any Decoder) throws {
          let c = try decoder.container(keyedBy: CodingKeys.self)
          func required<T: Decodable>(_ key: CodingKeys) throws -> T {
              try c.decode(T.self, forKey: key)
          }
          func optional<T: Decodable>(_ key: CodingKeys) throws -> T? {
              try c.decodeIfPresent(T.self, forKey: key)
          }
          self.k = try optional(.k) ?? self.k
          self.x = try optional(.x) ?? self.x
          self.maybe = try optional(.maybe)
          self.fixed = try required(.fixed)
      }
  ```

  with `PartialKeyPath<Outer.Inner>` and `\Outer.Inner.k` in the path
  members. The pin's point: neither `Kind` nor `o` appears anywhere in the
  extension. Say so in the test's comment.
- `@Model expansion`, `nestedModelNamesNoTypeOrDefault`. Same `Outer`,
  with `@Model("ms") struct M { var id: ObjectID = ObjectID(); var k: Kind
  }`. Observed: `extension Outer.M: CumulusData.Model`, only the
  `required` function, `self.id = try required(.id)`,
  `self.k = try required(.k)`.

Two notes for both:

- The test harness does pass `Outer.Inner` as the extended type for a
  nested struct (observed). No helper change is needed.
- Write the fixture's `enum Kind` over several lines. The harness reprints
  the original source, and a one-line `{ case a, b }` came back
  reformatted in the probe. Take the expected text from the tool's diff.

**`Tests/CumulusDataTests/NestedModelMacroTests.swift` — new** (compiled
on both platforms; the build is the proof for "each case that expands is
also compiled"). An outer struct holding:

- `enum Kind: String, Codable { case a, b }` and `static let o = 3`;
- `@Embedded struct Inner` with `var k: Kind = .a`, `var x: Int = o`;
- `@Model("nested_models") struct M` with `var id: ObjectID`,
  `var k: Kind`, `var ks: [Kind] = []`, `var ko: Kind?`,
  `var x: Int = o`, `var inner: Inner = Inner()`,
  `var inners: [Inner] = []`, `var byKind: [String: Kind] = [:]`.

`@Suite("@Model and @Embedded nested in another type")`:

- `enclosingTypeNamesResolve` — decode `[:]` into `Inner`: `k == .a`,
  `x == 3`. Decode `["k": "b", "x": 9]`: the stored values win. Decode
  `["_id": id, "k": "b"]` into `M`: `ks == []`, `ko == nil`, `x == 3`,
  `inner.k == .a`. Decode a document carrying `ks`, `ko`, `x` and
  `inner: ["k": "b"]`: stored values win and `inner.x == 3`.
- `nestedModelKeepsItsMemberwiseInitializerAndPaths` —
  `Outer.M(id: id, k: .a).x == 3`, and
  `Outer.M.fieldPath(\Outer.M.inner.x) == "inner.x"`.

The planner ran this fixture set (named `PO`) on macOS; all assertions
passed. The Linux run covered the same set minus `inner`, `inners` and
`byKind`.

**Mutant checks** to run before opening the PR, and state in the PR body:

- Spell the type again in `required`'s call site
  (`c.decode(Kind.self, …)`): `NestedModelMacroTests.swift` stops
  compiling with `cannot find 'Kind' in scope`.
- Copy the default again (`?? o`): the same file stops compiling with
  `cannot find 'o' in scope`.
- Drop `?? self.<name>` from the defaulted line: most models stop
  compiling; the one shape that still compiles is an optional with a
  default, and `staticMemberDefaultsApply` fails on `w == 4`
  (`var w: Int? = f`).
- Use `optional(.id) ?? self.id` for `@Model`'s defaulted `id`:
  `defaultedIDIsStillRequiredOnDecode` in
  `Tests/CumulusDataTests/ModelMacroTests.swift` fails.

**Gate.** `bin/check`. `CumulusDataMacrosTests` goes from 39 tests to 39
(two deleted, two added).

## Non-Goals

- **Qualifying names from `context.lexicalContext`.** It carries no
  members. Do not add it "to be safe".
- **A new diagnostic.** `MacroDiagnostic.swift` is not touched.
- **A member-macro role, or any change to the `@attached` declarations.**
  That is `/design-api` work.
- **A conditional shape** (new for nested, old for top-level). One shape.
- **Public helper functions in `CumulusData`** (`_cumulusDecode…`) in
  place of the local functions. The locals keep the public surface as it
  is.
- **Relaxing the "unreadable property" rule.** `var x = Foo()` still needs
  an annotation: the macro still reads the type's syntax to choose
  `optional` over `required`, to find `id: ObjectID`, to skip arrays in
  path composition, and to stamp `Date`s. Type inference in `init(from:)`
  does not change any of that.
- **Allowing a `let` with a default.** It still cannot be assigned in
  `init(from:)`; the diagnostic stays.
- **Touching `encode(to:)`, `fieldPath`, `fieldKeyPaths` or
  `stampTimestamps`.**
- **A struct declared inside a function.** Not probed, not in the issue.
- **Generic enclosing types** (`struct Outer<T> { @Embedded struct Inner
  }`). Not probed, not in the issue.
- **Editing ADR 0013**, or anything in #134 or #139.
- **Rebuilding prose-swift against the branch.** Its models are top-level
  structs of the shapes the fixture app and the generated app already
  compile.

## Risks

- **The diff is mostly pins.** 21 expected blocks change. The risk is a
  careless re-bless hiding a real change outside `init(from:)`. Review
  each diff hunk: only `init(from:)` lines may differ.
- **`stampTimestamps` still spells a type.** Its parameter is written as
  the property's type is (`Date` or `Foundation.Date`). An enclosing type
  that declares its own member named `Date` would make the nested struct's
  `createdAt: Date` mean that member while the extension's `Date` means
  Foundation's. This is a remaining, far narrower case of the same gap. It
  was not probed. Do not fix it here; if the reviewer wants it tracked,
  file a follow-up and add its box to the M1 ledger. The same textual
  caveat applies to `id: ObjectID`.
- **Macro tests do not run on Linux.** The nested case is proved there
  only by `NestedModelMacroTests.swift` compiling and passing. Step 9 is
  not optional.
- **The shape rests on two language behaviours**, both observed on 6.4.2
  and 6.2.4: property initial values run in an extension's initializer,
  and an initialized stored property may be read before the rest are. If
  either toolchain rejects the real branch, stop and report; do not fall
  back to copying defaults for some properties.
- **Definite-initialization errors hide behind other errors** in an
  expansion (#136). Step 1's clean build of the whole tree is the check;
  do not judge from a build that fails elsewhere.
- **Error wording in the expansion changes** for a non-`Decodable`
  property type, from `instance method 'decode(_:forKey:)' requires …`
  (not re-probed this session) to `local function 'required' requires that
  'X' conform to 'Decodable'`. It still names the type. Nothing pins the
  old wording: the only `requires that … conform to` pin under `Tests/` is
  the `SafeHTML` one in `CompileFailTests.swift`.
- **Complexity label.** The issue says `complexity:low`; this plan is
  medium. See below.

## Complexity Assessment

medium — the source change is small and net-negative (37 added, 69
removed in one file, no new API, dependency, diagnostic or ADR), but it
replaces the body of every generated `init(from:)`, retires #186's
mechanism, and re-pins all 21 expansion tests, which is more than the
issue's `complexity:low` implies.
