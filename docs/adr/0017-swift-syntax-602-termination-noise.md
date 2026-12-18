# 0017 — swift-syntax stays at 602.0.0: the plugin's "Internal Error … Corrupted JSON" line is known, harmless noise

**Status:** accepted · 2026-10-05 · extends 0013 §1 (does not supersede it)

ADR 0013 §1 pinned swift-syntax to an exact release so SwiftPM serves its
prebuilt swift-syntax instead of compiling it from source, and measured the
from-source cost as the case to avoid. This record keeps that pin at
602.0.0, explains the one line of noise it produces, records why the obvious
fix was declined, and says how to tell whether a prebuilt is actually in
use. Issue #149.

## The symptom

A clean `swift build` in `swift:6.2-noble` (Swift 6.2.4) can print, among
the compile jobs of a module that expands `@Model`:

    Internal Error: dataCorrupted(Swift.DecodingError.Context(codingPath: [], debugDescription: "Corrupted JSON", underlyingError: Optional(unexpected end of file)))

The build exits 0 and prints `Build complete!`. First seen 2026-10-05 in
#148's Linux proof; it reproduces on trees that predate #148. It has not
been seen in a real macOS build, though the plugin-level fault is identical
there.

## Root cause

- **Emitter:** the `CumulusDataMacros` plugin executable
  (`CumulusDataMacros-tool`), from swift-syntax's
  `CompilerPluginMessageHandler.handleNextMessage()`: `fputs("Internal
  Error: \(error)")`, then `exit(1)`. Not SwiftPM, not swift-driver, not
  `CumulusTemplatePlugin`.
- **Trigger:** swift-frontend's teardown. Since swiftlang/swift
  `f735928597` ("[Macros] Send termination signal to macro plugin",
  cherry-picked to `release/6.2`, so 6.2.3+, and on 6.4)
  `~LoadedExecutablePlugin` calls `sendMessage("")` — an 8-byte header of
  zero — then closes the pipes, sends `SIGTERM` and waits up to 1 s.
- **Skew:** swift-syntax 602.0.0 passes the zero-length frame to its JSON
  scanner, which fails with "unexpected end of file" (plain EOF is handled
  cleanly). The plugin side was fixed in swiftlang/swift-syntax#3164
  (`7cee8ba40d`, `if count == 0 { return nil }`), first shipped in
  **603.0.0**. There is no 602.0.x patch release.
- **Intermittent** because the line prints only if the plugin reads the
  frame before `SIGTERM` arrives; a busy parallel clean build lets it win.

Deterministic repro, no compiler needed (both platforms, 602.0.0):

    head -c 8 /dev/zero | <bin>/CumulusDataMacros-tool   # Internal Error …, exit 1
    <bin>/CumulusDataMacros-tool </dev/null              # silent, exit 0

## The outputs are unaffected

The frame arrives only after every `expandAttachedMacro` reply (captured
plugin stdin: 12 of 12 sessions end `getCapability`, expansions…, then
`00 00 00 00 00 00 00 00`). `Note.swift.o` and `CumulusFixtures.swiftmodule`
are byte-identical (sha256) between a replay that printed the line and one
that did not. swift-frontend never checks the plugin's exit status, and
nothing truncated is left for an incremental build to read. A clean
`swift:6.2-noble` build of 5be34cb printed the line 4 times and exited 0;
`swift test` in the same container passed every non-Mongo suite.

## Options and their costs (measured 2026-10-05)

Same Docker VM, `swift build -v`, native container filesystem, single
back-to-back runs; macOS from ADR 0013 §1's spike.

| Option | Line | Clean build, `swift:6.2-noble` | macOS 6.4 |
|---|---|---|---|
| **Keep 602.0.0 (chosen)** | printed on busy clean Linux builds | 3 m 47 s (prebuilt; SwiftPM "226 s") | prebuilt |
| Bump to 603.0.1 | gone | 4 m 15 s (**from source**; SwiftPM "254 s"; 269 swift-syntax compile jobs) — ≈ **+28 s, +12 %** | **from source** (no prebuilt for `swiftlang-6.4.0.34.1`), ≈ +16 s per 0013 §1 |
| Bump to 603.0.2 | gone | from source, same cost | prebuilt |
| Filter the line | hidden | — | — |

