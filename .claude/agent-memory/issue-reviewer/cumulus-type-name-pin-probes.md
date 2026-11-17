---
name: cumulus-type-name-pin-probes
description: Reviewing name-clash pins (PR #192 / issue #190, PublicTypeNameTests, ADR 0024) — scoped @_exported imports make a clashing name resolve silently instead of "ambiguous", the scratch-module probe that shows it without mutating Sources, and the scanner shapes swift-format lint lets through
metadata:
  type: project
---

PR #192 (issue #190, 2026-11-17) pins ADR 0023 Decision 4 with a generated
must-compile probe: every scanned public type name as `private typealias
_ProbeX = X` beside the three Cumulus modules, Foundation and Vapor.

**The recurring trap: "it typechecks" is not "no clash".** A name that
Vapor (or a module it re-exports) brings in with a *scoped* `@_exported
import struct|class|enum|protocol M.Name` shadows a same-named type from any
whole-module import. The probe then resolves the name to the other module's
type, exit 0, no diagnostic. Round 1 found 24 such names: `URL` (WebSocketKit
exports `Foundation.URL`), `DataProtocol`, `ByteBuffer`, `HTTPMethod`,
`HTTPHeaders`, `HTTPVersion`, `HTTPResponseStatus`, `Channel`, `EventLoop*`,
`System`, `TLSConfiguration`, `HTTPClient`… (`Lock` goes red only by its
deprecation warning). Enumerate with `grep -rnE "@_exported\s+import\s+
(struct|class|enum|protocol)" .build/checkouts/*/Sources`. MongoKitten has
four of its own (`ConnectionSettings`, `MongoCluster`, …).

**Why:** implementer mutants used `IndexPath` and `PlaintextRenderer`, both
whole-module names, so the mutant evidence in the PR body could not see it.

**How to apply:** for any "names do not clash" pin, ask for the
shadow-immune direction as well — a file importing only the foreign modules
must report `cannot find type 'X' in scope` for every name (that is what the
#190 audit itself did, and it is correct). Probe without touching Sources
(in-place mutants are classifier-denied): build a scratch module in the
scratchpad with `swiftc -emit-module -module-name ScratchTwo` using the
`-I`/`-Xcc -fmodule-map-file` set from `CompileFailTests.typecheckArguments`
(reproduce it in a bash script — zsh does not word-split name lists), declare
the candidate names in it beside `import Foundation; import Vapor`, then
typecheck a pin-shaped file with `-I <scratch>`. Seconds per run, no rebuild.

**Scanner shapes `swift format lint --strict` accepts and the column-0 regex
misses:** `final public class X` (modifier before the access level — no
modifier-order rule in swift-format), `public`⏎`struct X`, a declaration
indented inside `#if`. Over-reports (red on legal code): `@_spi(X) public
struct`. Independent count on 2026-11-17: 48 names, none of those shapes in
the three targets, `package` types correctly excluded.

**Cheap Linux leg:** the Foundation-only audit needs no build — mount a
probe file read-only into `swift:6.2-noble` and count `cannot find type`
(each error prints twice; 96 lines = 48 names). The Vapor leg on Linux needs
a container build (~12 min) and was taken on the implementer's word.

Related: [[cumulus-source-scan-policy-probes]], [[cumulus-doc-contract-review]],
[[cumulus-query-builder-probes]].

**Round 2 (commit 5ed3d1b, clean, 2026-11-17):** fixed with a second
generated file importing only Foundation + Vapor that must report `cannot
find type` for exactly the scanned set (controls `Data`, `Request`,
`ByteBuffer` must resolve), plus the same direction for MongoKitten.
Fastest faithful re-check: a temporary `Tests/CumulusDataTests/
ZZScratchProbe.swift` that calls the suite's own static helpers
(`typecheckProbe(imports:names:)`, `names(in:matching:)`,
`declaredTypeName(in:)`) with mutant names appended and prints the set
differences — one incremental test build, no Sources edit; delete it and
confirm `git status`. Facts learned: a missing module gives zero cannot-find
errors, so set equality cannot pass vacuously; stdlib names (`Result`,
`Duration`, `Task`) also resolve, so the pin is stricter than ADR 0023's
wording (nit, not a fault); a type named like a module (`Vapor`) reports
cannot-find and stays green. Residual scanner nits, not worth another
round: `public class override func` / `public class init` capture a
keyword at column 0; `public @MainActor final class` and `distributed
actor` are missed and unlisted. Recurring process miss: the PR body still
described round 1's pin after the fix commit — check it every round.
