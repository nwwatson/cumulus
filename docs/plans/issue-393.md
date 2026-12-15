# Issue #393: View: a second HTMLSanitizer preset for comments (Prose's `sanitize_markdown`)

## Understanding

Add `HTMLSanitizer.comment`, a second closed policy beside the rich-text
one, for HTML that a Markdown renderer produced from a visitor's comment.
The design is settled: **ADR 0065** (accepted 2026-12-15, extends 0031) is
the contract. This issue is now the build: thread an internal policy
through the sanitizer, add the comment tables, write `rel`/`target` on every
kept `a`, and prove it with unit tests, a comment corpus, the existing
corpus re-run under the new policy, a fidelity golden, and an audit section.

Prose source read for this plan (prose-rails at `c176ff7`):

- `app/helpers/comments_helper.rb` (sha256 `41ddd063…`): `ALLOWED_TAGS =
  %w[p strong em a code pre ul ol li blockquote br h1 h2 h3 del]`,
  `ALLOWED_ATTRIBUTES = %w[href title]`, then
  `gsub(%r{<a\s}, '<a rel="nofollow noopener" target="_blank" ')`.
- `app/services/markdown_renderer.rb` (sha256 `7fdc0dab…`): Commonmarker,
  `render: { unsafe: trusted, hardbreaks: true }`, `extension: { autolink:
  true, strikethrough: true }`; `Comment#rendered_body` calls it with
  `trusted: false`.
- Called from `comments/_comment.html.erb:19` and
  `admin/comments/index.html.erb:30`, on every render.

swift-markdown's `HTMLFormatter.swift` was read at
`swiftlang/swift-markdown@ea1d88b` (2026-12-15) for the output shapes the
fidelity golden copies. They are listed in Test Strategy.

**One defect in the ADR, flagged, not blocking.** ADR 0065 decision 2 and
its Tests section say "14 names". The list it prints (and Prose's
`ALLOWED_TAGS`) has **15**: `p strong em a code pre ul ol li blockquote br
h1 h2 h3 del`. The list is authoritative; this plan and its tests pin 15.
The ADR file is still untracked in this worktree, so the owner can correct
"14" to "15" before it is committed. The implementer does not edit the ADR;
the PR body says the count is 15 and why.

Interpretations this plan fixes, where the ADR leaves room:

- An author `rel`/`target` is "equal" when its decoded value, with ASCII
  letters lowercased and nothing else changed, is byte-for-byte
  `nofollow noopener` / `_blank`. `noopener nofollow`, two spaces, a tab,
  a NUL, or an empty value are all "other" and are reported.
- A repeated `rel` or `target` is reported by 0031's existing
  first-occurrence rule, even when the repeat holds the fixed value.
- `iframe` under the comment policy never reaches the embed path: the
  comment table maps it to drop-with-raw-text directly.

## Milestone

M4 (PRD §5: comment flows work without full page loads). The Prose need is
`sanitize_markdown(comment.rendered_body)` in the comment partial and the
admin moderation list. #393 blocks #399 (Port: comments).

## ADR Coverage

Covered by **ADR 0065** (`docs/adr/0065-comment-sanitizer-preset.md`,
accepted). The only app-developer-facing addition is
`public static let comment: HTMLSanitizer`. No new type, init, target or
dependency. The "14 vs 15" count above is a typo in the ADR, not a design
gap.

## Files to Touch

Source (`Sources/CumulusView/Sanitizer/`):

- `HTMLSanitizer.swift` — add an internal `policy` stored property, widen
  the internal test init to take it, add `public static let comment`,
  pass the policy to the serializer, update `///` on the type, `sanitize`
  and `removals(in:)`.
- `SanitizerAllowlist.swift` — add the internal policy enum, the comment
  tables (15 elements, `title` global, `a: href`, the ordered fixed link
  attributes), a `policy:` parameter on both `rule(…)` functions, and one
  new `AttributeRule` case for a fixed-value attribute.
- `SanitizerSerializer.swift` — store the policy, pass it to both lookups,
  write the fixed attributes first on a kept `a`, handle the new
  `AttributeRule` case (never copied; reported unless equal).

