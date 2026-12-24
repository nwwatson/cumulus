# 0093 — The sanitizer keeps `s` and `u` in rich text

**Status:** accepted · 2026-12-23 · extends 0031 (the HTML sanitizer);
serves #255, M5

## The need

Lexxy 1.0.4, the body editor of prose-swift (#255), has Strikethrough and
Underline buttons, which write `<s>` and `<u>`. ADR 0031's list has
neither, so a save removes both: the writer sees the formatting until the
page reloads.

It also loses text that was already formatted. The list keeps `<del>`,
which is what the REST API's Markdown writes for `~~text~~`. Lexxy reads a
`<del>` as strikethrough and writes it back as `<s>`. The first save of
such a post from the editor, even one that changed only the title, would
turn struck-out text into plain text.

## Decision (owner, 2026-12-23)

The rich-text policy keeps `s` and `u`, with the global attributes
(`class`, `title`, `lang`) and no others. App code does not change: every
`HTMLSanitizer(…)` value gets them.

`HTMLSanitizer.comment` does not: a visitor's Markdown writes `<del>`, and
ADR 0065's list stays as Prose has it.

Rails analogue: adding to `ActionText::ContentHelper.allowed_tags`. Prose
does not do it, so production Prose strips both. This is wider than Prose
on purpose, as tables are (ADR 0075 decision 8).

## Security

Neither element loads anything, takes a URL, or changes how a browser's
tokenizer reads what follows. Both are formatting elements to the HTML
parser, as `b`, `i`, `small` and `tt` already are, so they add no nesting
case the list did not have.

## Rejected

- **Hide the two buttons.** Existing `<del>` text would still be lost.
- **Rewrite `<s>` to `<del>` when a post is saved.** It works around the
  list in app code, and does nothing for underline.

## Consequences

- An app that already uses `HTMLSanitizer()` starts keeping `<s>` and `<u>`
  in what it cleans from now on. Stored HTML does not change.
- The audit tests record both as additions over Prose's list.
