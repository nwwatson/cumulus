---
name: cumulus-build-plugin-facts
description: Toolchain facts verified by experiment while planning the template build plugin (#10) — the #fileID conflict warning's real behaviour, what SwiftPM build-tool plugins can and cannot do, and how incrementality/add/delete/failure actually behave — for any plan touching Plugins/, the compiler tool, CumulusFixtures, cumulus new (#12) or cumulus dev (#13)
metadata:
  type: project
---

Verified 2026-09-17 on Swift 6.4 / Xcode (macOS), under both the default
`swiftbuild` build system and `--build-system native` (CI's Swift 6.2 uses
native). Re-verify on a new toolchain before citing as current.

**`#sourceLocation(file:)` / `#fileID` collision (swiftc):**
- Two pragmas whose paths share a last component (`posts/show.html`,
  `users/show.html`) warn `'#sourceLocation' directive produces '#fileID'
  string of 'App/show.html', which conflicts with …` — **unconditionally
  under `-c`** (batch and WMO; no `#fileID`/force-unwrap needed), **once
  per pragma** (an interpolation-heavy view warns dozens of times), silent
  under `-typecheck`, and in **no diagnostic group** (`-Wwarning`/`-Werror
  <group>` cannot touch it; only `-suppress-warnings` for everything).
- Consequence: the pragma string must have a unique last component and so
  cannot be a real path in a Rails-shaped app. The #10 plan chose
  `PragmaFileName` = view path with `/` → `.` (`posts.show.html`), and kept
  the real absolute path for the compiler's own diagnostics (they do not go
  through the pragma). A test must use `swiftc -c` to catch a regression.

**SwiftPM build-tool plugins (tools-version 6.1):**
- A plugin may import only `PackagePlugin` and Foundation — it cannot link
  `CumulusTemplates`, so any rule the plugin needs (views root, output
  naming) is duplicated in the plugin, and the compiler is reached only via
  a tool executable (`context.tool(named:).url`). Use the URL overloads
  (`pluginWorkDirectoryURL`, `File.url`, `buildCommand(executable: URL …)`);
  the `Path` ones are deprecated at 6.0.
- `.html` files inside the target directory arrive via
  `SourceModuleTarget.sourceFiles(withSuffix: ".html")` with no "unhandled
  files" warning once the plugin is attached. Files outside the target
  directory are invisible to the plugin — an app's `views/` must sit under
  the App target's `path:`.
- Observed with `inputFiles: [template]`, `outputFiles: [generated]`: no-op
  rebuild runs zero template commands; one edit re-runs exactly one command
  and swift-driver recompiles the regenerated file plus files referencing
  its type; adding and deleting templates are picked up on the next `swift
  build` with no clean; stale generated files stay on disk but are never
  passed to swiftc (nothing to clean up).
- A tool exiting non-zero fails the build; its stderr appears as the
  **first line** of `swift build`'s output, so `file:line:col: error:` is
  parseable straight from the log. Whether a *successful* command's stderr
  (warnings) is echoed was not verified.
- macOS sandbox: build commands may write only under the plugin work
  directory. `-v` output wording differs between the two build systems
  (`Compiling template …` display names show under `swiftbuild`; native
  shows `-primary-file` lines instead), so "count tool runs" scripts are
  build-system specific.

**Plugin output naming (verified 2026-11-04, Swift 6.4, both build systems, #170):**
- SwiftPM requires a **unique basename across every source of a module,
  plugin outputs included** (`show.swift.o` is derived from it):
  swiftbuild `error: filename "show.swift" used twice`, native `couldn't
  build …/show.swift.o because of multiple producers`. The #10 plan's
  "mirrors the directory shape, unique by construction" was wrong; the
  output file is named for the type (`Generated/<TypeName>.swift`, ADR
  0020 extends 0007). Dotted basenames (`a.show.swift`,
  `Layouts.Public.swift`) build fine on both systems.
- **Type-named outputs are only injective up to case on macOS.** APFS
  default (`/` and the data volume, incl. the scratchpad) is
  case-insensitive, so `NotesRSS` / `NotesRss` (distinct types) write one
  `NotesRss.swift` and swiftc reports a misleading `invalid redeclaration`
  (reviewer probe, #171). Any "collision-free iff the type name is" claim
  about on-disk names is false without "ignoring case". A plugin-side
  refusal of case-folded duplicate names is **probe-only**: a fixture
  carrying it fails the build it lives in, so the pin is the negative
  control (fixture target still builds) plus a scratchpad before/after
  build pasted into the PR body.
- A plugin-emitted **`main.swift` in an executable target** is top-level
  code under the **native** build system only (`'main' attribute cannot
  be used in a module that contains top-level code`); swiftbuild accepts
  it. Any scheme that can emit a lowercase `main.swift` breaks Linux
  builds of `cumulus new` apps — capitalised type names sidestep it.
- Under `--build-system native`, editing *only* the plugin source did not
  always regenerate outputs (the stale binary/outputs ran); use a fresh
  `--scratch-path` when probing plugin-naming changes on native.
- Scratch probe shape: ~40-line package (plugin + 5-line tool + target with
  nested `.html`), ~1 min per variant; sed the scheme between runs.

**Why:** PRD §6's "inner loop dies" risk was the reason #10 was sized
`complexity:high`; the experiment retired it, and these facts should not be
re-derived (or re-doubted) by #12/#13/#26 planners.

**How to apply:** Cite when planning anything that emits `#sourceLocation`,
touches `Plugins/`, adds a plugin-consuming target, or generates an app
`Package.swift`. The scratch experiment shape (plugin + tool + nested
`.html`) takes ~5 minutes to rebuild in the scratchpad if a new toolchain
needs re-verification. Related: [[cumulus-codegen-contract]],
[[cumulus-golden-harness-contract]].