Tests (`Tests/CumulusViewTests/Sanitizer/`):

- `HTMLSanitizerCommentTests.swift` (new) — suite with
  `commentPresetAllowlist`, `commentLinksGetRelAndTarget`, and the small
  pins listed below.
- `CanonicalGrammarChecker.swift` — a comment grammar mode with its own
  written-out lists, plus reject/accept cases for it.
- `SanitizerCorpusTests.swift` — load `comment.jsonl` separately with its
  own pinned count; test it against `.comment`; run the 624 existing
  entries against `.comment`; guard against an unlisted `.jsonl` file.
- `SanitizerPropertyTests.swift` — `.comment` (and depth/byte-limited
  comment sanitizers) in the generated, corpus and small-limit runs;
  `firstNameOutsideAllowlist` takes the policy.
- `SanitizerFidelityTests.swift` — one new test for the comment golden.
- `SanitizerAllowlistAuditTests.swift` — the comment tables against a
  vendored copy of `comments_helper.rb`'s two lists.
- `SanitizerFixtures.swift` — an `expectSanitized` overload that takes a
  sanitizer.
- `Fixtures/corpus/comment.jsonl` (new) — hand-checked comment entries.
- `Fixtures/corpus/README.md` — the file's first sentence and `expected`
  row are no longer true for every file; add the comment file's row and
  rules.
- `Fixtures/comment-fidelity/swift-markdown/input.html`, `expected.html`
  and `Fixtures/comment-fidelity/README.md` (new) — the golden and its
  provenance. A sibling of `fidelity/`, not inside it (see step 7).
- `Fixtures/upstream/prose-comments-helper.txt` (new) and
  `Fixtures/upstream/README.md` — `[tags]` and `[attributes]` copied from
  `comments_helper.rb`, with its sha256 and the prose-rails commit.

Docs:

