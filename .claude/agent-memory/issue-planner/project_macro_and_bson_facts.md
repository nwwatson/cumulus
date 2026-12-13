---
name: cumulus-macro-and-bson-facts
description: Verified facts for planning any swift-syntax macro work, swift-syntax version bump, or BSON Codable behaviour in cumulus — prebuilt swift-syntax 602.0.0 on both toolchains (603.x is NOT prebuilt for Linux 6.2.4; prebuilts dir presence is not proof), CDN probe URLs, the Swift Testing wrapper for assertMacroExpansion, macro-target manifest facts, what a macro cannot diagnose (optional @Embedded), overload/unavailable ranking, KeyPath composition spelling, BSONDecoder error/Date shapes
metadata:
  type: project
---

Verified 2026-09-25 with a scratch package on Swift 6.4 (`swiftlang-6.4.0.34.1`,
macOS 27) and inside `swift:6.2-noble` (6.2.4-RELEASE, aarch64) while
planning #102. Re-verify on a toolchain bump.

**swift-syntax / macro targets**
- `exact: "602.0.0"` is served **prebuilt** on both: macOS
  `~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/602.0.0/`
  (`swiftlang-6.4.0.34.1-macosx27.0-MacroSupport.zip`), Linux downloads
  `download.swift.org/prebuilts/swift-syntax/602.0.0/swift-6.2.4-RELEASE-MacroSupport-ubuntu_noble_aarch64.tar.gz`
  (~3 s). Zero `SwiftSyntax*` modules compile from source. The bundle
  includes `SwiftSyntaxMacrosGenericTestSupport` and
  `SwiftSyntaxMacroExpansion`. Prerelease tags (604/605) exist but are not
  prebuilt.
