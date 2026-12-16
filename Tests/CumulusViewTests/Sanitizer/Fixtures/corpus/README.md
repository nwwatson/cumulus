# HTMLSanitizer adversarial corpus

`SanitizerCorpusTests` runs every line of every `.jsonl` file here, and
fails if a `.jsonl` file is not listed in `CorpusEntry`. A line is one JSON
object:

| Field | Meaning |
|---|---|
| `id` | Unique across all files. |
| `source` | Who published the payload or technique, with its licence where it matters. |
| `reference` | The URL the payload was taken from, plus the section, line, vector name, advisory or CVE. Every reference here was opened when the entry was written (2026-12-04). |
| `input` | The payload, exactly as given to `sanitize`. |
| `expected` | What `HTMLSanitizer(embeds: [youTube])` must return, byte for byte; in `comment.jsonl`, what `HTMLSanitizer.comment` must return; in `attachments.jsonl`, what `SanitizerFixtures.post` (the YouTube embed and the attachment kinds `blob`, `remote_image`, `x_post`, `youtube_video`) must return. |

For each entry of every file but `comment.jsonl` the test checks that the
output is accepted by `CanonicalGrammarChecker` (the independent definition
of "inert"), with and without the YouTube embed; that it equals `expected`;
that sanitizing it again changes nothing; and that `removals(in:)` finds
nothing in it. Each of those entries is also run through
`HTMLSanitizer.comment`, with no `expected`: its output must be accepted by
the checker's comment grammar, be a fixed point, and have nothing to
remove.

`comment.jsonl` (ADR 0065) is checked the same way against
`HTMLSanitizer.comment` and the comment grammar only. It is never part of
`CorpusEntry.all`, and has its own pinned count, `CorpusEntry.commentCount`.

