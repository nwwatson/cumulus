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

**Amendment 1 adds to this list** (review of PR #279; see § Amendment 1
for what and why):

- `Sources/CumulusDataMacros/StoredProperties.swift` — `initFromDecoder`
  takes `context` back and names the helpers' generic parameter with
  `makeUniqueName`; `stampTimestamps` assigns through two local `stamp`
  overloads. Doc comments on both.
- `Sources/CumulusDataMacros/ModelMacro.swift`,
  `Sources/CumulusDataMacros/EmbeddedMacro.swift` — pass `in: context`
  again.
- `Sources/CumulusData/Macros.swift` — narrow one sentence, add one,
  reflow the paragraph.
- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift`,
  `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift` — re-pin the
  helper lines in all 21 expansion pins and the stamper block in four; two
  new pins.
- `Tests/CumulusDataTests/NestedModelMacroTests.swift` — an enclosing
  type with its own `Date`.
- `Tests/CumulusDataTests/GenericModelMacroTests.swift` — **new file.**
  Generic `@Embedded` and `@Model` structs whose parameter is named `T`.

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

11. **Amendment 1** (review of PR #279): steps A1–A8 in § Amendment 1.
    They run on top of the commit PR #279 already holds.

## Test Strategy

**Amendment 1 changes this section**: every expansion pin's helper lines
change again, four stamper blocks change, and `stampTimestamps` is no
longer byte-identical. § Amendment 1 lists the new tests, mutants and
count.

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
  `stampTimestamps`.** (Amendment 1 lifts this for `stampTimestamps`
  only.)
- **A struct declared inside a function.** Not probed, not in the issue.
- **Generic enclosing types** (`struct Outer<T> { @Embedded struct Inner
  }`). Not probed, not in the issue. (The reviewer of PR #279 probed one
  and it compiled. A generic `@Model`/`@Embedded` struct itself is now in
  scope; see § Amendment 1.)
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
  file a follow-up and add its box to the M1 ledger. (Superseded:
  Amendment 1 probes it and fixes it in this PR.) The same textual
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

(Amendment 1 does not change this: still medium. See the end of
§ Amendment 1.)

## Amendment 1 — review of PR #279

PR #279 implements everything above. Its review
(`gh pr view 279 --comments`) found one blocking defect, one residual
case and one overstated doc sentence. This section plans all three. Where
it disagrees with a section above, this section wins.

Everything marked "observed" was run on 2026-12-08 on a scratch copy of
the PR's commit (adc2543), on Swift 6.4.2 (macOS) and on 6.2.4 in a
`swift:6.2-noble` container on its native filesystem. The container
build was clean under warnings-as-errors and
`swift test --filter "ZZProbe|ModelMacro|NestedModel|Timestamp"` passed,
26 tests in 10 suites.

### Decisions

| finding | decision |
|---|---|
| Blocking 1: a generic struct whose parameter is `T` | Fix. Name the helpers' generic parameter with `context.makeUniqueName("T")`. |
| Should Fix 1: `stampTimestamps` and an enclosing type's own `Date` | Fix in this PR. No follow-up issue. No new API. |
| Should Fix 2: the doc sentence | Narrow it to `init(from:)`, add one sentence on the `Date` case, reflow. |

### A. The generic parameter name (Blocking 1)

**Baseline, observed.** Both of these fail on the PR's commit, with one
error per helper:

```swift
@Embedded
struct BoxT<T: Codable & Sendable> { var value: T; var n: Int = 1; var maybe: T? }