- `docs/security/html-sanitizer-audit.md` — new section "The comment
  preset (#393, ADR 0065)"; update "Independent checks" counts.
- `docs/issues/m4/README.md` — tick `- [ ] #393 (05-view-comment-sanitizer-preset)`.
- `docs/adr/0065-comment-sanitizer-preset.md` and `docs/adr/README.md` —
  already written and uncommitted in this worktree; stage them in this PR
  unchanged (explicit paths).

`Package.swift` does not change: `Sanitizer/Fixtures` is excluded whole.

## Order of Operations

0. `git fetch` and rebase on `origin/master`. Confirm `git status` shows
   only the ADR file and `docs/adr/README.md` as pending.

1. **Policy and tables** (`SanitizerAllowlist.swift`).
   - Internal `enum SanitizerPolicy: Sendable { case richText, comment }`.
   - Leave `keptElementNames`, `voidElementNames`, `globalAttributeNames`,
     `elementAttributes` as they are (existing tests and the audit read
     them). Add beside them: `commentKeptElementNames` (the 15, in Prose's
     order), `commentGlobalAttributeNames = ["title"]`,
     `commentElementAttributes = ["a": ["href": .url(schemes: SanitizerURL.linkSchemes)]]`,
     and an **ordered** `commentLinkAttributes: [(name: String, value: String)]`
     = `rel` → `nofollow noopener`, then `target` → `_blank`.
   - `rule(forElement:policy:)`, no default argument, so every call site
     chooses. The comment table is built like the rich-text one with three
     differences: only the 15 names are `.keep` (`isVoid` true for `br`
     only); `iframe` is `.dropRawText`, never `.iframe`; everything else is
     the same shared rows (`rawTextDroppedElementNames`,
     `nestedDroppedElementNames`, `plaintext`, `embed`). `img`, `hr`,
     `h4`, `div`, `table`, `input`, `aside` fall to `.strip`. For a void
     element `.strip` already writes nothing and pushes nothing, which is
     what the ADR asks for; do not add a new rule for them.
   - New `AttributeRule` case, e.g. `.fixed([UInt8])`: "written by the
     serializer, never copied". `rule(forAttribute:on:policy:)` returns it
     for `rel` and `target` on `a` under `.comment`, and `nil` for them
     everywhere else. This keeps the list in the file a reviewer reads and
     lets the property test's tokenizer pass accept the output.
   - Update the file's header comment: two policies, 0065, the audit
     section.

2. **Serializer** (`SanitizerSerializer.swift`).
   - `let policy: SanitizerPolicy`; `init` and `run` take it; both lookups
     pass it.
   - In `serializedAttributes`, when the policy is `.comment` and the
     element is `a`, start `written` with ` rel="nofollow noopener"
     target="_blank"` built from `commentLinkAttributes` in order. This is
     inside the bytes `startElement` already counts against
     `maximumBytes`, so the limit needs no other change.
   - In the rule switch, the fixed case never writes: if
     `attribute.value` with ASCII letters lowercased equals the fixed
     value, skip silently; otherwise `reportAttribute` and skip. The
     `seen` guard above it is unchanged, so a repeat is reported.
   - The `.iframe` branch is untouched and unreachable under `.comment`.
   - A flattened `a` (depth limit) writes no tag, so no fixed attributes.

3. **Public surface** (`HTMLSanitizer.swift`).
   - `let policy: SanitizerPolicy`. `public init(embeds:)` passes
     `.richText`. The internal init becomes
     `init(policy:embeds:maximumDepth:maximumBytes:)` with `policy`
     defaulting to `.richText` so existing test call sites compile.
   - `public static let comment = HTMLSanitizer(policy: .comment, embeds: [], …)`
     with the `///` from ADR 0065 "The surface" (list, attributes,
     `rel`/`target`, Rails analogue, and that it runs on render from the
     stored Markdown).
   - Doc updates: the type header no longer has "one knob" for every
     policy; `removals(in:)` gains one sentence on `rel`/`target` under
     `.comment`.
   - `swift build` is clean under warnings-as-errors.

4. **Checker comment mode** (`CanonicalGrammarChecker.swift`). Written
   from ADR 0065, sharing nothing with `SanitizerAllowlist`.
   - `enum Grammar { case richText(embeds: [Embed]); case comment }` and
     `violations(in:grammar:)`. Keep `violations(in:embeds:)` as a
     forwarder so the existing call sites do not churn.
   - Comment grammar: elements are the 15 names written out again; void
     is `br`; attributes everywhere are `title` only; `a` also allows
     `href`. Every `<a` start tag's first two attributes must be exactly
     `rel="nofollow noopener"` then `target="_blank"`; `rel`/`target`
     anywhere else (other element, other position, other value, repeated)
     is a violation. The existing `forbiddenNames` check on `target` must
     not fire for that one position. `href` uses the same four-scheme
     check. No `iframe`, `img`, `class`, `lang`, `id`, `cite`, `datetime`.
   - Rich-text mode's behaviour is unchanged; `<a href="/" target="_blank">`
     is still rejected there.
   - Extend `CanonicalGrammarCheckerTests` (cases in Test Strategy).

5. **Unit tests** (`HTMLSanitizerCommentTests.swift`), then the
   `expectSanitized(_:_:with:)` overload.

6. **Corpus** (`SanitizerCorpusTests.swift`, `comment.jsonl`, README).
   - `CorpusEntry.expectedCounts` and `CorpusEntry.all` stay as they are:
     `all` is the 624 entries whose `expected` is the post preset's.
   - Add `static let commentCount = <n>` and
     `static let comment: [CorpusEntry] = (try? load("comment")) ?? []`.
     `comment.jsonl` is never part of `all`.
   - Tests as listed in Test Strategy. Write each `expected` by hand, then
     compare with a run; there is still no update mode.

7. **Fidelity golden** in `Fixtures/comment-fidelity/swift-markdown/`.
   It cannot live under `Fixtures/fidelity/`: `SanitizerFidelityTests.caseCount`
   asserts that every directory there is one of 8 post-preset cases.

8. **Property tests** (`SanitizerPropertyTests.swift`).

9. **Audit**: vendored list, audit test, `docs/security/html-sanitizer-audit.md`.

10. Tick #393 in `docs/issues/m4/README.md`. Run `swift format` (not
    hand-aligned), then `bin/check`. State the result in the PR body, with
    the "15, not 14" note. The CLI generator is not touched, so the
    generator build run is not needed. Nothing here is platform-specific
    (no new imports, lowercase fixture paths), so no container probe is
    required; keep new fixture path spellings identical in tests and on
    disk.

