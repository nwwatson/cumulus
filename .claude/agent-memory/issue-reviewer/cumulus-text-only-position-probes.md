---
name: cumulus-text-only-position-probes
description: PR #276 (#274, ADR 0038 buffer.escaped / SafeHTML refused in textarea, title, attribute values) review — no Blocking; the cheap probe loop with the built template compiler, the overload shape list, and the prose-swift static corroboration
metadata:
  type: project
---

PR #276 (#274, ADR 0038) reviewed 2026-12-08: no Blocking. `MarkupContext`
gained an `.escaped` verdict; HTML codegen emits `buffer.escaped(expr)` for it
and for compiler-quoted values; `HTMLBuffer.escaped` has unavailable
`SafeHTML`/`SafeHTML?` overloads.

**Why it was clean:** the new rule in `combine` fires only when every path
emission is plain or escaped, and those sets were all `plain` on master, so no
refusal is weakened (same argument as the css verdict in
[[cumulus-style-css-probes]]). `uniformEmission` never returns `.escaped`, so
XML/RSS cannot reach it; `.txt` has no verdict. `escaped` has no raw overload
at all, so anything that compiles is escaped — the overload question is only
"does every SafeHTML shape refuse", not "can one slip through raw".

**How to apply on the next verdict/emission PR:**

- No scratch test needed for codegen probes: `.build/debug/cumulus-template-compiler
  <in.html> <out.swift> <view-path>` is built by `bin/check` (confirm with
  `strings | grep` that it is fresh), and `grep -o 'buffer\.\(text\|escaped\|css\)('`
  on the output shows the emission per interpolation. A bash function over
  ~30 one-line templates runs in seconds. Shapes worth keeping: `<textarea/>`,
  `<title/>`, `<svg><title>`, `<math><mi><title>`, `<noscript><textarea>`,
  one-armed `@if` opening a quote or a `<textarea>`, single-quoted value,
  `</title >`, same template as `.xml`/`.rss`/`.txt`.
- `<TEXTAREA>{ x }</TEXTAREA>` emits `buffer.text(x)` inside a
  `TEXTAREA(children: Slot …)` component call — loud at swiftc (no such type),
  not a hole.
- Overload loop from [[cumulus-style-css-probes]] with shapes: `h`, `o`,
  IUO, `nil`, ternaries, `o ?? h`, `{ h }()`, `try? h`, `arr.first`,
  `.init(trusted:)` all hit the unavailable message; `SafeHTML??` and
  `as Any` fail with a conversion error instead; `[SafeHTML]` and a
  CustomStringConvertible wrapper compile and are escaped.
- An AC citing a prose-swift test cannot be re-run cheaply (disk); corroborate
  statically by compiling `prose-swift/app/views` with the branch's compiler
  and listing the `buffer.escaped(` expressions (166 on 3bed45b; the only
  SafeHTML-derived one is `post.bodyHTML.value`). A same-named String prop
  (`path` vs `AdminIcon.path: SafeHTML`) is a false alarm — check the header.
- Recurring Should Fix: a doc comment elsewhere in the edited file still
  states the old invariant (`text(_: SafeHTML)` said "one spelling for every
  `{ expr }`"). Grep the edited files for the sentence the change falsifies.
- zsh: unquoted `--include=*.swift` aborts the whole command line (no
  matches found) and hides every later result; quote it.

Related: [[cumulus-markup-context-probes]], [[cumulus-codegen-probes]],
[[golden-review-verification]].
