# HTMLSanitizer adversarial corpus

`SanitizerCorpusTests` runs every line of every `.jsonl` file here. A line is
one JSON object:

| Field | Meaning |
|---|---|
| `id` | Unique across all files. |
| `source` | Who published the payload or technique, with its licence where it matters. |
| `reference` | The URL the payload was taken from, plus the section, line, vector name, advisory or CVE. Every reference here was opened when the entry was written (2026-12-04). |
| `input` | The payload, exactly as given to `sanitize`. |
| `expected` | What `HTMLSanitizer(embeds: [youTube])` must return, byte for byte. |

For each entry the test checks that the output is accepted by
`CanonicalGrammarChecker` (the independent definition of "inert"), with
and without the YouTube embed; that it equals `expected`; that sanitizing it
again changes nothing; and that `removals(in:)` finds nothing in it.

## Sources and licences

| File | Entries | Source | Licence and what was copied |
|---|---|---|---|
| `owasp.jsonl` | 248 | OWASP XSS Filter Evasion Cheat Sheet, `OWASP/CheatSheetSeries@96a8e7f`, `cheatsheets/XSS_Filter_Evasion_Cheat_Sheet.md` | CC BY-SA 4.0. Copied verbatim. Every code block that is HTML, the "WAF ByPass Strings" bullets and the "Character Escape Sequences" list (each spelling of `<` followed by an `img` vector). Skipped as JS-context-only or not HTML: blocks 27, 34, 76, 77, 97–104, 107. The markdown has U+00A0 where 59 vectors mean a space: each of those appears twice, `owasp-NNN` with a space and `owasp-NNN-verbatim` with the source bytes. Block 19 is a Perl one-liner; its printed output (with a literal NUL) is the input. |
| `portswigger.jsonl` | 189 | PortSwigger XSS cheat sheet, data from `PortSwigger/xss-cheatsheet-data@f50a9ce` | The data repository has no licence and asks that it not be used for derivative cheat sheets. So nothing is copied: every event-handler name in `json/events.json` (141 after removing suffixes such as `(popover)`) gets one payload written here, and the protocol, encoding and restricted-character sections each get a rewritten payload per technique, cited by the technique's description. |
| `mxss.jsonl` | 98 | DOMPurify test fixtures (`cure53/DOMPurify@dcc3c0d`, `test/fixtures/expect.mjs`, Apache-2.0, copied verbatim); GitHub advisories for DOMPurify, jsoup, Loofah and rails-html-sanitizer; the HTML Standard's tokenizer rules for ADR 0031's own mXSS list (`noscript`, `svg`/`math` namespace confusion, `</p>` in foreign content, backtick and unquoted attributes, `<!-->`, nested comments) | Where an advisory quotes a payload it is copied and the reference says so. Where it only describes the technique, the payload was written from that description and the reference says "constructed". |
| `entities.jsonl` | 33 | The HTML Standard's character reference states and the URL parser's stripping rules | Written here. Schemes hidden behind named, decimal, hex, zero-padded and semicolon-less references, leading controls, embedded tab/CR/LF, mixed case, `data:`, `//host`, U+00A0 before a scheme. |
| `hotwire.jsonl` | 19 | Turbo handbook and attribute reference, Stimulus reference | Written here. `data-turbo-method`, `-confirm`, `-stream`, `-frame`, `-action`, Stimulus `data-controller`, `data-action`, targets, values and params, and the `turbo-frame`, `turbo-stream` and `turbo-stream-source` elements. |
| `regressions.jsonl` | 37 | Cases found while planning, building and reviewing #16 | Written here. |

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
3. Bump the file's count in `CorpusEntry.expectedCounts` and in the table
   above.
4. If the output is not inert, the sanitizer is wrong. Fix the sanitizer;
   never weaken `expected` or the checker to make the test pass.
