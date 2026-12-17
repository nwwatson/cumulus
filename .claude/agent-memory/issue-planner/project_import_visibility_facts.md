---
name: import-visibility-facts
description: Swift 6.4's "conformance … was not imported by this file" warning on stored properties typed through a typealias (ObjectID), why -warnings-as-errors never fails on it, the scoped re-export that fixes it, and the planner-cannot-write-to-a-sibling-worktree hook (#362)
metadata:
  type: project
---

Facts probed for #362 (2026-12-10, Swift 6.4.2 macOS + 6.2.4 noble).

- **The diagnostic.** A stored property whose type needs a conformance that
  a non-imported module declares *in an extension* warns on 6.4: "cannot use
  conformance of 'ObjectId' to 'Hashable' in a property declaration member
  of a type not marked '@_implementationOnly'; 'BSON' was not imported by
  this file". Any file importing only CumulusData with `[ObjectID: X]` or
  `Set<ObjectID>` as a stored property gets it (template props are stored
  properties). Locals and function results do not. 6.2.4 has no such
  diagnostic. A conformance on the struct declaration itself does not warn,
  so a stand-in needs `extension T: Hashable`.
- **`-warnings-as-errors` does not raise it** (exit 0, still printed as
  `warning:`). `treatAllWarnings(as: .error)` therefore never failed on it;
  the repo's gate passed with it for a day. **Why it matters:** "the build
  passes" is not proof a warning is gone. **How to apply:** a no-warning pin
  must read swiftc's stderr (`!stderr.contains("warning:")`), and evidence
  that a real build emits a warning is in the `.dia` files:
  `strings .build/out/Intermediates.noindex/cumulus.build/Debug/<Target>.build/Objects-normal/arm64/<file>.dia | grep …`.
- **Fix shape that works on both toolchains:** `@_exported import struct
  MongoKitten.ObjectId` in the module that owns the typealias. A scoped
  re-export through a module that itself `@_exported import`s the declaring
  module counts as importing the declaring module; only the one name
  becomes visible (`Document`, `Primitive` still "cannot find type").
  swift-format's OrderedImports accepts it directly under `import
  MongoKitten`. `import BSON` / `import struct BSON.ObjectId` in the using
  file also silence it, but BSON is a separate package cumulus does not
  declare.
- `DriverBoundaryTests` has two pins any import/re-export plan meets: no
  driver `import` outside `Sources/CumulusData` and `Sources/CumulusQueue`
  (scans all of `Sources`, the app template included), and zero `@_exported`
  under `Sources`. ADR 0015 says a new hit needs a record extending 0013
  §12.
- `CompileFailTests.expectCompiles` checks exit status only.
- Compiler source for a diagnostic's intent: fetch
  `raw.githubusercontent.com/swiftlang/swift/main/include/swift/AST/DiagnosticsSema.def`
  and `lib/Sema/ResilienceDiagnostics.cpp` (public, unauthenticated).
- Timings: copying a sibling worktree's `.build` with `cp -cR` into a
  scratch `git archive` copy does not save the rebuild (paths differ; full
  `swift build --build-tests` took 340 s). Cold `swift build --target
  CumulusData` in `swift:6.2-noble` took 148 s.
- **Process:** when the orchestrator names a sibling worktree as the place
  to write the plan, the Write hook refuses ("belongs to a different
  worktree"). Do not route around it with a shell write. Put the plan in
  the scratchpad and hand back its full path and the reason. Reads and
  probes of the sibling worktree are fine.

Related: [[swiftc-probe-method]], [[public-type-naming-facts]],
[[reprobe-issue-claims]], [[policy-scan-tests]].

## Second scoped re-export: `Attachment` (#537, ADR 0086, 2026-12-16)

Probed on Swift 6.4.4 (macOS) with a scratch module holding only
`@_exported import struct CumulusCore.Attachment`. Re-check before citing.

- A scoped re-export outranks a whole-module import: beside `import
  Testing`, bare `Attachment` resolves to CumulusCore's type, with no
  ambiguity error. Two whole-module imports are ambiguous (see
  [[cumulus-attachment-storage-facts]]). A file that meant Testing's type
  by the bare name changes meaning silently.
- The qualifier works without importing the module (`CumulusCore.Attachment`),
  and no other CumulusCore name comes through.
- A new `@_exported` line always moves the exact-list pin in
  `DriverBoundaryTests` ("the only re-export…"), and a new compiled golden
  moves `expectedMirroredCount` in `CompiledGoldenTests`.
- `Attachment` has no public memberwise initializer. A test outside
  CumulusCore builds one by JSON decoding (key is 32 lowercase hex).
- Cheap probe recipe: `swiftc -emit-module` a one-line shim module against
  the worktree's `.build/out/Products/Debug`, then `-typecheck` consumers
  with `-I` the shim. Seconds, no package rebuild. Swift Testing needs
  `-F $(xcrun --show-sdk-platform-path)/Developer/Library/Frameworks`; its
  macros do not load that way, so check names only.