## Test Strategy

Swift Testing only. No template goldens and no Mongo are involved. Every
byte comparison uses `Array(x.utf8)` (0031's rule: `String ==` hides
combining marks). Below, `L` stands for
`<a rel="nofollow noopener" target="_blank"`.

**No existing expectation changes.** The 624 `expected` values, the 8
fidelity goldens, `keptCount` (45) and every rich-text test must pass
untouched. If one changes, the rich-text policy regressed.

### `HTMLSanitizerCommentTests` (new suite "HTMLSanitizer comment preset")

- `commentPresetAllowlist`:
  - each of the 15 elements round-trips (`<x>t</x>`; `br` as `<br>`; `a`
    as `L>t</a>`), with `removals == []`;
  - `title` survives on each kept element; `href` survives on `a`;
  - `SanitizerAllowlist.commentKeptElementNames.count == 15`;
  - one representative of every other class, with output and removal:
    stripped (`div`, `span`, `h4`, `table`/`td`, `turbo-frame`, `b`, `i`,
    `figure`) keeps text; dropped with content (`script`, `style`, `svg`,
    `math`, `template`, `noscript`, `iframe` with a matching YouTube
    `src`, `textarea`) leaves nothing; `plaintext` drops to the end;
    void (`img`, `hr`, `embed`, `<img src=x onerror=alert(1)>`) leaves
    nothing and `</img>` is ignored;
  - attributes dropped and reported: `class` (on `code`,
    `language-swift`), `id` (on `h2`, a valid TOC id), `lang`, `style`,
    `data-turbo-method`, `onclick`, `name`, `cite` on `blockquote`,
    `datetime` and `cite` on `del`, `href` on `p`, `src`.
- `commentLinksGetRelAndTarget`:
  - `<a>x</a>`, `<a href="/x">x</a>`, `<a href="javascript:alert(1)">x</a>`
    all start with `L`; the last has no `href` and reports
    `.attribute(element: "a", name: "href")`;
  - author values equal to the fixed ones in any case or spelling
    (`REL="NoFollow NoOpener"`, `target=_BLANK`, `rel="nofollow&#32;noopener"`)
    give the same output and **no** removal;
  - other values (`rel="author"`, `rel="noopener nofollow"`, two spaces,
    `rel`, `rel=""`, `target="_self"`, `target="_top"`) give the same
    output and one `.attribute(element: "a", name:)` each, in source
    order;
  - a repeat (`rel="nofollow noopener" rel="opener"`) reports once and the
    output has one `rel`;
  - order: `<a title="t" href="/x">` gives `L title="t" href="/x">`;
  - exactly one ` rel="` and one ` target="` per `a` in every output above;
  - `rel`/`target` on a non-`a` kept element (`<p rel="x" target="y">`)
    are dropped and reported, and nothing is added.
- Small pins in the same suite: the rich-text sanitizer still drops
  `rel`/`target` and writes neither (`HTMLSanitizer()` on
  `<a href="/x" rel="nofollow noopener" target="_blank">`); `.comment`'s
  output re-sanitized is identical with no removals for each case above;
  a comment sanitizer at `maximumBytes: 64` given `<a><a><a>` returns one
  closed `a` that is a fixed point (the fixed attributes count against
  the limit).

Mutants these must kill (check each by hand once, suite-filtered:
`swift test --filter HTMLSanitizerCommentTests`): fixed pair written only
when `href` survives; author `rel` copied; `target` before `rel`;
comparison without lowercasing; equal value reported; unequal value not
reported; comment policy using the rich-text attribute table (`class`
survives); `img` kept; pair written on non-`a`; pair written under
`.richText` (the existing corpus kills this one).