On 2026-10-05 swift.org publishes no prebuilt swift-syntax 603.0.0 or
603.0.1 for either toolchain, and no 603.x at all for `swift-6.2.4-RELEASE`
(only 601.0.1 and 602.0.0 have `…/<v>/swift-6.2.4-RELEASE-manifest.json`).
603.0.2 is prebuilt for `swiftlang-6.4.0.34.1` (macOS) only. Linux is where
the line shows and where the deploy image (#119) builds, so every bump
trades a permanent clean-build cost in the deploy image for a cosmetic line.
Filtering is forbidden by CLAUDE.md ("never `-suppress-warnings`", and the
issue's own "must not be filtered or suppressed").

## Decision

- The pin stays `exact: "602.0.0"`. The comment at the pin names the line,
  says it is harmless, and names the revisit trigger.
- **Revisit trigger:** a swift-syntax release ≥ 603.0.0 with a prebuilt for
  the toolchain the deploy image uses (today `swift-6.2.4-RELEASE` in
  `swift:6.2-noble`), or a move of that image to a toolchain that has one.
  Either is its own issue; the second also touches CLAUDE.md's probe line
  and the generated `ci.yml`.
- Where the repo documents Linux/container builds or deployment, a
  one-sentence note points readers who see the line here.

## How to verify a prebuilt is actually used

`.build/prebuilts/swift-syntax/<version>/` **exists whether or not a
prebuilt was found**: SwiftPM 6.4 leaves it empty, and SwiftPM 6.2.4 writes
a placeholder `swift-<toolchain>-manifest.json` whose content is
`{"libraries":[],"version":1}`. Its presence proves nothing. Evidence that
a prebuilt is in use:

- the bundle is populated: `.build/prebuilts/swift-syntax/<version>/
  <toolchain>-MacroSupport*/` with `Modules/` and `lib/` and **no** `.o`
  files inside (on macOS the downloaded `.zip` and its `.json` manifest
  are cached under `~/Library/Caches/org.swift.swiftpm/prebuilts/
  swift-syntax/<version>/`; the extracted tree is always under
  `.build/prebuilts`); and
- `swift build -v` shows no compile jobs referencing
  `checkouts/swift-syntax/Sources` (the `_SwiftSyntaxCShims` C target may
  still appear — a handful of jobs, not hundreds), and no
  `SwiftSyntax.o`/`SwiftParser.o` in the products directory
  (`.build/out/Products/Debug/` on 6.4's swiftbuild layout) or
  `SwiftSyntax*.build` directories with `.o` files under
  `.build/<triple>/debug/`.

Before trusting a CDN probe, use the file names SwiftPM uses: macOS 6.4
`https://download.swift.org/prebuilts/swift-syntax/<v>/swiftlang-6.4.0.34.1-macosx27.0.json`;
Linux 6.2.4 `…/<v>/swift-6.2.4-RELEASE-manifest.json`. A 200 is a prebuilt;
a redirect to `swift.org/404.html` is not.

## Rejected

Bumping to 603.0.1 or 603.0.2 (table above). Moving the Linux toolchain
now (a #119-sized change for a log line). Any `grep -v`, `2>/dev/null`, or
wrapper around build output.

## Amendment — 2026-12-18: the Linux image moves to `swift:6.4-noble` (#593)

Observations only; the decision above is unchanged until its own revisit
issue says otherwise.

- **The line.** Two clean builds of cumulus in `swift:6.4-noble`
  (`swift-6.4.4-RELEASE`, aarch64, `bin/linux-check --clean`) printed it
  zero times: one OOM-killed at `-j 4`, one complete at `-j 2`. The cause
  is still present: `head -c 8 /dev/zero | .build/debug/CumulusDataMacros`
  prints `Internal Error: DecodingError.dataCorrupted … Corrupted JSON …
  unexpected end of file` and exits 1 (the wording of the error changed;
  plain EOF still exits 0), and 6.4 keeps the termination message. So the
  line can still appear on a busy clean build; it stays harmless for the
  reasons above.
- **Layout.** SwiftPM 6.4 on Linux builds with swiftbuild (`.build/debug`
  → `out/Products/Debug-linux-aarch64`, plugin `CumulusDataMacros`, module
  maps under `out/Intermediates.noindex/GeneratedModuleMaps-linux-aarch64`),
  not the native build system 6.2.4 used. `CompileFailTests` reads that
  layout and was adjusted in #593.
- **The prebuilt.** No prebuilt swift-syntax 602.0.0 was used for
  `swift-6.4.4-RELEASE` on Linux: `.build/prebuilts/swift-syntax/602.0.0/`
  is empty and swift-syntax compiled from source (it was the module being
  linked when the `-j 4` build was OOM-killed). The owner's macOS `swiftlang-6.4.4.3.6`
  build shows the same (empty bundle directory, a `swift-syntax.build`
  intermediates tree). The "keep 602.0.0 so the
  deploy image gets a prebuilt" half of the cost table therefore no longer
  holds on Linux; whether a 603.x bump now costs nothing there is the
  revisit trigger's question and belongs to its own issue.
