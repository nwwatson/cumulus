---
name: cumulus-style-css-probes
description: PR #182 (#165, ADR 0021 SafeCSS inside <style>) review — clean; the overload-probe loop against the built CumulusView module, what the css verdict's path set really admits, and the gaps accepted
metadata:
  type: project
---

PR #182 (#165, ADR 0021) reviewed 2026-11-12: clean, no Blocking. `{ }` in
`<style>` emits `buffer.css`, which takes `SafeCSS`/`SafeCSS?`/numbers and
rewrites `</` to `<\/` (with a last-byte carry from the buffer).

**Why it was clean:** the css verdict is returned only for path sets that
were `plain` on master (css path + element text + `<noscript>` content), so
no refusal was weakened; rule 4 (xmp/iframe/…) only adds refusals. Every
mutant I walked (drop rewrite, drop carry, css→text, XML on `verdict`,
`othersAreText` always true, drop noscript allowance, drop rule 4) trips a
named test.

**How to apply on the next HTMLBuffer-overload PR:**

- Overload probes do not need a scratch test in the target. Write a 5-line
  file in the scratchpad and run
  `swiftc -typecheck -swift-version 6 -I $D -I $D/Modules probe.swift` with
  `D=$(cd .build/debug && pwd -P)`; CumulusView needs no module maps. Loop
  over call shapes in one bash `for`.
- Shapes that miss the `unavailable` message by construction (the planner
  knew; accepted, reported as Should Fix for docs only): `String?` gives
  "cannot convert … to 'SafeCSS?'", `Int?`/`Double?`/a raw-value enum give
  "no exact matches". `css(nil)` compiles.
- `{region path, element text}` is the same path set for HTML `<style>`,
  inline-SVG `<style>` and a one-armed `@if(x) <style> @end`. Any verdict
  that writes a trusted value raw on that set writes it raw into element
  text on the non-region reading. ADR 0021 accepts this for SVG; the
  one-armed-`@if` shape is the same set and is not named in the ADR. Report
  as an observation, never Blocking (maintainer ruled the SVG limit decided).
- Operating constraints still forbid writing the report file even when the
  orchestrator asks for `docs/reviews/pr-N.md`; return inline and say so.

Related: [[cumulus-markup-context-probes]], [[cumulus-view-runtime-probes]],
[[cumulus-codegen-probes]].