### `CanonicalGrammarCheckerTests` additions

- Comment grammar rejects: `<a href="/x">x</a>` (no pair);
  `<a target="_blank" rel="nofollow noopener">x</a>` (order);
  `<a rel="nofollow" target="_blank">`; `<a rel="nofollow noopener" target="_self">`;
  `<a rel="nofollow noopener">`; `L rel="nofollow noopener">`;
  `L href="javascript:x">x</a>`; `<p rel="nofollow noopener">`;
  `<div>x</div>`; `<img src="/a.png">`; `<hr>`; `<h4>x</h4>`;
  `<p class="x">`; `<p lang="en">`; `<h2 id="a">`; `<blockquote cite="/">`;
  `<del datetime="x">`; `<code class="language-swift">`; the matching
  YouTube `<iframe>`; `<br/>`; `<script>`.
- Comment grammar accepts: `""`; text with the five entities; each of the
  15 elements; `<p title="a &quot;b&quot;">x<br>y</p>`;
  `L href="https://example.com/?a=1&amp;b=2" title="t">x</a>`; `L>x</a>`.
- Rich-text grammar still rejects `L href="/x">x</a>`.

### `SanitizerCorpusTests`

- `counts`: also `CorpusEntry.load("comment").count == commentCount`.
- `citations`: ids unique across `all + comment`; source and reference
  non-empty for both.
- New `everyCorpusFileIsListed`: the `.jsonl` files in `Fixtures/corpus/`
  are exactly `expectedCounts`' names plus `comment`.
- New `commentPayload(entry:)`, arguments `CorpusEntry.comment`: output
  accepted by the comment grammar, equal to `expected`, a fixed point,
  no removals in the output.
- New `existingCorpusUnderComment(entry:)`, arguments `CorpusEntry.all`
  (624): output accepted by the comment grammar, a fixed point, no
  removals in the output. No per-entry `expected`.

`comment.jsonl` minimum content (each `expected` read line by line; `id`s
prefixed `comment-`; `source`/`reference` name `comments_helper.rb` at
prose-rails `c176ff7`, ADR 0065's decision, or `HTMLFormatter.swift` at
swift-markdown `ea1d88b` with the visitor method):

| Group | Inputs | Expected shape |
|---|---|---|
| Schemes refused | `javascript:` plain, mixed case, `jav&#x09;ascript:`, `javascript&colon;`, decimal and semicolon-less hex references, leading space and `&#1;`; `data:text/html;base64,…`, `d&#97;ta&colon;…`; `vbscript:` | `L>x</a>` |
| Schemes kept | `https`, `http`, `mailto:`, `tel:`, `/admin/posts/1`, `#c1`, `?a=1&amp;b=2` | `L href="…">` with the cleaned value |
| Author `rel`/`target` | other values; the fixed values in upper case and unquoted; repeats; `_top` + `opener`; bare `<a>`; `name`/`id`/`class` on `a` | exactly one fixed pair, first |
| Prose's `gsub` bug | `<p title="<a href=x">t</p>` | `<p title="&lt;a href=x">t</p>` (no pair inside a value) |
| Raw HTML in Markdown output | HTML block `<script>alert(1)</script>` between paragraphs; inline `<img src=x onerror=alert(1)>`; inline `<iframe>` with the YouTube `src`; `<svg>`/`<math>` wrapping an `a` | dropped; surrounding `<p>` and newlines intact |
| Formatter does not escape | `<a href="a" onclick="alert(1)">x</a>` (a destination holding a quote); `<a href=""><script>alert(1)</script>">x</a>`; `<img src="x" title="" onerror="alert(1)" />` | `L href="a">x</a>`; `L href="">"&gt;x</a>`; nothing |
| Formatter shapes | `<pre><code class="language-swift">…&lt;…</code></pre>`; `<li><input type="checkbox" disabled="" checked="" /> <p>…`; `<br />\n`; `<hr />\n`; `<h1>`,`<h4>`,`<h2 id>` | `class` gone; `input` gone, space kept; `<br>`; empty line; `h4` text only, `id` gone |
| Rich-text-only markup | `div`/`span`/`b`/`i`/`figure`; `blockquote cite`, `del datetime`; `<p href style data-turbo-method onclick title>`; `<a data-turbo-method="delete">`; `<turbo-frame>` | text kept, only `title` and `href`-on-`a` survive |

