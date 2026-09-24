---
name: swiftc-probe-method
description: Verified recipe for probing swiftc diagnostics against real generated template code on both toolchains (macOS 6.4 + swift:6.2-noble), with the traps hit on 2026-09-24
metadata:
  type: project
---

Probe swiftc claims about generated templates with the real compiler and the
real `CumulusView` module, not a hand-written stand-in, and on both
toolchains before quoting wording in an ADR or plan.

**Why:** an ADR bullet that flattened a "collides only in shape X" probe
into "no collision" was blocking in review (#92); quoting a stand-in's
message or one toolchain's message invites the same. Both toolchains
have agreed byte-for-byte so far, but that is a checked fact each time,
not an assumption.

**How to apply (verified 2026-09-24):**
- macOS: `swift build --product cumulus-template-compiler` and
  `swift build --target CumulusView` are separate calls (`--product` and
  `--target` are mutually exclusive). Generate with
  `.build/debug/cumulus-template-compiler in.html out.swift probe/name.html`,
  then `swiftc -typecheck -I .build/debug out.swift models.swift` — the
  worktree's `.build/debug/CumulusView.swiftmodule/` is the newer per-module
  directory layout, and `-I .build/debug` finds it.
- Linux: `CumulusView` is dependency-free, so copying `Sources/CumulusView/*.swift`
  into the scratch dir and `swiftc -emit-module … -package-name cumulus`
  inside `swift:6.2-noble` is enough (seconds, no package build). Without
  `-package-name` the module build fails on `package` access.
- The macOS scratch filesystem is case-insensitive: probe files named
  `self.html` and `Self.html` overwrite each other. Use case-safe names
  (`kw-lower-self`, `kw-upper-self`) before shipping generated files to
  the container.
- Where a swiftc error lands depends on the emitted statement's pragma:
  `layout.children = Slot { … }` is emitted after `#sourceLocation()`, so
  errors on it report in the generated `.swift` file; a component-tag
  body sits inside the tag's pragma and reports on the template's line.
  Say "line", never a column.
- swiftc calls a stored `let X: String` an "instance method" in the
  `use of 'X' refers to instance method rather than struct 'X'` message —
  quote it verbatim, do not "fix" it.
- `Type` is not a keyword: its refusal is `type member must not be named
  'Type', since it would conflict with the 'foo.Type' expression`, not the
  `keyword '…' cannot be used as an identifier here` message. Group
  keyword-class claims by diagnostic, never by intuition.

- The CLI product names the pragma `posts.show.html`
  (`PragmaFileName.derive`), but `SourceLocationTests` uses the in-process
  `TemplateCompiler(source:path:)`, whose `pragmaFile` defaults to `path`
  (`posts/show.html`). A probe transcript and the test's `reportedAt:`
  prefix therefore differ in that one spelling — translate, don't copy.
- The test's stub `CumulusView` (copied from `SourceLocationTests`)
  reproduces the real module's swiftc messages byte-for-byte, module name
  included (`… struct 'Slot' in module 'CumulusView'`), so probing against
  the stub is enough when the pin will live in that suite (2026-09-24).
- Probe shapes must compile *clean* through the template compiler: a
  caller header with `children: Slot` that never writes `@children`
  raises the compiler's unused-slot warning. A component-body shape does
  not need `children: Slot` in the caller's header; leave it out.
- `bin/check` runs `swift test` on the local toolchain only — no
  container step — so the Linux half of any wording pin is always a
  manual `docker run … swift:6.2-noble` probe recorded in the PR body.

Related: [[probe-language-claims]], [[codegen-contract]].
