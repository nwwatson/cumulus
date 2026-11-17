---
name: public-type-naming-facts
description: ADR 0023's rule that public Cumulus type names must not reuse Foundation/Vapor names, the decisive "cannot find type" probe for a candidate name, the must-compile fixture shape that also catches a re-added alias, the two MongoKitten clashes (FieldPath, Group), and the whole-surface audit recipe from #190
metadata:
  type: project
---

ADR 0023 (accepted 2026-11-17, #139) renamed `Predicate<M>` → `Condition<M>`
and `SortOrder` → `SortDirection`, and sets a rule: a public top-level
Cumulus type must not reuse a top-level name from Foundation or Vapor.

**Why:** Swift has one flat type-lookup scope across imports; every app file
imports Foundation (directly or through Vapor's `@_exported import`), so a
shared name fails with `'X' is ambiguous for type lookup in this context`
and the diagnostic never mentions Cumulus.

**How to apply (all verified 2026-11-17, Swift 6.4.2 macOS + 6.2.4 noble):**
- Before a plan or ADR proposes a new public type name, probe it: a file
  importing `CumulusData`, `Foundation`, `Vapor` (and `Testing`, with
  `-F "$(xcrun --show-sdk-platform-path)/Developer/Library/Frameworks"`)
  that writes the candidate must fail with `cannot find type 'X' in scope`.
  Any other outcome means some module in the import closure owns the name.
  A grep of `.build/checkouts` is weaker (it cannot see the SDK).
- Linux Foundation (FoundationEssentials) declares `Predicate` and
  `SortOrder` too, so the clash is not Darwin-only.
- A must-compile fixture that also writes Foundation's own name unqualified
  (`_ order: SortOrder = .forward`, `Predicate<Int>?`) fails as soon as
  someone re-adds a deprecated alias for the old name. Mutant-verified.
- **MongoKitten clashes (audited 2026-11-17 for #190, 7.16.3, both
  toolchains):** exactly two public names are ambiguous in a file that also
  imports MongoKitten: `CumulusData.FieldPath` and `CumulusCore.Group`
  (MongoKitten's aggregate stage). #190's plan accepts both in a new
  extends-record rather than renaming; check `docs/adr/` for it before
  relying on that. The macro already emits `CumulusData.FieldPath`
  qualified, so `@Model` in a MongoKitten-importing file compiles. Keep
  `import MongoKitten` out of compile fixtures that hand-write a model.
- **Audit baseline (same date):** 48 public top-level types across the
  three modules, zero clashes with Foundation (macOS 6.4.2, Linux 6.2.4)
  or Vapor 4.122.1. Whole-surface probe: a file importing the modules with
  one `private typealias _ProbeX = X` per name (unbound generics and
  protocols are fine, warning-free under `-warnings-as-errors`); "cannot
  find type" = free, "ambiguous for type lookup" = clash (same wording on
  both toolchains). Always add controls (`Predicate` resolves, `Zzyzx`
  does not).
- **Enumerating the surface:** a column-0 regex over the sources matched
  the `dump-symbol-graph` oracle exactly (one path component + type kind).
  Do not use `DriverBoundaryTests.strippedLines` for it: it trims leading
  whitespace and promotes nested types to top level. Macros show up as
  `swift.macro` symbols and are not types.
- zsh does not word-split `$NAMES`; drive name loops from a bash script
  reading a file.
- `swift format lint` in `bin/check` walks `Tests/` recursively, so files
  under `Tests/CumulusDataTests/CompileFail/` must be format-clean (110
  columns) even though the target excludes them.
- Building a patched scratch copy of one module against the worktree's
  built dependencies (`swiftc -emit-module -parse-as-library`) needs
  `-package-name` equal to the root directory's name with non-identifier
  characters turned into `_` (worktree `issue-139-5959f8` →
  `issue_139_5959f8`; `cumulus` only in the main checkout or a container
  clone named so). Wrong name ⇒ `package` symbols of sibling modules are
  "not in scope". Put the scratch module's `-I` before `.build/debug`.
- A fresh worktree has no `.build`; a planner probe against real modules
  costs one `swift build` first.

Related: [[swiftc-probe-method]], [[probe-language-claims]],
[[reprobe-issue-claims]].