- **603.x prebuilt availability (probed 2026-10-05, #149):** swift.org
  publishes **no** prebuilt 603.0.0 or 603.0.1 for either toolchain, and
  no 603.x at all for `swift-6.2.4-RELEASE` (only 601.0.1 and 602.0.0 have
  a `…/<v>/swift-6.2.4-RELEASE-manifest.json`). 603.0.2 is prebuilt for
  `swiftlang-6.4.0.34.1` macOS only. Probe URLs (200 = exists; use plain
  `curl -sL -o /dev/null -w '%{http_code}'`, no `-r` range header):
  `https://download.swift.org/prebuilts/swift-syntax/<v>/swiftlang-6.4.0.34.1-macosx27.0.json`
  (macOS 6.4, SwiftPM's newer `<swift>-<platform>.json` scheme) and
  `…/<v>/swift-6.2.4-RELEASE-manifest.json` (Linux 6.2.4, the older
  `<swift>-manifest.json` scheme). Verify with a `git archive` scratch
  copy + `swift package resolve` + `swift build -v`, not by guessing.
- **`.build/prebuilts/<pkg>/<v>/` presence is NOT proof of a prebuilt.**
  SwiftPM creates it anyway: empty on 6.4/macOS, and on 6.2.4/Linux it
  writes a placeholder `swift-6.2.4-RELEASE-manifest.json` whose content
  is `{"libraries":[],"version":1}`. Proof of a prebuilt = cache bundle
  with `Modules/` + `lib/` (and **zero** `.o` files) plus no
  `checkouts/swift-syntax/Sources` compile jobs in `swift build -v`;
  proof of from-source = `SwiftSyntax.o`/`SwiftParser.o` in products
  (6.4 swiftbuild layout `.build/out/Products/Debug/`) or
  `SwiftSyntax*.build` dirs under `.build/<triple>/debug/` (6.2.4). An
  issue that says "prebuilt resolved" based on the directory is wrong.
- From-source swift-syntax clean-build cost in `swift:6.2-noble`
  (Apple M4 Docker VM, native fs, `swift build -v`, single runs): 602.0.0
  prebuilt = 3 m 47 s (SwiftPM "226 s"); 603.0.1 from source = 4 m 15 s
  (SwiftPM "254 s", 269 swift-syntax compile jobs) — ≈ +28 s / +12 %. A
  clean 602.0.0 container build prints the termination-frame `Internal
  Error` line 4 times (deterministic enough to use as a repro).
- `.macro(name:dependencies:swiftSettings:)` accepts `swiftSettings`
  (warnings-as-errors builds clean); the manifest needs
  `import CompilerPluginSupport`.
- Macro implementation types are internal → tests `@testable import` the
  macro module. `MacroSpec` is in `SwiftSyntaxMacroExpansion` — import it
  and list the product explicitly.
- Swift Testing wrapper (no XCTest): call
  `SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion(…, macroSpecs:,
  failureHandler: { Issue.record(Comment(rawValue: $0.message),
  sourceLocation: SourceLocation(fileID:filePath:line:column:)) },
  fileID:filePath:line:column:)` — those four are `StaticString`/`UInt`,
  so the wrapper takes `#fileID`-style defaults and forwards them.
  Failures land at the wrapper call with the tool's `-`/`+` diff.
- Expansion pins are BasicFormat-formatted: 4-space indent, blank line
  between members, `static var x: T {` / body / `}` on three lines — an
  ADR's one-line listing will not match byte-for-byte.
- A `public struct` needs the macro to **mirror `public`** onto every
  emitted member, or swiftc says "must be declared public because it
  matches a requirement in public protocol".
- Extension macros: use the `type` passed to `providingExtensionsOf` (gives
  `Outer.Inner` for nested decls), not the struct's name token.
  `context.diagnose` on a node in the original source reports at that
  line/column (specs `line:column:` pinned it).
- An `init` in an extension **may assign `let` stored properties** (same
  module) and the memberwise init survives.
- A model file that imports only the ODM module can use `ObjectID()` and
  `.hexString` through `public typealias ObjectID = ObjectId` (MongoKitten
  `@_exported import BSON`).

**What a macro cannot know / Swift ranking**
- A macro sees only the attached syntax; the parent of `var t: T?` cannot
  learn `T` is `@Embedded`. Type-level tricks do NOT error: an
  `@available(*, unavailable)` overload (constrained `KeyPath<R, V?> where
  V: P`) beside an available generic one → the available one is chosen
  silently; same with `@_disfavoredOverload` on the fallback; same with an
  `@available(*, unavailable) extension Optional: P where Wrapped: P`.
  Swift never selects an unavailable candidate while an available one
  exists. Do not plan compile-time diagnostics that need type info.
- Overload-by-specificity (`<V>` vs `<V: P>`) is the reliable way to make
  macro-generated code branch on a protocol at compile time.

**KeyPath composition**
- `KeyPath<Root, V>.appending(path: PartialKeyPath<V>)` does not type-check;
  use `(base as PartialKeyPath<Root>).appending(path: sub)` (returns
  `PartialKeyPath<Root>?`) and compare with `==`. Optional-chained key paths
  (`\.t?.x`) never equal a composed one → `nil`.
- Computed `static var` of `[PartialKeyPath<Self>]` is fine under strict
  concurrency; only stored statics are refused.

**BSON 8.2.2 Codable behaviour (same on both platforms)**
- Missing required key → `BSONValueNotFound`
  (`Couldn't find type String at path "["name"]"`), **not** `DecodingError`
  (JSONDecoder gives `DecodingError.keyNotFound`).
- `Date` is stored as BSON datetime: **millisecond** precision — round-trip
  fixtures need whole-second dates.
- `encodeIfPresent(nil)` omits the key; `decodeIfPresent` handles both
  missing and null.

**Unresolvable-KeyPath trap and KeyPath rendering (probed 2026-11-10, #134)**
- Every path-taking ODM API (operators, factories, `sorted`,
  `count(groupedBy:)`, `Index.init`/`.text`) funnels through
  `Predicate<M>.path(_:)`, whose `preconditionFailure` interpolates
  `\(M.self)` and `\(keyPath)`. No test pins that trap; CumulusDataTests
  comments saying "Swift Testing has no death tests" are stale (exit tests
  work, see [[cumulus-request-scope-and-exit-test-facts]]).
- **A `preconditionFailure` message prints in debug builds only.** Probed
  as the real trap (not a `print`) on 6.4.2 macOS and 6.2.4
  `swift:6.2-noble`: debug prints `Fatal error: <message>`; `-O` prints no
  message (0 bytes on macOS, only the `*** Signal 5` backtrace banner on
  Linux), exit 133 either way. The app Dockerfile builds `-c release`, so
  never write "traps with <message>" / "names the model" in an ADR, doc
  comment or plan without "in debug builds". An exit test asserting on
  stderr passes under `swift test` and fails under `swift test -c
  release`. (`fatalError` does print under `-O`; that is a code change,
  not a wording fix.) A plan that probes a trap message must run the trap
  in both configurations; probing the interpolation with `print` is how
  #134's plan shipped a false sentence into ADR 0021 (review of #181).
- The *interpolation* `"\(keyPath)"` for an optional chain `\K.t?.x`
  renders `\K.t?.x?` (trailing `?`) on 6.4.2 macOS and 6.2.4 Linux, debug
  and `-O` — a fact about the string, not about what a trap prints. A computed
  component (`\K.tags.count`) prints by name on macOS but
  `<computed 0x… (Int)>` on Linux — never pin or promise the full KeyPath
  spelling in a message; assert the stable prefix.
- A property-level marker cannot rescue a type-info diagnostic: the macro
  could diagnose only the *marked* property, the unmarked one stays
  invisible unless the marker is made mandatory. Use this argument before
  proposing "add a marker so the macro can see it".
- "Erratum" to an accepted ADR = a short `extends` record (0014 is the
  model); no accepted ADR has ever been edited in place.

**Why:** #102 planning spent ~45 minutes on these; #104/#106/#121/#122 and
M2's dirty-tracking macro sit on the same facts.

**How to apply:** cite for any `area:odm` macro or Codable plan, any test
that round-trips through BSON, and any plan proposing a compile-time
diagnostic from a macro. Related: [[cumulus-fixture-and-test-facts]],
[[probe-language-claims]], [[cumulus-swiftpm-consumer-facts]].

**Extension-macro conformances, scan diagnostics, expansion-buffer errors
(probed 2026-11-12 on a patched scratch copy, #136; 6.4.2 macOS and
6.2.4 `swift:6.2-noble`)**
- `conformingTo protocols` is **empty** when the struct already writes the
  conformance (`@Model struct T: Model`) and non-empty when it writes only
  a refined-from protocol (`: Codable`). Both toolchains. Emitting the
  clause unconditionally gives `macro expansion @Model:1:31: error:
  redundant conformance`.
- swift-syntax's test `MacroSystem` passes `MacroSpec(type:conformances:)`
  **verbatim** — no filtering against the inheritance clause, and the
  default is `[]`. A macro that honours `protocols` needs the test helper
  to pass the conformance, or every pin loses its clause. Any plan that
  touches this must change the helper first, as its own verifiable step.
- `Diagnostic(node: variable.bindings, …)` reports at the first binding
  name (column after `private var `), not at the modifier.
- Definite-initialization errors in an expansion (`immutable value
  'self.x' may only be initialized once`) are emitted after type checking,
  so any other error in the module hides them — isolate the shape (or use
  `swiftc -emit-sil`) before saying "no error".
- Generated `init(from:)`/`encode(to:)` locals shadow stored properties:
  a property named like the container breaks **both** functions, and
  `self.` is needed on the encode argument too. `decoder`/`encoder`
  properties are fine once `self.`-qualified.
- A default that names a static member unqualified (`static let d = 3;
  var x: Int = d`) is valid Swift but fails when copied into a generated
  init (`static member 'd' cannot be used on instance of type`). Unfixed
  as of #136; no syntax-only fix (macro cannot tell static from global).
- Scratch-probe cost: `git archive HEAD | tar -x` + `swift build
  --build-tests` cold = ~4 min on macOS; rebuild after a macro patch =
  15 s; the same tree piped by `tar` into `swift:6.2-noble` builds with
  tests in ~3 min. Cheap enough to run every either/or choice before
  planning it.

**Defaults copied into generated code, `makeUniqueName`, lookup (probed
2026-11-17 on a patched scratch copy, #186; 6.4.2 macOS and 6.2.4
`swift:6.2-noble`)**
- `context.makeUniqueName("x")` is accepted by the real compiler as a
  local `let` name **and as a parameter's internal name**
  (`init(from <unique>: any Decoder)`), both toolchains. In swift-syntax
  602's test context the spelling is `__macro_local_<len><base>fMu_`
  (`__macro_local_1cfMu_`, `__macro_local_7decoderfMu_`), deterministic.
- A user expression spliced into a generated function body can capture a
  generated local **silently**: `var s: String = "\(c)"` with a global `c`
  compiles and decodes the container's description. A "does it compile"
  probe is not enough for splice-capture questions; run it.
- Rename-vs-diagnose rule of thumb: a token scan that over-approximates
  is harmless when it only triggers a rename (any name works) and harmful
  when it triggers a diagnostic or a rewrite (`.c`, `Foo(c:)`, closure
  locals are false positives). String interpolation is real tokens in the
  tree, so a token scan sees `"\(c)"`.
- Unqualified lookup in a property initializer stops at the type's static
  member: global `let d = 5` + `static let d = "s"` + `var x: Int = d` is
  a type error, not a fallback to the global. So `d` → `Self.d` is a
  faithful rewrite when the body declares `static d`.
- **An extension of a nested type cannot see the enclosing type's members
  bare.** `struct Outer { enum Kind…; @Embedded struct Inner { var k: Kind
  = .a } }` fails in the expansion with `cannot find 'Kind' in scope`
  (types and defaults both). Unfixed and unfiled as of #186's plan.
- Scratch build timings this run: macOS cold `swift build --build-tests`
  2 m 21 s; container cold 7 m 6 s (slower than the 3 min noted above —
  budget 10 min and run it in the background).

**Generic `_id` conditions (2026-11-18, #127):** nothing in CumulusData
resolves a KeyPath through the `Model.id` protocol requirement (no
`\.id`/`\M.id` in `Sources/CumulusData`); whether `fieldPath` recognises
that witness KeyPath is unprobed and `Condition.path` traps when it does
not. Generic framework code that needs "this document" appends the raw
`["_id": id]` fragment to `Query.conditions` (both `package`) instead.
`count(on:)` ignores sort/skip/limit; `first`/`exists` honour skip.
Vapor's `Environment ==` compares `name` only.

**Nested structs, lexicalContext, and the type-free `init(from:)` (probed
2026-12-08 on a patched scratch copy, #191; 6.4.2 macOS and 6.2.4
`swift:6.2-noble`)**
- `context.lexicalContext` IS populated for an extension macro by the real
  compiler, but each enclosing declaration arrives with its **member block
  stripped** (`struct PO {}`). It adds nothing over the `type` argument
  (`PO.Inner`, a `MemberTypeSyntax`); a macro cannot learn what the parent
  declares, so "qualify outer names" and "diagnose outer names" are both
  unsound. Top-level structs get an empty array.
- swift-syntax 602's test `MacroSystem` passes `Outer.Inner` as the
  extended type for a nested struct — no helper change needed. It may
  reprint a one-line nested `enum … { case a, b }` reformatted; write
  fixtures multi-line and take expected text from the tool's diff.
- **A generated `init(from:)` need not spell property types or copy
  defaults.** Local generic functions (`func required<T: Decodable>(_ key:
  CodingKeys) throws -> T`) infer `T` from `self.x = try required(.x)`;
  locals need no `names:` entry. A property's own initial value already
  runs in an initializer declared in an extension, and a struct's
  initialized stored property may be read before the rest are, so a
  default is `try optional(.x) ?? self.x`. Whole tree built and all
  non-macro suites passed with this shape on both toolchains.
- The pre-#191 shape (`decodeIfPresent(T.self…) ?? <default>`) evaluated a
  default **twice** on a missing key (property initializer + the copied
  expression) and once when present; never argue "copying keeps defaults
  lazy".
- Any change to `init(from:)` emission re-pins every expansion test (21 as
  of #191); diagnostics tests are unaffected. Budget "medium" for it.
- Probe output hygiene: a failed `swift build` prints multi-kilobyte
  frontend command lines; always pipe through `cut -c1-300`.

**Generic structs, generated generic locals, local overloads (probed
2026-12-08 on a patched scratch copy, review of #279; 6.4.2 macOS and
6.2.4 `swift:6.2-noble`)**
- `@Model`/`@Embedded` on a **generic struct** (`struct Box<T: Codable &
  Sendable>`) compiles, decodes, encodes and answers `collection`,
  `fieldPath`, `fieldKeyPaths`. No fixture existed before #279's review,
  which is how a regression there shipped.
- A generic function emitted into `extension Box` whose parameter has the
  struct's parameter name is an **error**: `generic parameter 'T' shadows
  generic parameter from outer scope with the same name`. Any generated
  named generic parameter must come from `context.makeUniqueName`
  (test-context spelling `__macro_local_1TfMu_`, same across pins when
  called once per expansion; a second call or a second macro'd struct in
  one source gets another suffix). Where the type need not be named, use
  `some Any` / `inout some Any` and avoid the name.
- **Local function overloads work as compile-time type branches**:
  `func stamp(_ p: inout Date) { p = now }` beside
  `func stamp(_ p: inout some Any) {}` picks the non-generic one on an
  exact match and the no-op otherwise, clean under warnings-as-errors (no
  unused-local-function warning). A way to branch on a type inside one
  generated body with no public helper.
- In `extension Outer.M`, `Date` is the file-scope (Foundation) `Date`
  even when `Outer` declares its own; the struct body's `Date` is
  `Outer.Date`. Any emitter that decides by spelling (`Date`, `ObjectID`)
  and then assigns across that boundary fails in the expansion. An outer
  `ObjectID` gives a correct `does not conform to protocol 'Model'`.
- A new-generation plan that changes generated code must list generic
  structs and "enclosing type shadows a name the emitter spells" among
  its probe shapes.
- Container timing this run: tree piped by `tar` (no `.build`), cold
  `swift build --build-tests` 140 s.

**#295 (planned 2026-12-09) — ObjectID and AsyncSequence facts, verified**
- BSON 8's `ObjectId()` is a 4-byte seconds timestamp + 8 **random** bytes,
  no counter: two ids made in the same second order randomly. A "fresh id
  sorts after the cursor" claim only holds across seconds; tests seed fixed
  old ids (`ObjectID("6500…01")!`) and insert a fresh `ObjectID()` as the
  "later" one.
- BSON's `ObjectId <` is **broken**: equal timestamps return
  `lhs._random == rhs._random`. Never `sorted()` ObjectIDs in tests or
  code; sort by `.hexString` (byte order, what Mongo uses).
- A public `AsyncSequence, Sendable` with `typealias Failure = any Error`
  and Sendable struct iterators (`mutating func next() async throws`)
  compiles under Swift 6 + `-warnings-as-errors` on 6.4 and 6.2-noble and
  iterates from `@MainActor`/actors. Inside the nested `AsyncIterator`,
  bare `min(…)` resolves to AsyncSequence's instance method (error): use
  `Swift.min`.
- `f(_ first: T, _ rest: T..., on:)` called as `f(on: x)` fails with
  `missing argument for parameter #1 in call` on both toolchains.

**Macro-emitted protocol members, real-macro swiftc probes (probed
2026-12-12 on a patched scratch copy, #376; 6.4.2 macOS and 6.2.4
`swift:6.2-noble`)**
- An extension macro may only emit names its `@attached(extension, names:)`
  list covers (`Sources/CumulusData/Macros.swift`). A new emitted member
  without `named(x)` fails every model: `declaration name 'x' is not
  covered by macro 'Model'`. ADR "What it touches" lists have missed this
  file; add it to any plan that emits a new member.
- A member the macro emits collides with a same-named member in a
  same-module extension, whatever its type: `invalid redeclaration of 'x'`
  on the user's line. Inside `#if` in the struct body the same error lands
  at `macro expansion @Model:N`. From **another module** the extension
  compiles and is silently unused (the witness is fixed). "Extensions
  collide" is a same-module claim only.
- Removing a protocol default makes soundness independent of any syntactic
  macro check: an accepted-but-wrong declaration is `does not conform`,
  never silent. Hand-written `Model` conformers exist only in
  `Tests/CumulusDataTests/ModelTests.swift` and six `CompileFail/`
  fixtures; they break when a default goes (fixtures at test time, not
  build time).
- `static let x: [PartialKeyPath<T>] = …` is a Swift 6 error (`not
  concurrency-safe because non-'Sendable' type`); never recommend
  `static let` for KeyPath lists in a message or doc.
- Real `@Model` under bare `swiftc -typecheck`: the CompileFail harness
  arguments plus `-load-plugin-executable <.build/debug>/<tool>#CumulusDataMacros`,
  tool = `CumulusDataMacros` on macOS, `CumulusDataMacros-tool` on Linux.
  Macro diagnostics print at the fixture's own line with a
  `(from macro 'Model')` suffix. This is the only Linux proof of macro
  behaviour (CumulusDataMacrosTests is not built there).
- Fixture shape that pins "requirement has no default": a plain struct,
  then `extension Post: Model {}  // COMPILE-FAIL`; the error and the note
  `protocol requires property 'x'` land on that line.
- ADR 0061 pipeline save: the first `save` after `create` reports modified
  1 (`$mergeObjects` moves readonly fields to the end); an identical second
  one reports matched 1, modified 0. An "unchanged save" test needs the
  same clock, a prior save, and a driver-level witness.
- prose-swift's local checkout can sit on a stale branch: build
  `git archive origin/master` in a scratch dir beside a `cumulus` sibling
  (a symlink to the patched tree works), 128 s cold. Warm scratch copy of
  cumulus via `cp -cR <main>/.build`: first rebuild 85 s.