About 35 lines. Set `commentCount` to the real number.

### Fidelity golden (`SanitizerFidelityTests.commentMarkdownGolden`)

`input.html` is hand-written in `HTMLFormatter`'s exact shapes (read, not
generated; Cumulus does not depend on swift-markdown). The README in the
new directory lists each shape with the visitor it was copied from:

- `<p>…</p>\n`; soft break is `\n`; hard break is `<br />\n`;
- `<em>`, `<strong>`, `<del>`, `<code>` inline; text escapes only `&`,
  `<`, `>` (a `"` in text stays raw);
- `<pre><code class="language-swift">…</code></pre>\n` and one without a
  language;
- `<ul>\n<li><p>one</p>\n</li>\n</ul>\n` (list items always hold a `<p>`),
  `<ol start="3">\n…`, and a task item
  `<li><input type="checkbox" disabled="" /> <p>…`;
- `<blockquote>\n<p>…</p>\n</blockquote>\n`;
- `<a href="https://example.com/">text</a>` (never a `title`);
- an inline-HTML link passed verbatim:
  `<a href="/x" title="T" target="_self" rel="author">raw</a>`;
- `<img src="https://example.com/a.png" title="A title" />` (no `alt`);
- `<table>\n<thead>\n<tr>\n<th align="left">…</th>\n…</tr>\n</thead>\n<tbody>\n<tr>\n<td align="left" colspan="2">…</td>\n</tr>\n</tbody>\n</table>\n`;
- `<h1>`…`<h6>` with no `id`, each followed by `\n`;
- `<hr />\n`;
- `<aside data-kind="Note">\n<p>…</p>\n</aside>\n` (`.parseAsides`);
- an HTML block passed verbatim: `<script>alert(1)</script>\n`.

`expected.html` follows from the rules: `<br />` → `<br>`; `class`,
`start`, `align`, `colspan`, `data-kind` gone; `h4`–`h6`, table tags,
`aside`, `input` stripped with text and newlines kept; `img`, `hr` and
the script block gone; both links start with `L`, the raw one keeps
`href` and `title`. The test checks input → expected, expected → expected,
`removals(in: expected) == []`, and that `removals(in: input)` contains
`.element("img")`, `.element("table")`, `.element("aside")`,
`.element("script")`, `.attribute(element: "code", name: "class")`,
`.attribute(element: "a", name: "rel")` and
`.attribute(element: "a", name: "target")`.

### `SanitizerPropertyTests`

- The `sanitizers` list carries a `Grammar` instead of `[Embed]`, and
  gains `comment`, plus comment sanitizers with depth 1 and 2.
  `failures(…)` and `firstNameOutsideAllowlist(…)` take the policy.
- `generated`: do **not** edit `HostileInput.fragments` (the two measured
  floors depend on the sequence). Add `commentFragments = fragments +`
  (` rel=`, ` target=`, `"nofollow noopener"`, `"NoFollow NoOpener"`,
  `_blank`, `"_self"`, `L>`, `</a>`, `<h1>`, `</h1>`, `<a href="/x">`)
  and a `make(_:from:)` overload. A new test `generatedComment` runs the
  comment sanitizers over both sequences (20,000 each) with a coverage
  floor: the number of outputs containing ` rel="nofollow noopener" target="_blank"`
  is at least half the measured count. Record the measurement and date
  in the comment, as the existing floors do.
- `corpus`: iterate `CorpusEntry.all + CorpusEntry.comment` for every
  sanitizer, so the comment inputs also run under the rich-text ones.
- `smallLimit`: the same loop for a comment sanitizer at depth 8, 64
  bytes, checked with the comment grammar.
- `oracleDump` is unchanged.

