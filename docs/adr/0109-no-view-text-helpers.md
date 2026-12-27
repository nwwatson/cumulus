# 0109 — No view helpers for paragraphs, plurals or dates

**Status:** accepted · 2026-12-26 (owner)

Issue #667, item 6. It serves M6: the Getting Started guide has to show a
post's body, a comment count and a date.

## The need

In the Getting Started dry run, the scaffold's show page printed a body of
several paragraphs as one line. Rails has `simple_format`, `pluralize` and
`time_ago_in_words` / `to_fs` for these. Cumulus has none of them.

## The app developer's code

```html
<!-- A body with line breaks: CSS keeps them, and the text stays escaped. -->
<div style="white-space: pre-line">{ post.body }</div>

<!-- A count. -->
<p>{ comments.count } { comments.count == 1 ? "comment" : "comments" }</p>

<!-- A date. -->
<p>{ post.createdAt.formatted(date: .long, time: .omitted) }</p>
```

## Decision

1. **No helpers.** Each case is one line of CSS, Swift or Foundation that
   an app developer can read without looking anything up, and none of them
   needs the framework to be safe or correct.
2. **The scaffold keeps line breaks.** A `text` field in the generated item
   component carries `style="white-space: pre-line"`. An inline style works
   whether or not the app builds with Tailwind; an app that uses Tailwind can
   write `class="whitespace-pre-line"` instead.
3. **The docs show all three**, in the conventions skill now and in the
   guides when they are written.

## Rejected

- **`simpleFormat(_:)`** returning `SafeHTML`: it would be the framework's
  first function that turns user text into markup in a template, to do what
  one CSS property does with the text still escaped.
- **`pluralize(_:count:)`**: `Inflector` has English's regular rules only
  (ADR 0033), so it would be wrong for "person", and it would invite the
  i18n this project does not do.
- **A date helper**: Foundation's `formatted` already takes the style, the
  locale and the time zone.

## Consequences

- `formatted(date:time:)` uses the server's locale and time zone. In a
  container that is usually UTC. An app that needs a fixed result passes a
  `Date.FormatStyle` with its own.
- An app that repeats one of these writes its own `extension`, which is app
  code.
