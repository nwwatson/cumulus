---
name: cumulus-ai-chat-port-probes
description: Review of prose-swift PR #72 (cumulus #466, AI chat over Anthropic Messages streaming, ADR 0074/0071) — what was checked, what held, and the probes worth repeating for #467 (AI featured images)
metadata:
  type: project
---

prose-swift PR #72 (cumulus #466, per-post AI chat) reviewed 2026-12-17 at
head f8eb581: code clean, the only Blocking items were process ones (the
real-key manual check and ping measurement unrecorded, Linux rerun pending).

**Why:** #467 (AI featured images) builds on the same client, stub and
panel, so the same probes apply.

**How to apply:**

- **Follow escaped text to the DOM, not just the broadcast.** The chunk is
  escaped in `.append(id, text:)`, but `streaming_markdown_controller.js`
  then reads `textContent` and assigns `innerHTML = renderMarkdown(...)`.
  The fix only holds because `lib/markdown.js` calls `escapeHtml` first and
  the `chat` theme has `links: false`. Re-check both whenever that file or
  the theme changes; the Swift tests cannot see it.
- **Prompt verbatim check is mechanical.** A ten-line Python script that
  dedents each Ruby `<<~PROMPT` body (10 spaces, keep the final newline)
  and each Swift `"""` body (8 spaces; the blank line before the closing
  quotes is the trailing newline) proves equality for source and for the
  test's literals. First attempt mis-read the Swift trailing newline: the
  regex must stop at the closing-quote indent, not `\s+`.
- **AHC deadline does not bound the body** (`HTTPClient+execute.swift`
  cancels the deadline task once the head arrives). Checked in
  `.build/checkouts/async-http-client` 1.36.2; a 60 s `headTimeout` is safe
  for long answers. Re-check if the pin moves.
- **`req.form` reads an empty field as nil**, so an "override wins even
  when empty" rule in a service is unreachable from the controller. Here it
  made a cleared subtitle fall back to the stored one (disclosed in the PR
  body, pinned by a test). Look for the same gap wherever a port has a
  "sent but empty" rule.
- **Nested-form trap for drawer forms.** A `<form>` added to the editor
  drawer is only valid because the drawer slot renders outside
  `#post_form` (`layouts/admin_editor.html`). Check that again for any new
  drawer form.
- **Unverified by any gate:** the streaming path in a Linux *release*
  build. `bin/demo-m1` builds release but has no key, and the Linux test
  run is debug. Only a manual run in the container covers it.
- **ADR 0074 decision 6 names `customMirror`**; the port implements
  `description` and `debugDescription` only. Harmless while every
  construction site redacts first, but it is an ADR item to look for.
- Shared cumulus checkout had moved (f5a75c1 at gate time, d8d6e1f at
  review), so a targeted `swift test --filter` rebuilds everything; budget
  ten minutes. See [[cumulus-review-workflow]].
