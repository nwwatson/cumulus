# Issue #186: Macro diagnostics: defaults that name a static member or a shadowed local, backticked id

## Understanding

Three declaration shapes under `@Model` / `@Embedded` are valid Swift but
misbehave. Items 1 and 2 fail inside the macro's expansion buffer, and item
3 gets a second, false error. All three are fixed in
`Sources/CumulusDataMacros/StoredProperties.swift`, which both macros
share. The issue is a `kind:chore` follow-up from #136 and the review of
PR #184. It names no Prose file and needs none. Its blocker (#136) is
merged; this plan was written against `origin/master` at 060f24d.

Read `docs/plans/issue-136.md` first. It records how the scan walks stored
properties, why assignments are `self.`-qualified, and why the test helper
`expandsTo` passes the conformance. None of that changes here.

**Baseline, observed.** A scratch copy of 060f24d, Swift 6.4.2 on macOS,
fixture files added to `CumulusDataTests`:

| shape | what happens today |
|---|---|
| `static let d = 3; var x: Int = d` under `@Model` | `macro expansion @Model:13:65: error: static member 'd' cannot be used on instance of type 'P1'` |
| the same under `@Embedded` | `macro expansion @Embedded:8:65: error: static member 'd' cannot be used on instance of type 'E1'` |
| `var x: Int = late`, with `extension P5 { static let late = 4 }` | the same error, naming `late` |
| `var x: Int = Self.late`, same extension | compiles; a missing key decodes to 4 |
| file-scope `let c = 5`, `var x: Int = c` | `macro expansion @Model:13:65: error: cannot convert value of type 'KeyedDecodingContainer<P2.CodingKeys>' to expected argument type 'Int'` |
| the same with `var x: Int = c + 1` | the same error |
| file-scope `let decoder = 7`, `var x: Int = decoder` | `… cannot convert value of type 'any Decoder' to expected argument type 'Int'` |
| file-scope `let c = 5`, `var s: String = "\(c)"` | **compiles, and is wrong at runtime.** The memberwise initializer gives `"5"`; decoding a document without `s` gives `"KeyedDecodingContainer<CodingKeys>(_box: …"` |
| ``let `id`: ObjectID = ObjectID()`` | the `let`-with-default error at the binding, plus `'@Model' struct 'P4' needs a stored property 'id: ObjectID'` at the struct name |
| ``var `id`, other: ObjectID`` | the multi-binding error, plus the same missing-id error |
| ``var `id` = ObjectID()`` | the unreadable-property error, plus the same missing-id error |

The issue's three claims all hold. Three things it does not say:

- Item 2 has a silent form. An interpolated default compiles and decodes
  the container's description. No diagnostic limited to bare identifiers
  can catch it. This decides item 2 below.
- Item 2 fails the same way for `c + 1`.
- Item 3 has three routes, not one. Every insert into `reportedNames`
  keeps the backticks, so the multi-binding and unreadable shapes
  double-report too. The fix and the tests cover all three.

**Decisions on the either/or items.** Each was applied to the scratch copy
and run on macOS (Swift 6.4.2) and in `swift:6.2-noble` (6.2.4).
§ Test Strategy quotes the output.

- **Item 1: qualify as `Self.d`, do not diagnose.** A default that is
  exactly one bare identifier naming a `static` property declared in the
  struct's own body is emitted as `Self.<name>`.
  - Why: the declaration is valid Swift and the rewrite means the same
    thing, so there is nothing to tell the user. A diagnostic would refuse
    working code and ask for a change (`Self.d`) the macro can make itself.
  - Why the rewrite is faithful: in a property initializer a bare name
    finds the type's static member and stops there. Probed in plain Swift:
    with a global `let d = 5` and a member `static let d = "s"`,
    `var x: Int = d` fails with `cannot convert value of type 'String'`,
    so the global is never considered. When the body declares `static d`,
    a bare `d` is that member.
  - What counts as a static: every binding with an identifier pattern in
    every `static` variable declaration directly in the member block,
    stored or computed, including each name of `static let d = 3, f = 4`.
    Static functions are not collected; a stored property of function type
    cannot be decoded, so a bare function name is never a usable default.
  - Names are compared without backticks. The emitted text keeps the
    written spelling (``Self.`default` ``).
  - **Statics declared in extensions: nothing changes for them.** The
    macro sees only the attached declaration, and cannot tell an unseen
    static from a global. The default is copied verbatim and the error
    stays in the expansion buffer (third row above). The user's fix is to
    write `Self.late` in the default, which compiles today (fourth row).
    The `@Model` doc comment gains one sentence saying so. This is the one
    shape in the issue that neither expands nor gets a diagnostic on its
    own line; the issue anticipates it ("say what happens to those").