@Model("generic_models")
struct ModelT<T: Codable & Sendable> { var id: ObjectID; var value: T; var n: Int = 1 }
```

```
macro expansion @Embedded:8:23: error: generic parameter 'T' shadows generic parameter from outer scope with the same name
macro expansion @Model:12:23: error: generic parameter 'T' shadows generic parameter from outer scope with the same name
```

**The fix, observed.** One `makeUniqueName("T")` call per expansion,
shared by both helpers:

```swift
func initFromDecoder(idKey: String?, in context: some MacroExpansionContext) -> String {
    let decoded = context.makeUniqueName("T").text
    …
    "func required<\(decoded): Decodable>(_ key: CodingKeys) throws -> \(decoded) {",
    "    try c.decode(\(decoded).self, forKey: key)", "}",
    …
    "func optional<\(decoded): Decodable>(_ key: CodingKeys) throws -> \(decoded)? {",
    "    try c.decodeIfPresent(\(decoded).self, forKey: key)", "}",
```

With it, both structs above compile on both toolchains. They decode
(`value`, the default `n == 1`, `maybe == nil`, stored values winning),
encode, and answer `collection`, `fieldPath` and `fieldKeyPaths`. So a
generic `@Model` is feasible as a fixture, not only a generic `@Embedded`.

**The name is stable in pins.** In the test harness the name prints as
`__macro_local_1TfMu_`. Observed: all 15 pins of the `@Model expansion`
suite and three scratch pins (generic `@Embedded`, generic `@Model`,
nested `Date`) carried that one spelling. The `@Embedded expansion` suite
was not re-run; expect the same there. Two rules keep it stable:

- Call `makeUniqueName` once per expansion. A second call in the same
  expansion gets a different suffix.
- No existing pin puts two macro-attached structs in one source string.
  If a new pin does, the second struct's name differs; take it from the
  tool's diff.

**Why not a fixed unusual name** (`__CumulusDecoded`). It keeps the pins
readable, but any fixed identifier can be a user's generic parameter, so
it only makes the defect rarer. `makeUniqueName` removes it.

**The helper names `required` and `optional` are sound as they are.**
Nothing user-written is spliced into the body any more. The body names a
property only as `self.<name>` and `.<name>`, never bare, and a local
function shadows anything outside. Checked shapes, all compiling and
decoding: properties named `required`, `optional`, `T`, `c`, `decoder`
(the reviewer's run); a struct with its own `required`/`optional`
methods and a struct named `T` (this plan's first probe). Do not rename
the helpers.

### B. `stampTimestamps` and an enclosing type's `Date` (Should Fix 1)

**Baseline, observed.**

```swift
struct DateOuter {
    struct Date: Codable, Sendable, Equatable { var raw: String }

    @Model("m")
    struct M { var id: ObjectID; var createdAt: Date }
}
```

```
macro expansion @Model:40:30: error: cannot assign value of type 'Date' to type 'DateOuter.Date'
```

The macro decides by spelling. In the struct's body `Date` is
`DateOuter.Date`. In `extension DateOuter.M` the parameter's `Date` is
Foundation's, so `self.createdAt = now` does not type-check.

This case is squarely inside the issue (a nested struct naming its
enclosing type's member bare, failing in the expansion buffer), and
ADR 0026 §8 already says what should happen: "A property with either
name but a type other than `Date` … is not stamped. That case is left
alone rather than diagnosed." The property here is not a Foundation
`Date`. It should compile and not be stamped.

**The fix, observed.** Assign through two local overloads. The
non-generic one wins when the property's type is the parameter's type;
anything else falls to the no-op:

```swift
mutating func stampTimestamps(at now: Date, creating: Bool) {
    func stamp(_ property: inout Date) {
        property = now
    }
    func stamp(_ property: inout some Any) {
    }
    if creating {
        stamp(&self.createdAt)
    }
    stamp(&self.updatedAt)
}
```

- The first overload's parameter type is spelled exactly as the method's
  `now` parameter is (`dateType`, so `Foundation.Date` when the struct
  writes that).
- `some Any` is used so no generic parameter needs a name (see A).
- The method's signature does not change, so it still witnesses the
  `Model` requirement.

What was run with this shape, both toolchains:

| shape | result |
|---|---|
| `DateOuter.M` above | compiles; `createdAt` unchanged after `stampTimestamps` |
| nested, `createdAt: Date` (outer's) and `updatedAt: Foundation.Date` | compiles; only `updatedAt` stamped |
| nested, `createdAt: DateOuter.Date` (qualified) | compiles; not stamped (the macro emits no stamper for that spelling) |
| nested, both `Foundation.Date` | both stamped |
| generic `@Model` with `Date` timestamps | compiles; stamped |
| every model in `TimestampStampingTests.swift` | unchanged; all pass, including "a generic caller reaches the macro's method, not the default" |

**Why this cannot turn a working model into a silently unstamped one.**
The no-op is chosen only when the property's type differs from the
parameter's type. Every such struct fails to compile today. For every
struct that compiles today the two types are equal and the non-generic
overload is the better match. The mutant that removes the non-generic
overload fails four tests in `TimestampStampingTests` (observed).

**Why not a follow-up issue.** The emitter change is about seven lines.
Amendment A already re-pins every expansion test, so the four stamper
blocks ride along. Deferring would cost a doc sentence naming an
exception, an issue, a ledger box and a second re-pin.

**No new API.** Both functions are locals. Nothing is added to
`CumulusData`. A public `_cumulusStamp` helper would work too and is not
planned: it is public surface for no gain.

**Not covered, and not a gap.** An enclosing type that declares its own
`ObjectID`, with `var id: ObjectID` in the nested `@Model`, fails with
`type 'IDOuter.M' does not conform to protocol 'Model'` and the note
`candidate has non-matching type 'IDOuter.ObjectID'` (observed, macOS).
That error is correct: the struct has no `CumulusData.ObjectID` id. A
module that declares its own top-level `Date` was not probed; say nothing
about it in docs.

**If the approval gate declines the stamper change**, do A and C only,
with these differences:

- In C, replace the added sentence with: "The macro reads `Date` by its
  spelling. In a struct nested in a type that declares its own `Date`,
  write `Foundation.Date` for a timestamp, or `Outer.Date` for a property
  that is not one." Both spellings compile with the PR's stamper
  (observed).
- Drop `DateOuter` from the tests.
- The orchestrator files this follow-up after user approval and adds its
  box under "Follow-ups filed during M1" in `docs/issues/m1/README.md`:

  > **Title:** Gap: a nested `@Model` whose enclosing type declares its
  > own `Date` fails in the expansion on `createdAt`/`updatedAt`
  >
  > **Labels:** `kind:gap`, `area:odm`, `complexity:low`
  >
  > **Body:** Found reviewing #279 (#191). `stampTimestamps` decides by
  > the spelling `Date` and emits `self.createdAt = now` with a
  > Foundation `Date` parameter. When the struct is nested in a type that
  > declares its own `Date`, the property is that type and the expansion
  > fails: `macro expansion @Model:40:30: error: cannot assign value of
  > type 'Date' to type 'Outer.Date'`. No Prose model nests a type.
  > Workaround: write `Outer.Date` or `Foundation.Date`. Verified fix (in
  > `docs/plans/issue-191.md` § Amendment 1 B): assign through a local
  > `stamp(_: inout Date)` overload beside a no-op
  > `stamp(_: inout some Any)`, so a non-Foundation `Date` is left
  > unstamped as ADR 0026 §8 says. Acceptance: the shape compiles, is
  > pinned in `CumulusDataMacrosTests` and compiled in `CumulusDataTests`;
  > `TimestampStampingTests` passes unchanged.

### C. The doc comment (Should Fix 2 and the nit)

`Sources/CumulusData/Macros.swift`, the `@Model` doc comment. swift-format
does not reflow comments; wrap by hand like the rest of the file (under
80 columns).

Replace the paragraph that starts "A default is never copied" with:

```swift
/// A default is never copied into generated code: it runs as the property's
/// own initial value, and a missing key keeps it. So a default may name
/// anything the struct's own body can — a `static` declared in the body or in
/// an extension (`var x: Int = limit + 1`), or, when the struct is nested in
/// another type, that type's members (`var kind: Kind = .draft`). The
/// generated `init(from:)` does not spell property types either, so a nested
/// struct may name its enclosing type's members bare in annotations too.
```

Append to the timestamp paragraph, after "… and a struct with neither
gets no method.":

```swift
/// The macro reads `Date` by its spelling: when a nested struct's `Date` is
/// its enclosing type's own member, that property is not stamped either.
```

Truth check for the two claims:

- "`init(from:)` does not spell property types": true by construction.
  The claim is no longer about all generated code; `stampTimestamps`
  spells `Date`.
- "not stamped either": the second and first rows of the table in B.

The `@Embedded` doc comment's sentence stays. `@Embedded` emits no
stamper.

Also update two doc comments in `StoredProperties.swift`:

- `initFromDecoder`: say the helpers' generic parameter is a
  `makeUniqueName` name so a generic struct's own parameter cannot
  collide (#191 review).
- `stampTimestamps`: say assignment goes through the `stamp` overloads
  and why.

### Order of operations

A1. `StoredProperties.swift`: give `initFromDecoder` its `in context:`
    parameter back and emit the unique name (A). Update the two call
    sites. `swift build --build-tests`.
A2. Add `Tests/CumulusDataTests/GenericModelMacroTests.swift` (below).
    It must compile. Before A1 it does not; check that by reverting A1
    once (mutant 1).
A3. `StoredProperties.swift`: emit the `stamp` overloads (B). Build.
    `swift test --filter TimestampStamping` must pass with no test file
    edited.
A4. Add `DateOuter` to `NestedModelMacroTests.swift` (below).
A5. Re-pin. Take every block from the tool's diff.
    - All 21 expansion pins: the `required`/`optional` helper lines only
      (16 `required` and 11 `optional` signatures and their bodies).
    - `stampsBothTimestamps`, `stampsCreatedAtAlone`,
      `stampsUpdatedAtAlone`,
      `publicStructWithQualifiedDateGetsPublicStamper`: the stamper
      block. The public one keeps `public` on the method only; the local
      functions carry no access modifier.
    - Nothing else in any pin may move.
A6. Add the two new pins (below).
A7. Doc comments (C). `swift format --in-place` on touched files.
A8. Mutants (below), `bin/check`, the Linux container run of step 9 with
    the filter `"ModelMacro|NestedModel|GenericModel|Timestamp"`, and
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
    Update the PR body: the "Not done: `stampTimestamps`" bullet is now
    false, and the sample `init(from:)` shows `<T: Decodable>`; say the
    real name is a unique one.

### Tests

**`Tests/CumulusDataTests/GenericModelMacroTests.swift` — new**, both
platforms. The build is the proof.

```swift
@Embedded
struct GenericBox<T: Codable & Sendable> {
    var value: T
    var n: Int = 1
    var maybe: T?
}

@Model("generic_models")
struct GenericModel<T: Codable & Sendable> {
    var id: ObjectID
    var value: T
    var n: Int = 1
}
```

`@Suite("@Model and @Embedded on a generic struct")`, one test,
`parameterNamedTDecodes`:

- `GenericBox<String>` from `["value": "v"]`: `value == "v"`, `n == 1`,
  `maybe == nil`.
- `GenericBox<Int>` from `["value": 4, "n": 9, "maybe": 2]`: stored
  values win.
- `GenericModel<String>` from `["_id": id, "value": "x"]`: `id`, `value`,
  `n == 1`.
- `GenericModel<String>.fieldPath(\GenericModel<String>.value) ==
  "value"`.

Use `BSONDecoder` directly as `NestedModelMacroTests` does. No database.
The parameter must be named `T`; say so in the file's header comment.

**`Tests/CumulusDataTests/NestedModelMacroTests.swift` — added.** A
second outer type (the file's `Outer` stays as it is):

```swift
struct DateOuter {
    struct Date: Codable, Sendable, Equatable {
        var raw: String
    }

    @Model("nested_dates")
    struct M {
        var id: ObjectID
        var createdAt: Date
        var updatedAt: Foundation.Date
    }
}
```

New test `enclosingTypeDateIsNotStamped`: build an `M`, call
`stampTimestamps(at: Foundation.Date(timeIntervalSince1970: 5),
creating: true)`, expect `createdAt` unchanged and
`updatedAt.timeIntervalSince1970 == 5`.

**`CumulusDataMacrosTests` — new pins.**

- `@Embedded expansion`, `genericParameterNamedTIsNotShadowed`. Source:
  `struct Box<T: Codable & Sendable>` with `var value: T`,
  `var n: Int = 1`. Expect `extension Box: CumulusData.Embedded` and both
  helpers written with `__macro_local_1TfMu_`. Comment: the helper's
  parameter must not be `T`.
- `@Model expansion`, `enclosingTypeDateGoesThroughTheStampOverloads`.
  Source: the `DateOuter` shape under the name `Outer`. Observed stamper:

  ```
      mutating func stampTimestamps(at now: Date, creating: Bool) {
          func stamp(_ property: inout Date) {
              property = now
          }
          func stamp(_ property: inout some Any) {
          }
          if creating {
              stamp(&self.createdAt)
          }
          stamp(&self.updatedAt)
      }
  ```

  Write the fixture's nested `struct Date` over several lines.

`CumulusDataMacrosTests` goes from 39 tests to 41.

**Mutants**, each run and named in the PR body:

1. Helper parameter back to `T`: `GenericModelMacroTests.swift` stops
   compiling with `generic parameter 'T' shadows generic parameter from
   outer scope with the same name`.
2. `stamp(&self.x)` back to `self.x = now`:
   `NestedModelMacroTests.swift` stops compiling with `cannot assign
   value of type 'Date' to type 'DateOuter.Date'`.
3. Remove the non-generic `stamp` overload: four tests in
   `TimestampStampingTests` fail (first: "creating sets both timestamps",
   `model.createdAt == now`), and so does
   `enclosingTypeDateIsNotStamped` on `updatedAt`.

Also re-run the four mutants of § Test Strategy. The review notes nobody
but the implementer has run them.

### Non-goals of the amendment

- Renaming `required`/`optional`, or giving `c`/`decoder` unique names.
- A fixed "unlikely" generic parameter name.
- A public helper in `CumulusData` for stamping, or any change to the
  `Model` protocol or the `@attached` declarations.
- A diagnostic for a non-Foundation `Date`. ADR 0026 §8 leaves that case
  alone.
- Making `hasObjectID` or the `Date` check type-aware. A macro cannot.
- Editing ADR 0013 or 0026.
- A database-backed test for a generic `@Model`. Decode and path
  assertions only.
- Filing a follow-up issue, unless the approval gate declines B.

### Risks of the amendment

- **Pins get harder to read.** `__macro_local_1TfMu_` appears in every
  pin. That is the price of a sound name.
- **A third re-bless of the same pins.** Check each hunk: only helper
  lines and stamper blocks may differ.
- **Overload ranking carries the stamper.** It is plain Swift
  (non-generic beats generic) and observed on both toolchains;
  `TimestampStampingTests` is the standing guard and runs on Linux.
- **Real-compiler spelling of the unique name differs from the pin.**
  Expected: the pin shows the test context's spelling, the compiler
  mangles its own. Only the fixtures prove the real one.

### Complexity after the amendment

Still medium. The source change is two small emitter edits in one file
and no new API, ADR, dependency or diagnostic. The weight remains the
re-pin of all 21 expansion tests.
