# Comment preset fidelity golden (#393, ADR 0065)

`SanitizerFidelityTests.commentMarkdownGolden` runs
`swift-markdown/input.html` through `HTMLSanitizer.comment` and expects
`swift-markdown/expected.html`, byte for byte. It also checks that
`expected.html` is a fixed point with no removals.

This directory is a sibling of `fidelity/`, not inside it:
`SanitizerFidelityTests.caseCount` pins every directory under `fidelity/`
to one of the eight rich-text cases, which run against the post preset.

## Where the input comes from

Cumulus does not depend on swift-markdown, so the input is **hand-written**,
not generated. Each shape was copied from
`Sources/Markdown/Walker/Walkers/HTMLFormatter.swift` at
`swiftlang/swift-markdown@ea1d88b` (read 2026-12-15; file sha256
`853c0a0d9954d38629aa9d104b242bf681f1b0928b9780d358ecbdde82a1ca2d`):

| Shape in `input.html` | Visitor |
|---|---|
| `<h1>`…`<h6>`, no `id`, each followed by `\n` | `visitHeading` |
| `<p>…</p>\n` | `visitParagraph` |
| a soft break written as `\n` | `visitSoftBreak` |
| a hard break written as `<br />\n` | `visitLineBreak` |
| `<em>`, `<strong>`, `<del>` | `visitEmphasis`, `visitStrong`, `visitStrikethrough` (`printInline`) |
| `<code>…</code>` inline, escaped | `visitInlineCode` |
| text escaping only `&`, `<`, `>`: a `"` stays raw | `visitText`, `htmlEscaped()` |
| `<pre><code class="language-swift">…</code></pre>\n`, and one with no language | `visitCodeBlock` |
| `<ul>\n`, `<li>…</li>\n`, every item holding a `<p>` | `visitUnorderedList`, `visitListItem` |
| a task item, `<li><input type="checkbox" disabled="" checked="" /> <p>…` | `visitListItem` |
| `<ol start="3">\n` | `visitOrderedList` |
| `<blockquote>\n<p>…</p>\n</blockquote>\n` | `visitBlockQuote` |
| `<a href="https://example.com/">…</a>`, never a `title` | `visitLink` |
| an inline-HTML link passed through verbatim, with `title`, `target`, `rel` | `visitInlineHTML` |
| `<img src="…" title="…" />`, no `alt` | `visitImage` |
| `<table>\n<thead>\n<tr>\n<th align="left">…`, `<td align="left" colspan="2">` | `visitTable`, `visitTableHead`, `visitTableRow`, `visitTableCell` |
| `<hr />\n` | `visitThematicBreak` |
| `<aside data-kind="Note">\n<p>…</p>\n</aside>\n` (`.parseAsides`) | `visitBlockQuote` |
| an HTML block passed through verbatim, `<script>alert(1)</script>\n` | `visitHTMLBlock` |

## How `expected.html` follows

From ADR 0065's rules, written by hand and then compared with a run:

- `h1`–`h3`, `p`, `em`, `strong`, `del`, `code`, `pre`, `ul`, `ol`, `li`,
  `blockquote` are kept as they are; `<br />` becomes `<br>`.
- `class` on `code` and `start` on `ol` are dropped.
- `h4`–`h6`, the table tags, `aside` and `input` lose their tags and keep
  their text and the newlines between them, with `align`, `colspan` and
  `data-kind`.
- `img` and `hr` are void and leave nothing; the `script` block goes with
  its content.
- Both links start with `rel="nofollow noopener" target="_blank"`. The raw
  one keeps `href` and `title` and loses its own `target` and `rel`.