- **Item 2: rename with `context.makeUniqueName`, but only when a default
  mentions the name.** If any default copied into `init(from:)` contains an
  identifier token spelled `c`, the container local is named by
  `context.makeUniqueName("c")`. If any contains `decoder`, the decoder
  parameter is named by `context.makeUniqueName("decoder")`. Each name is
  decided on its own. Otherwise the generated text is byte-identical to
  today's.
  - Why not diagnose: the silent row above. A bare-identifier diagnostic
    leaves `"\(c)"` decoding garbage and `c + 1` failing in the buffer. A
    diagnostic driven by a token scan would refuse `= .c` and `Foo(c: 1)`,
    which are fine code. The remedy is also awkward: rename your global,
    or qualify it with a module name the message cannot know.
  - Why not rename always: #136 declined that because `__macro_local_…`
    (or the compiler's `$s…` name) would appear on every line of every
    pin, of ADR 0013's listing, and of what a developer sees under Expand
    Macro or in an error that quotes a generated line. That reason still
    holds. The collision is rare; the readable `c` is seen by everyone.
  - The token scan over-approximates on purpose. `.c`, an argument label
    `c:` and a closure-local `c` all trigger the rename. That is harmless:
    the expansion compiles either way, with a different local name. A
    reference that resolves to the generated local has to be spelled as
    that identifier token, so the scan cannot miss one. String
    interpolation is parsed into tokens, so `"\(c)"` is caught (probed).
  - A default rewritten by item 1 is not scanned. `static let c = 1;
    var x: Int = c` becomes `?? Self.c` and the container stays `c`.
  - `@Model`'s `id` default is not copied into `init(from:)` (#136), so it
    is not scanned either.
  - `encode(to:)` is untouched. No default is copied into it, so its `c`
    and `encoder` cannot collide with one.
- **Item 3: no choice.** `reportedNames` stores names without backticks.
  The messages keep the name as written (``'`id`'``).

**Interpretation flagged.** Acceptance criterion 2 expects some existing
pins to change, and asks the PR to name them. With these choices **none
change**: all 25 tests in `CumulusDataMacrosTests` passed unchanged against
the patched copy. The PR body should say "no existing pin changed". For
contrast, renaming unconditionally would have changed the `init(from:)`
signature, container line and every assignment line in all ten existing
expansion pins: `categoryExpandsAsInADR0013`,
`publicStructGetsPublicMembers`, `letPropertiesAreStored`,
`optionalWithDefaultDecodesIfPresentThenDefaults`,
`computedAndStaticAreSkipped`, `handWrittenConformanceEmitsNoClause`
(ModelMacroTests) and `typographyExpandsWithFieldKeyPaths`,
`idIsNotRenamed`, `handWrittenConformanceEmitsNoClause`,
`defaultedIDIsAnOrdinaryField` (EmbeddedMacroTests).

## Milestone

M1 (Public Prose, read-only; `docs/PRD.md` §5). The Prose need is the model
layer every M1 page reads through. No Prose model (draft 21) contains these
shapes. The pull is the same as #136's: prose-swift's models are the first
Cumulus models anyone writes, and an error that points into generated code,
or a default that silently decodes wrong, costs time on each one. The issue
is on the M1 ledger (`docs/issues/m1/README.md` line 142, under "Follow-ups
filed during M1").

## ADR Coverage

**No new ADR is needed. There is no new app-developer-facing API.** No
type, function, attribute or macro parameter is added. `@Model` and
`@Embedded` keep their signatures and their `@attached(extension,
conformances:, names:)` declarations. The generated member names are the
same; a `makeUniqueName` local needs no `names:` entry.

ADR 0013 (`docs/adr/0013-odm-surface.md`) covers what is touched: §1 (the
macro, its generated members and its compile-time diagnostics) and "What
`@Model` expands to". #136's macro diagnostics have no ADR of their own.
That plan recorded them as a consequence of ADR 0013 §1, and the maintainer
settled that on 2026-11-12. This issue follows the same reading.

Two points a reviewer might raise:

- **`Self.` and the unique names make some expansions differ from ADR
  0013's listing.** Only for the shapes in this issue. The `Category` pin,
  which is the listing's counterpart, does not move. Accepted ADRs are not
  edited for sample drift (`docs/adr/README.md`).
- **The extension-static limit is a documented limit, not a design
  decision.** It follows from a macro seeing only the attached syntax. It
  goes in the `@Model` doc comment, not in an ADR.

## Files to Touch

- `Sources/CumulusDataMacros/StoredProperties.swift` — the whole fix.
  - A shared backtick-stripping helper; the inline strip in `read` moves
    into it.
  - A first pass over the member block that collects static property
    names.
  - `read` rewrites a bare-identifier default that names one of them to
    `Self.<as written>`.
  - `StoredProperty` gains the set of identifier tokens in a default that
    was not rewritten.
  - `reportedNames` stores stripped names at all three insert sites.
  - `initFromDecoder` takes the expansion context and picks the container
    and decoder names.
  - Doc comments on the changed members.
- `Sources/CumulusDataMacros/ModelMacro.swift` — pass `context` to
  `initFromDecoder`. The `reportedNames.contains("id")` check stays as
  written; it becomes correct once the set holds stripped names.
- `Sources/CumulusDataMacros/EmbeddedMacro.swift` — pass `context` to
  `initFromDecoder`.
- `Sources/CumulusData/Macros.swift` — doc comment on `@Model` only: a
  default may name a static member declared in the struct's body; one
  declared in an extension must be written `Self.member`.
- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — three new
  expansion pins and three new diagnostic tests (§ Test Strategy).
- `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift` — two new
  expansion pins.
- `Tests/CumulusDataTests/ModelMacroDefaultTests.swift` — **new file.**
  Real-compiler fixtures and a runtime suite for the shapes that expand.
  This is the only proof that runs on Linux; `CumulusDataMacrosTests` is
  macOS-only (`Package.swift`, the `#if !os(Linux)` block at the end). It
  is a new file because the fixtures need file-scope `private let c` and
  `private let decoder`, which must not sit beside the unrelated fixtures
  in `Tests/CumulusDataTests/ModelMacroTests.swift`.
- `docs/issues/m1/README.md` — tick the #186 box (line 142) in the same
  PR.

No change to `Package.swift`, `MacroDiagnostic.swift` (no new message),
`MacroTesting.swift`, the conventions skill, the fixture app, or
`Sources/cumulus/AppTemplate`. The generator is untouched, so the
generator build is not required.

## Order of Operations

0. Fetch and rebase on `origin/master`. Confirm `Sources/CumulusDataMacros/`
   is unchanged from 060f24d (last touched by 21227e6).
1. **Item 3.** Add the backtick-stripping helper, use it in `read`, and
   store stripped names in `reportedNames` at all three insert sites: the
   multi-binding `formUnion`, the unreadable branch, and the refused-`let`
   branch. Do not change the names passed to the diagnostic messages. Add
   the three diagnostic tests. The existing 25 tests pass unchanged.
2. **Item 1.** Collect static property names before the main loop. In
   `read`, rewrite the default when the initializer is a
   `DeclReferenceExprSyntax` with no argument names and its base name,
   stripped, is in the set. Add the `@Model` pin. Existing pins are
   unchanged; `computedAndStaticAreSkipped` declares statics but no
   default names them.
3. **Item 2.** For each accepted property whose default was not rewritten
   in step 2, record the stripped text of every `.identifier` token in the
   initializer expression. `initFromDecoder(idKey:in:)` unions those sets
   over the properties whose default it copies. It asks
   `context.makeUniqueName("c")` when the union contains `c`, and
   `context.makeUniqueName("decoder")` when it contains `decoder`. The
   header, the container line and every assignment use the chosen names.
   Update both call sites. Add the remaining pins.
4. Add `Tests/CumulusDataTests/ModelMacroDefaultTests.swift`.
5. Doc comments: `Macros.swift`, and the changed members of
   `StoredProperties.swift`. The `initFromDecoder` comment should say when
   the names change and why `encode(to:)` needs no rename.
6. Run the three mutant checks in § Test Strategy.
7. Tick the ledger box. Run `swift format --in-place` on the touched files
   (line length 110; the long diagnostic strings need wrapping as in the
   neighbouring tests), then `bin/check`.
8. Linux: run `swift build --build-tests` and
   `swift test --skip-build --filter "ModelMacro"` in a `swift:6.2-noble`
   container on its native filesystem. Pipe the tree in with
   `git archive "$(git write-tree)" | docker run --rm -i swift:6.2-noble …`;
   do not bind-mount. Record the result in the PR body, per CLAUDE.md. A
   clean container build may print `Internal Error: dataCorrupted …`,
   which is harmless (ADR 0017).

## Test Strategy

All Swift Testing. No goldens (no template-compiler change), no Mongo (the
runtime tests use `BSONDecoder` directly, as the existing suite does), and
no generator change.

**Existing tests.** All 25 in `CumulusDataMacrosTests` and the 10 in
`Tests/CumulusDataTests/ModelMacroTests.swift` must pass **unchanged**. If
an existing expansion pin moves, the condition in step 3 is wrong; fix the
condition, do not re-bless the pin.

**New in `Tests/CumulusDataMacrosTests/ModelMacroTests.swift`.**

`@Suite("@Model expansion")`:

- `staticMemberDefaultIsQualifiedWithSelf`. Members: `static let d = 3,
  f = 4`, ``static var `default`: Int { 9 }``, `var id: ObjectID`,
  `var x: Int = d`, ``var y: Int = `default` ``, `var z: Int = e`,
  `var w: Int? = f`. The patched copy produced this `init(from:)`; the rest
  of the extension is the usual shape:

  ```
  init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      self.id = try c.decode(ObjectID.self, forKey: .id)
      self.x = try c.decodeIfPresent(Int.self, forKey: .x) ?? Self.d
      self.y = try c.decodeIfPresent(Int.self, forKey: .y) ?? Self.`default`
      self.z = try c.decodeIfPresent(Int.self, forKey: .z) ?? e
      self.w = try c.decodeIfPresent(Int.self, forKey: .w) ?? Self.f
  }
  ```

  `z` is the line that pins "a name the body does not declare static is
  copied verbatim". That is also what an extension static gets.
- `defaultNamingAGeneratedLocalRenamesIt`. Members: `var id: ObjectID`,
  `var x: Int = c`, `var y: Int = decoder + 1`. Observed:

  ```
  init(from __macro_local_7decoderfMu_: any Decoder) throws {
      let __macro_local_1cfMu_ = try __macro_local_7decoderfMu_.container(keyedBy: CodingKeys.self)
      self.id = try __macro_local_1cfMu_.decode(ObjectID.self, forKey: .id)
      self.x = try __macro_local_1cfMu_.decodeIfPresent(Int.self, forKey: .x) ?? c
      self.y = try __macro_local_1cfMu_.decodeIfPresent(Int.self, forKey: .y) ?? decoder + 1
  }
  ```

  `encode(to:)` in the same pin keeps `var c = encoder.container(…)`.
- `anyMentionOfALocalNameRenamesIt`. Members: `var id: ObjectID`,
  ``var s: String = "\(`c`)"``, `var k: Kind = .decoder`. Observed: both
  names renamed as above, with `?? "\(`c`)"` and `?? .decoder` copied
  verbatim. It pins that interpolation and backticks are seen, and that
  the over-approximation (`.decoder` is not a reference to the local) is
  deliberate. Say so in the test's comment. (The planner's probe struct also
  had `= c` on `id`, which is not scanned; the pin does not need it.)

Notes for all three pins:

- The `__macro_local_…` spellings are what swift-syntax's test context
  returns. They are deterministic there. The real compiler produces
  different names.
- Do not give a fixture struct a stored property named `c` or `decoder`
  beside a default that uses the name. `var c: Int` with `var x: Int = c`
  is invalid Swift on the user's own line.

`@Suite("@Model diagnostics")`. Each expands to the source minus the
attribute and expects **exactly one** diagnostic, at line 3, column 9.
Observed on the patched copy:

| test | member | the one diagnostic |
|---|---|---|
| `backtickedLetIDWithADefaultIsReportedOnce` | ``let `id`: ObjectID = ObjectID()`` | ``stored property '`id`' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'`` |
| `backtickedMultiBindingIDIsNotAlsoReportedMissing` | ``var `id`, other: ObjectID`` | ``'@Model' reads one stored property per declaration; declare '`id`', 'other' separately`` |
| `backtickedUnreadableIDIsNotAlsoReportedMissing` | ``var `id` = ObjectID()`` | ``stored property '`id`' needs a type annotation or a literal initializer '@Model' can read`` |

**New in `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift`**
(`@Suite("@Embedded expansion")`):

- `staticNamedLikeTheContainerIsQualifiedNotRenamed`. `static let c = 1`,
  `var x: Int = c`. Expected: `let c = try decoder.container(…)` and
  `self.x = try c.decodeIfPresent(Int.self, forKey: .x) ?? Self.c`. It
  pins that item 1 runs before item 2's scan, and that `@Embedded`
  qualifies too.
- `onlyTheNamedLocalIsRenamed`. `var x: Int = decoder`, `var y: Int = 1`.
  Expected: `init(from __macro_local_7decoderfMu_: any Decoder) throws`,
  `let c = try __macro_local_7decoderfMu_.container(…)`, and assignments
  through `c`.

The planner observed both behaviours in one combined `@Embedded` probe
(`static let c = 1`, `var x: Int = c`, `var y: Int = decoder`,
`var z: Int = 1`), not as these two separate structs.

**New file `Tests/CumulusDataTests/ModelMacroDefaultTests.swift`**
(compiled on both platforms; the build is the proof):

- File-private `let c = 5`, `let decoder = 7`, `let e = 13`.
- A `@Model` struct with `static let d = 3, f = 4`, ``static var
  `default`: Int { 9 }``, `var id: ObjectID`, `var x: Int = d`,
  ``var y: Int = `default` ``, `var z: Int = e`, `var w: Int? = f`,
  `var q: Int = Self.late`, and an extension declaring
  `static let late = 11`. The last property is the documented remedy for
  extension statics.
- An `@Embedded` struct with `static let d = "three"`, `static let c = 1`,
  `var x: String = d`, `var n: Int = c`.
- A `@Model` struct with `var x: Int = c`, `var y: Int = decoder + 1`,
  `var s: String = "\(c)"`, `var encoder: Int = 2`.
- An `@Embedded` struct with `var x: Int = c`.
- `@Suite("@Model defaults that name other declarations")`:
  - `staticMemberDefaultsApply` — decode `["_id": ObjectID()]`; expect
    `x == 3`, `y == 9`, `z == 13`, `w == 4`, `q == 11`. Decode `[:]` into
    the embedded struct; expect `x == "three"`, `n == 1`.
  - `defaultsNamingGeneratedLocalsApply` — decode `["_id": ObjectID()]`;
    expect `x == 5`, `y == 8`, `s == "5"`, `encoder == 2`. The `s`
    assertion is the behavioural pin for the silent baseline row. Decode a
    document that carries all four keys and expect the stored values,
    which shows the renamed container still reads. Decode `[:]` into the
    embedded struct; expect `x == 5`.

The planner ran this fixture set against the patched copy. It built with
no warning and both tests passed on macOS (Swift 6.4.2) and in
`swift:6.2-noble` (6.2.4, native filesystem; 12 tests under the filter
`ProbeBaselineTests|ModelMacro`, the 10 existing plus these 2). In the same
container, a struct whose default names an extension static bare still
fails with `macro expansion @Model:13:65: error: static member 'late'
cannot be used on instance of type 'P5'`, the same text as on macOS.

**Mutant checks to run before opening the PR**, and state in the PR body:

- Drop the `Self.` rewrite: `CumulusDataTests` stops compiling with
  `static member 'd' cannot be used on instance of type`.
- Drop the rename: it stops compiling with `cannot convert value of type
  'KeyedDecodingContainer<…>'`.
- Strip backticks at only one of the three insert sites: two of the three
  new diagnostic tests report a second diagnostic.

**Gate.** `bin/check`. `CumulusDataMacrosTests` goes from 25 tests to 33.

## Non-Goals

- **Defaults that reach a static through anything but a bare identifier.**
  `d + 1`, `[d]`, `max(d, 1)` and `d.count` are named out of scope by the
  issue and stay as they are: copied verbatim, failing in the expansion
  when `d` is static. Do not walk the default expression rewriting
  references. That needs scope analysis (closure parameters, member names,
  argument labels) a syntax pass cannot do safely. Here an
  over-approximation would change meaning, unlike item 2's.
- **Diagnosing or fixing extension statics.** Not possible from syntax.
  Documentation only.
- **Members of an enclosing type.** Found while probing, and not in the
  issue. A `@Model` or `@Embedded` struct nested in another type may name
  the outer type's members bare (`var k: Kind = .a`, `var x: Int = o`).
  The generated `extension Outer.Inner` cannot: `macro expansion
  @Embedded:9:40: error: cannot find 'Kind' in scope`, and `cannot find
  'o' in scope` for a default. It affects property types as well as
  defaults, so it is wider than this issue. Do not fix it here. It
  deserves its own follow-up issue with a box under "Follow-ups filed
  during M1".
- **Moving defaults out of `init(from:)`** into generated static members
  so they resolve as they do in a property initializer. It might cover
  extension statics and every expression form. It also adds generated
  names (a change to the macro declarations' `names:`), changes every pin
  that has a default, and was not probed. If wanted, it is a new issue
  that starts with `/design-api`.
- **Renaming the locals unconditionally**, or renaming anything in
  `encode(to:)`.
- **Narrowing the token scan** (skipping `.c`, labels, closure locals).
  The over-approximation is harmless, and the narrow version is where a
  missed reference would hide.
- **Collecting static functions, nested types, tuple-pattern statics, or
  statics inside `#if` blocks** as names to qualify.
- **Changing diagnostic wording** to drop backticks from the quoted name.
  The message quotes the name as written.
- **A new diagnostic.** `MacroDiagnostic.swift` is not touched.
- **Editing ADR 0013**, or anything in #134 or #139.
- **Compile-fail fixtures under `Tests/CumulusDataTests/CompileFail/`** for
  the extension-static case. That would pin swiftc's wording for a known
  limit, on two toolchains, for no gain.

## Risks

- **The condition must leave the common case byte-identical.** The guard
  is the 25 existing tests passing unchanged.
- **`makeUniqueName` under the real compiler was observed, not
  specified.** The patched macro built real fixtures with both names
  renamed, including the parameter name in
  `init(from <unique>: any Decoder)`. Step 8 repeats this on the real
  branch. If either toolchain rejects the unique name as a parameter
  name, stop and report; do not hand-roll a name.
- **The pinned `__macro_local_…` spellings belong to swift-syntax
  602.0.0's test context.** A swift-syntax bump may change them. That
  would be a re-bless of four pins, not a behaviour change. Say so in the
  tests' comments.
- **Macro tests do not run on Linux.** Items 1 and 2 are proved there only
  by `ModelMacroDefaultTests.swift` compiling and passing. Do not fold
  that file's cases into `CumulusDataMacrosTests`.
- **File-scope fixture names.** `private let c` and `private let decoder`
  are visible to the whole new file. Keep the file to these fixtures.
- **Warnings are errors in the test targets.** The planner's fixture file
  built clean under the repo's settings. If a variant of it warns (an
  unused file-scope constant, say), fix the fixture; do not relax the
  setting.
- **A static and an instance property sharing a name.** `static let d` and
  `var d: Int` in one struct is legal, and a default `= d` then compiles
  and means the static (probed in plain Swift: it prints 3). `Self.d`
  keeps that meaning. No special handling is needed; do not add any.

## Complexity Assessment

low — agreed with `complexity:low`. The planner's scratch patch was 48
added and 15 removed lines, almost all in one file, with no new
dependency, API, diagnostic or ADR, and no existing pin changed. Every
behaviour was run before being planned. The one thing to get right is
that the rename is conditional, which the unchanged existing pins check.
