---
name: cumulus-attachment-reexport-probes
description: Reviewing a scoped `@_exported import struct` re-export from CumulusData (PR #541 / issue #537, ADR 0086 `Attachment`) — read-only swiftc recipe, the all-names probe for "no other name visible", and the silent-shadow consequence the ADR must record before merge
metadata:
  type: project
---

PR #541 (#537, ADR 0086, 2026-12-16): no Blocking. CumulusData gains
`@_exported import struct CumulusCore.Attachment` beside ADR 0060's
`ObjectId`, so a template header can name `Attachment`.

**Recipe (seconds, no gate, no Sources edit):** a bash wrapper in the
scratchpad that reproduces `CompileFailTests.typecheckArguments` (`-I
.build/debug`, `-I .build/debug/Modules`, every module map) and runs
`swiftc -typecheck` on scratch files. For Swift Testing add `-F
$(xcrun --show-sdk-platform-path)/Developer/Library/Frameworks -I
…/Developer/usr/lib -plugin-path <toolchain>/lib/swift/host/plugins/testing`
(in zsh pass the flags with `${=X}`); with the plugin path `@Test` expands.

**"No other name becomes visible" probe:** grep every `^public
(struct|class|enum|actor|protocol|typealias)` name in the source module,
alias each in one file that imports the *template* import set (Foundation,
CumulusData, CumulusView — the repo fixture imports only CumulusData), and
`comm` the `cannot find type` set against the list. 64 names, 63 not found.

**The finding that recurs with scoped re-exports** (see
[[cumulus-type-name-pin-probes]]): the scoped name silently beats any other
module's whole-module import. Beside `import Testing`, `Attachment.record`
fails as "type 'Attachment' has no member 'record'"; generated app tests
import both modules. The PR body said so, the ADR did not.

**Why:** an ADR cannot be edited after acceptance-and-merge, so an omitted
consequence is only fixable in the PR that adds the ADR.

**How to apply:** for every new re-export, probe the bare name beside
Testing and beside a scratch `-emit-module` library declaring the same name,
and check the new ADR's collisions paragraph states the result. Grade it
Should Fix, not a nit, while the ADR is still unmerged. Linux leg was not
run for #541 (sibling-target source, unlike `ObjectId`'s package source).

Related: [[cumulus-doc-contract-review]], [[golden-review-verification]].
