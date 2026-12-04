# HTMLSanitizer fidelity goldens

`SanitizerFidelityTests` runs each directory here: `input.html` is what an
editor or a Prose partial produces, `expected.html` is what
`HTMLSanitizer(embeds: [youTube])` must return, byte for byte. Each
`expected.html` must also be a fixed point (`sanitize(expected) ==
expected`). `youtube/expected-no-embeds.html` is the same input through
`HTMLSanitizer()` with no embeds.

These pin what survives, and what is lost, when real rich text goes
through the sanitizer. Every `expected.html` was read line by line before it
was checked in; refresh one only for an intended change, and justify each
changed line in the PR.

## Where the inputs come from

The Lexxy inputs are constructed from the export code of lexxy 0.9.32
(`app/assets/javascript/lexxy.js`, sha256
`16b7d2ce27169a02da003dbded8737c93ad4f026339a84cd1c478f685cc9299e`). They
were not produced by running the editor.

| Case | What it exercises | lexxy.js 0.9.32 lines |
|---|---|---|
| `headings` | `dir` from heading export; `id` kept on `h2`–`h4` only when it matches TocExtractor's pattern | Lexical's bundled (minified) element export writes `dir`; no single line |
| `lists` | `<ol start>`, `<li value>`, nested list items, checklist `role`/`tabindex`/`aria-checked` | 11114 (theme), 16828 and 16905 (`ol start`, `li value`) |
| `code-block` | `data-language`, `data-highlight-language` and `spellcheck` on `<pre>` | 11468, 16760, 20007 |
| `figure` | Action Text attachment figure as Prose's M1 export unwraps it | — (Action Text `_blob.html.erb` markup) |
| `links` | every allowed scheme, relative links, `target`/`rel` | — |
| `inline-formatting` | theme classes, `style="white-space: pre-wrap;"` from `exportTextNodeDOM`/`unwrapSpans`, highlight colours, `<s>`, `<u>` | 11100–11109, 15788, 15831 |
| `table` | the table wrapper figure and its table | 11109, 16131 |
| `youtube` | Prose's YouTube partial | — |

`youtube/input.html` is `prose-rails/app/views/youtube_videos/_youtube_video.html.erb`
(sha256 `6ff881cf1b82ee948676f633587663e1c74165db6707caa20f0a471e8b80f360`)
with the ERB filled in: video id `dQw4w9WgXcQ`, title `A sample video`.

## Planned losses these goldens pin

ADR 0031 decision 2 and `docs/security/html-sanitizer-audit.md` record why:
`dir`; non-TOC heading ids; `ol start` and `li value` numbering; checklist
`role`/`aria-checked`/`tabindex`; `data-language`; every `style`
(including highlight colours); `target`/`rel`; `<s>` and `<u>` (text kept);
table structure (cell text kept as paragraphs); and, with no embeds, the
iframe.