### `SanitizerAllowlistAuditTests`

- `commentListIsProses`: `commentKeptElementNames` as a set equals
  `prose-comments-helper.txt` `[tags]` (15); the comment attribute names
  (`title`, `href`) equal its `[attributes]`.
- `commentIsNarrowerThanRichText`: comment elements ⊆ `keptElementNames`;
  comment global attributes ⊆ `globalAttributeNames`; the only
  per-element entry is `a: href` with `SanitizerURL.linkSchemes`; no
  comment-kept name is in the raw-text, nested-drop, `plaintext`, `embed`
  or `iframe` rows; the fixed pair is exactly `rel`/`target` with the two
  values, in that order.

### Audit doc section

"The comment preset (#393, ADR 0065)": Prose's two lists and the file's
sha256; the recorded differences (attributes per element, so `href` on
`p` is lost; 4 schemes against Loofah's 27; `rel`/`target` written, not
`gsub`bed, with the two `gsub` faults; elements with non-text content
dropped where Rails' scrubber keeps their text; headings kept, parity);
what `removals(in:)` reports for `rel`/`target`; why Commonmarker's
`unsafe: false` cannot be counted on in the port (the three
`HTMLFormatter` lines, with the commit); what Markdown shapes lose
(images, tables, `h4`–`h6`, code language, task checkboxes, `ol start`,
asides). Say for each upstream claim whether it was read or run; cite the
existing "Which parser Prose uses" section instead of re-deriving it.
Update "Independent checks" with the new counts. State plainly that the
html5lib oracle was **not** run for the comment preset.

## Non-Goals

- No Markdown renderer, no swift-markdown dependency, no line-break
  matching (`hardbreaks`): that is #399 / draft 11, in prose-swift.
- No public `Policy` type, no `HTMLSanitizer(policy:)`, no
  `allowedTags:`; the internal init stays internal.
- No heading demotion, no `rel`/`target` for the rich-text policy, no
  change to `SanitizerURL` or the tokenizer.
- No renaming of the existing allowlist statics and no restructuring of
  the tables into one two-column table; add the comment tables beside
  them.
- No change to any existing corpus `expected`, fidelity golden, or
  property floor.
- No update mode for the corpus or the golden.
- No extension of `tools/review/sanitizer-oracle/` to the comment grammar.
  Suggest a follow-up issue (review-time tool, needs network for its
  venv); the audit records that it was not run.
- No edit to ADR 0065 or ADR 0031 by the implementer.
- No spam or link-count rules, no caching of rendered comments.

## Risks

- **Fixed point with added attributes.** The preset is the first rule
  that writes bytes the input did not hold. The fixed-value rule (equal
  ⇒ silent, never copied) is what keeps `sanitize` idempotent and
  `removals(in: output)` empty; the property run over 40,000 generated
  inputs and 650+ corpus inputs is the proof. If it fails, fix the
  serializer, never the checker or an `expected`.
- **Two readings must stay independent.** The checker's comment lists
  are typed again from the ADR, not read from `SanitizerAllowlist`.
- **Shared call sites.** `rule(forElement:)`/`rule(forAttribute:on:)`
  lose their old signatures; `SanitizerPropertyTests` uses both. A
  default argument would hide a missed call site, so there is none.
- **`fidelity/` directory pin.** A comment golden placed inside
  `Fixtures/fidelity/` fails `caseCount` and would be run against the
  post preset.
- **JSONL.** `load` splits on `"\n"`; write newlines inside inputs as
  `\n` escapes. A raw CR LF would be one `Character` and not split.
- **Hand-derived expectations.** The table and golden rules above were
  derived by reading the code, not by running the preset (it does not
  exist yet). Where a run disagrees, decide from ADR 0065 which side is
  wrong before changing either.
- **The ADR's "14".** Reviewers comparing tests to the ADR will see 15;
  the PR body must say so first.

## Complexity Assessment

medium — the design is done (ADR 0065) and the source change is small and
confined to three files; the bulk is hand-checked fixtures, a second
checker grammar and property coverage, which need care but hold no
unknowns.
