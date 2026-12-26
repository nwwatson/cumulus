# 0096 — `String.parameterized` spells accented letters in ASCII

**Status:** proposed · 2026-12-26 · serves #254, M5

## The need

prose-swift fills a blank slug from the title, or the name, of a post, page,
category, tag or mailing list with `title.parameterized`. It dropped every
non-ASCII letter: "Café au lait" got the address `caf-au-lait`, where Prose
gives `cafe-au-lait`. The rule has to settle before the first deploy. After
it, a post saved again with a blank slug could move from a live address.

## Decision

```swift
"Café au lait".parameterized   // "cafe-au-lait"
"Straße".parameterized         // "strasse"
"snake_case".parameterized     // "snake-case"
```

The API does not change. `parameterized` now puts the string in composed form
(NFC) and replaces each letter found in a fixed table before it lowercases
and separates.

- **The table is Rails'.** The 195 default approximations of
  `I18n.transliterate`, which `String#parameterize` runs. German `ü` is `u`,
  not `ue`, as in Rails without a locale rule.
- **What Rails cannot spell stays a separator.** "日本語" gives `""`, and the
  app's presence rule then asks for a slug. Vietnamese letters with two marks
  are not in the table: "Tiếng Việt" gives `ti-ng-vi-t`, in Rails too.
- **`_` stays a separator, unlike Rails.** Rails keeps it (`snake_case`), and
  Prose's slug format, `[a-z0-9]+(?:-[a-z0-9]+)*`, then refuses the slug
  Prose itself made. Copying that would make such a title fail to save.

Rails analogue: `String#parameterize`. The Swift version has no `separator:`,
`preserve_case:` or `locale:`; nothing in Prose passes them.

## Rejected

- **Keep dropping letters and correct the comment.** The addresses are worse
  to read, and changing them later is what this record avoids.
- **Foundation's or ICU's transliteration** (`applyingTransform`). It spells
  more scripts, but its output differs from Rails' and belongs to the
  platform's ICU data, so an address could depend on the OS.
- **A public `transliterated`, or per-locale rules.** Nothing pulls them.

## Consequences

- Stored slugs do not change. Only a slug made from now on does.
- Markdown export file names, which also use `parameterized`, get the same
  spelling.
- Heading `id`s in post bodies do not use it; they keep Prose's own rule.
