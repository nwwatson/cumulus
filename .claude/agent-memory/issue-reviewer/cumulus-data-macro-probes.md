---
name: cumulus-data-macro-probes
description: Reviewing @Model/@Embedded macro PRs (CumulusDataMacros) — what the test MacroSystem cannot prove, the name-vs-key backtick trap, and shapes still unhandled after #136
metadata:
  type: project
---

PR #184 (#136, 2026-11-13) reviewed clean: no Blocking. Facts worth
carrying into the next macro review:

- **Expansion pins cannot prove the conformance rule.** swift-syntax's
  test `MacroSystem` passes `MacroSpec(conformances:)` verbatim, so
  `expandsTo(..., compilerAddsConformance: false)` only asserts what the
  helper was told. The real proof that `protocols` is empty for a
  hand-written `: Model` is that `Tests/CumulusDataTests/ModelMacroTests.swift`
  *builds* (`Shape: Model`, `Pair: Embedded`, `Plain: Codable`). Check
  that file still carries all three shapes before accepting any change to
  the clause logic. The macro test target is macOS-only; CumulusDataTests
  is the Linux evidence.
- **`StoredProperty.name` keeps backticks, `.key` strips them.** Anything
  that compares a scan-reported name to a literal (`reportedNames.contains("id")`)
  misses the backticked spelling, so `` let `id`: ObjectID = ObjectID() ``
  gets the let-with-default error plus a second "needs a stored property
  id" error. Filed as a nit on #184; grep for new name-string comparisons.
- **Known unhandled shapes after #186 (PR #188, 2026-11-17, clean):** a
  body static reached through a non-bare default (`c + 1`, `[d]`) and any
  extension static written bare still fail in the expansion (out of scope
  by the issue; doc says write `Self.member`); a `@Model`/`@Embedded`
  nested in another type cannot name outer members bare (unfiled at #188);
  tuple patterns get the unreadable-property message. Fixed by #188: bare
  body statics become `Self.d`, `c`/`decoder` are renamed via
  `makeUniqueName` only when a default mentions that spelling, and
  `reportedNames` is backtick-stripped.
- **Mutant recipe for default-splice PRs** (git-archive scratch copy, cold
  `swift build --build-tests` about 2.5 min, then under 1 min each):
  replace the `statics.contains(...)` test with `false`; replace each
  `makeUniqueName` ternary with the plain name; un-strip one
  `reportedNames` insert. The first two must break the *CumulusDataTests
  build* (that is the Linux-visible proof), the third must fail the
  backticked-id pins. Runtime fixtures must assert values, not just
  compile: `"\(c)"` captures the container silently.
- **Variant pins are not always compiled.** #188 pinned `.decoder`,
  `` "\(`c`)" `` and a decoder-only rename in the macro tests without a
  CumulusDataTests fixture; a ZZProbe file in the scratch copy showed they
  work. Grade as met plus Should Fix, and run the probe.
- **AC reading:** "Category pin does not change except item 5's
  assignments" was met with `self.` on the `encode(to:)` arguments too;
  that is part of the same fix (a local `var c` shadows the property in
  `c.encode(c, …)`), not an unexplained hunk.

- **#279 (#191, 2026-12-08), one Blocking:** `init(from:)` stopped
  spelling types and copying defaults (`self.x = try optional(.x) ??
  self.x` through local generic `required<T>`/`optional<T>`), which retires
  the #186 `Self.`/`makeUniqueName` items above. The local `<T>` made a
  generic struct whose own parameter is `T` fail in the expansion
  ("generic parameter 'T' shadows generic parameter from outer scope", an
  error in Swift 6 mode); a parameter named `Value` compiled, and the
  hand-written master-shape extension compiled, so it was a regression.
  **Any generated generic helper needs a generic-struct probe with the
  same parameter name.** Probes that passed: default declared before a
  required property, properties named `required`/`optional`/`T`/`c`/
  `decoder`, nesting in a generic outer, two-deep nesting declared in an
  extension. Known residuals: `stampTimestamps` still spells `Date`
  (enclosing type with its own `Date` fails in the expansion; reproduced);
  `lazy var` never worked (key-path errors, pre-existing).
- **Probe loop that worked on #279:** `Tests/CumulusDataTests/ZZScratchProbe.swift`
  in the worktree, `swift build --build-tests` (about 10 s incremental),
  grep `error` and `cut -c1-260` (the failing swift-frontend command line
  is one enormous line), then `rm` and `git status`. One expected-fail
  shape per build, or errors mix.

**Why:** the first three are places where a green macro suite says less
than it appears to. **How to apply:** on any CumulusDataMacros PR, read
the CumulusDataTests fixtures as the primary evidence and the expansion
pins as layout checks; rerun `swift test --filter CumulusDataMacrosTests`
(under 1 s once built).

Related: [[cumulus-review-workflow]], [[cumulus-parser-diagnostic-wording]].

## #377 (#376, ADR 0062 readonlyFields, 2026-12-12): one Blocking

The design: `Model` loses its `[]` default, `@Model` emits the member when
the body has none, so an extension declaration collides. **A macro-emitted
member only catches what Swift's redeclaration rule catches.** Shapes that
still compiled silently, all reproduced:

- `extension Post { var readonlyFields: [PartialKeyPath<Post>] { … } }`:
  instance and static members of one name coexist. Blocking (the ADR said
  "of any type"). Proven remedy: an `@available(*, unavailable)` instance
  twin in the emitted extension makes it a redeclaration.
- `protocol Notifiable: Model {}` with an extension default: the emitted
  concrete member wins the witness. On master the refined default won, so
  this shape went from working to silently off (standalone run proved both).
- A misspelt name (`readOnlyFields`), and another-module extension (recorded).
- Fail closed, fine: `#if`-wrapped or tuple-pattern declaration (redeclaration
  error located in the macro expansion), `private`, a shadowing
  `PartialKeyPath`, `static let` (Swift 6 concurrency error).

**Recipe:** for "every form is an error" claims, do not use ZZScratchProbe;
replicate `CompileFailTests.typecheckArguments` in a zsh script
(`-I .build/debug -I …/Modules`, every modulemap as `-Xcc
-fmodule-map-file=`, `-load-plugin-executable
.build/debug/CumulusDataMacros#CumulusDataMacros`, `-warnings-as-errors`)
and typecheck one-shape files from the scratchpad, about 3 s each, 20
shapes in one loop, worktree untouched. Always cross the listed bad forms
with "in an extension" and "via a protocol extension".

Boot traps are `preconditionFailure`, so a release build stops with no
message (ADR 0021); when an AC says "with a message", grade met in debug
and say the typed `db prepare` error is unreachable for registered models,
because `configure` traps in the `models` setter first.

**#377 round 2 (8ec73f1): clean.** The unavailable instance twin
(`var readonlyFields: Never`) was adopted; 17 re-probes passed (public,
nested, declared-in-body, `: Model` written by hand, Equatable/Hashable
synthesis, generic `M.readonlyFields`). `p.readonlyFields` still reports
"static member cannot be used on instance", not the twin's message, so the
`unavailable` text is never shown in practice. Before re-probing after a
fix commit, confirm the plugin binary is the new one (`strings
.build/debug/CumulusDataMacros | grep` a string the fix added) rather than
trusting mtimes.
