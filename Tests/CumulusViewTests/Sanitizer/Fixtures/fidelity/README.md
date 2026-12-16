# HTMLSanitizer fidelity goldens

`SanitizerFidelityTests` runs each directory here: `input.html` is what an
editor or a Prose partial produces, `expected.html` is what
`SanitizerFixtures.post` (`HTMLSanitizer(embeds: [youTube], attachments:
[blob, .remoteImage, xPost, youTubeVideo])`, ADR 0075's preset) must
return, byte for byte. The cases with no attachment element (all but the
`lexxy-*` attachment cases) must also give the same golden through
`HTMLSanitizer(embeds: [youTube])`, and `x-oembed` through
`HTMLSanitizer()`. Each `expected.html` must also be a fixed point
(`sanitize(expected) == expected`). `youtube/expected-no-embeds.html` is the
same input through `HTMLSanitizer()` with no embeds.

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
| `table` | the table wrapper figure and its table; since ADR 0075 the structure is kept, `colgroup`/`col` and cell `style` are not | 11109, 16131 |
| `youtube` | Prose's YouTube partial | — |
| `lexxy-image` | an uploaded image: every attribute `ActionTextAttachmentNode.exportDOM` writes, in its order (`sgid previewable url alt caption content-type filename filesize width height presentation`; `alt` is the blob's filename after an upload, 13786–13797), plus `data-direct-upload-id`, which the editor accepts (16614) but **never exports**: that attribute is not export output | 10414–10430, 8028–8043 (`createElement` leaves out nulls) |
| `lexxy-gallery` | `<div class="attachment-gallery attachment-gallery--2">` with two images; the `div` and its `class` survive | 13304–13308, 13362–13364 (export), 13225–13260 (import shape) |
| `lexxy-remote-image` | a pasted `<img>`: no `sgid`, `url`, `alt=""`, `caption` from the `alt`, `content-type="image/*"` (kept under ADR 0075's amendment of 2026-12-16), `filename` from the URL | 10313–10327 (`image/*` at 10322) |
| `lexxy-x-embed` | Prose's insert (`content` = `JSON.stringify(html)`, after `content-type`) and Lexxy's raw re-export (`sgid content content-type`); both store as `sgid` + `content-type` | 9584–9592 (export), 9460–9466 (`JSON.parse` first on import); prose-rails `app/javascript/lib/action_text.js` |
| `lexxy-youtube-embed` | the same two shapes for the video kind, with the iframe in `content` | as `lexxy-x-embed` |
| `x-oembed` | the X partial's oEmbed HTML: wrapper `div` with `data-controller`, `blockquote class="twitter-tweet" data-conversation="none"`, `p lang dir`, links, and the `widgets.js` `<script>` | — (Twitter's documented oEmbed shape and prose-rails `app/views/x_posts/_x_post.html.erb`; not fetched, ADR 0075 named check 2 belongs to #452) |

The attachment inputs were re-checked against the gem's built
`app/assets/javascript/lexxy.js` (sha256 above) on 2026-12-16 for #443
(ADR 0075 named check 3). The built file agrees with ADR 0075's survey
table; the one consequence the survey did not draw (`image/*` failing the
content-type grammar) is settled by the ADR's amendment.

`youtube/input.html` is `prose-rails/app/views/youtube_videos/_youtube_video.html.erb`
(sha256 `6ff881cf1b82ee948676f633587663e1c74165db6707caa20f0a471e8b80f360`)
with the ERB filled in: video id `dQw4w9WgXcQ`, title `A sample video`.

## Planned losses these goldens pin

ADR 0031 decision 2 and `docs/security/html-sanitizer-audit.md` record why:
`dir`; non-TOC heading ids; `ol start` and `li value` numbering; checklist
`role`/`aria-checked`/`tabindex`; `data-language`; every `style`
(including highlight colours); `target`/`rel`; `<s>` and `<u>` (text kept);
`colgroup`/`col` (a table's column widths); and, with no embeds, the
iframe. ADR 0075 adds: an attachment's content, `content`, `href`,
`previewable`, `data-*`, and `url` on a referenced attachment; and, for the
X embed, `data-conversation`, `dir` and the `widgets.js` script.