`attachments.jsonl` (ADR 0075, #443) is checked the same way against
`SanitizerFixtures.post` and the rich-text grammar with the attachment
kinds. Each entry also runs, with no `expected`, through `HTMLSanitizer()`,
`HTMLSanitizer(embeds: [youTube])` and `HTMLSanitizer.comment` (threat
T14): the output must hold no `<action-text-attachment`, be accepted by the
grammar for that sanitizer, be a fixed point, and have nothing to remove.
It is never part of `CorpusEntry.all`, and has its own pinned count,
`CorpusEntry.attachmentsCount`.

Every entry of the other files except `comment.jsonl` also runs through
`SanitizerFixtures.post` and must give the same `expected`, with one
recorded exception (`SanitizerCorpusTests.expectedUnderPost`):
`regression-action-text-attachment`, whose `sgid="x"` is not a reference,
so with attachment kinds the element is dropped with its `caption` text
and the output is empty.

Tables are kept since ADR 0075 decision 8, so three `owasp.jsonl`
expectations changed on 2026-12-16: `owasp-050` is `<table></table>`,
`owasp-051` is `<table><td></td></table>` and `owasp-051-verbatim` is
`<table></table>` (each loses only its `background`). `owasp-050-verbatim`
stays empty: U+00A0 is not tag whitespace, so its tag name is not `table`.
The five `mxss.jsonl` tables sit inside `<math>`, which is dropped with
its content, and stay empty.

## Sources and licences

| File | Entries | Source | Licence and what was copied |
|---|---|---|---|
| `owasp.jsonl` | 248 | OWASP XSS Filter Evasion Cheat Sheet, `OWASP/CheatSheetSeries@96a8e7f`, `cheatsheets/XSS_Filter_Evasion_Cheat_Sheet.md` | CC BY-SA 4.0. Copied verbatim. Every code block that is HTML, the "WAF ByPass Strings" bullets and the "Character Escape Sequences" list (each spelling of `<` followed by an `img` vector). Skipped as JS-context-only or not HTML: blocks 27, 34, 76, 77, 97–104, 107. The markdown has U+00A0 where 59 vectors mean a space: each of those appears twice, `owasp-NNN` with a space and `owasp-NNN-verbatim` with the source bytes. Block 19 is a Perl one-liner; its printed output (with a literal NUL) is the input. |
| `portswigger.jsonl` | 189 | PortSwigger XSS cheat sheet, data from `PortSwigger/xss-cheatsheet-data@f50a9ce` | The data repository has no licence and asks that it not be used for derivative cheat sheets. So nothing is copied: every event-handler name in `json/events.json` (141 after removing suffixes such as `(popover)`) gets one payload written here, and the protocol, encoding and restricted-character sections each get a rewritten payload per technique, cited by the technique's description. |
| `mxss.jsonl` | 98 | DOMPurify test fixtures (`cure53/DOMPurify@dcc3c0d`, `test/fixtures/expect.mjs`, Apache-2.0, copied verbatim); GitHub advisories for DOMPurify, jsoup, Loofah and rails-html-sanitizer; the HTML Standard's tokenizer rules for ADR 0031's own mXSS list (`noscript`, `svg`/`math` namespace confusion, `</p>` in foreign content, backtick and unquoted attributes, `<!-->`, nested comments) | Where an advisory quotes a payload it is copied and the reference says so. Where it only describes the technique, the payload was written from that description and the reference says "constructed". |
| `entities.jsonl` | 33 | The HTML Standard's character reference states and the URL parser's stripping rules | Written here. Schemes hidden behind named, decimal, hex, zero-padded and semicolon-less references, leading controls, embedded tab/CR/LF, mixed case, `data:`, `//host`, U+00A0 before a scheme. |
| `hotwire.jsonl` | 19 | Turbo handbook and attribute reference, Stimulus reference | Written here. `data-turbo-method`, `-confirm`, `-stream`, `-frame`, `-action`, Stimulus `data-controller`, `data-action`, targets, values and params, and the `turbo-frame`, `turbo-stream` and `turbo-stream-source` elements. |
| `regressions.jsonl` | 37 | Cases found while planning, building and reviewing #16 | Written here. |
| `attachments.jsonl` | 87 | ADR 0075's threat table (T2–T8, T10–T14) and #443's list, against Lexxy 0.9.32's built `lexxy.js` and prose-rails' partials | Written here, 2026-12-16. Reference grammar (kinds, ids, Rails signed ids, empty and doubled `:`), `content` holding markup (raw and JSON-encoded), nested and wrapped attachments, `url`/`href` with plain and obfuscated schemes, Hotwire and global attributes on the element, the oEmbed script and `data-conversation`, iframe hosts and `srcdoc`, captions with markup, value grammars (`content-type` incl. `image/*`, digits, `presentation`), duplicate attributes, oversized values, tables. Every id starts `attachment-`. |
| `comment.jsonl` | 42 | The comment preset (#393, ADR 0065): Prose's `app/helpers/comments_helper.rb` at prose-rails `c176ff7`, ADR 0065's decisions, and swift-markdown's `HTMLFormatter.swift` at `ea1d88b` (Apache-2.0; output shapes only, no code copied) | Written here, 2026-12-15. Refused schemes (`javascript:` plain and obfuscated, `data:`, `vbscript:`) and kept ones; author `rel`/`target` in every spelling; the `gsub` matching `<a ` inside a value; raw HTML that swift-markdown passes through; destinations and titles it does not escape; its block and inline shapes; rich-text-only markup. Every id starts `comment-`. |

Two cases the plan listed under regressions run in `HTMLSanitizerTests`
instead, because a JSONL line cannot express them: an `Embed` with an empty
path prefix (the corpus always runs with the YouTube embed), and 2 MiB of
`<` (its `expected` would be 4 MiB).

## Adding a payload

New reports are appended to `regressions.jsonl` (or the file for their
source), so the corpus is the standing regression suite.

1. Append one line with all five fields. Cite the page you actually opened.
2. Write `expected` by hand, or run the payload once and then read the
   output line by line before you paste it. There is no update mode, and
   there must never be one: blessing a hole should not be one command.
3. Bump the file's count in `CorpusEntry.expectedCounts` (for
   `comment.jsonl`, `CorpusEntry.commentCount`) and in the table above.
4. If the output is not inert, the sanitizer is wrong. Fix the sanitizer;
   never weaken `expected` or the checker to make the test pass.
