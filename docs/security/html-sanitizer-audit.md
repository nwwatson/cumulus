# HTMLSanitizer audit (#16, ADR 0031)

This records how `HTMLSanitizer`'s allowlist (`Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift`)
compares with what Prose runs today, and what Prose content loses in the
move. Written 2026-12-04 for issue #16. Updated 2026-12-16 for #443 (ADR
0075: attachments, tables, and the M5 writer re-audit, in
[M5 re-audit](#m5-re-audit-443-adr-0075)).

`SanitizerAllowlistAuditTests` turns the tables below into executable checks
against the vendored lists in `Tests/CumulusViewTests/Sanitizer/Fixtures/upstream/`.
If the allowlist changes and these tables do not, that suite fails. The
fixtures' README gives each gem's sha256 and the exact lines each list was
copied from.

**Status of acceptance criterion 5 (export round-trip): NOT APPLICABLE.**
Prose never ran in production, so no real export can exist. The test exists
and passes against prose-swift's hand-written fixture. See
[Export round-trip](#export-round-trip).

## Sources

All four gems are the versions in prose-rails' `Gemfile.lock`, downloaded
from rubygems.org and checked against their sha256 (fixtures README). Paths
below are inside each unpacked gem. Nothing was run under Rails; every
statement here comes from reading source.

| Source | Version | What was read |
|---|---|---|
| rails-html-sanitizer | 1.7.1 | `lib/rails/html/sanitizer.rb`, `lib/rails/html/scrubbers.rb` |
| loofah | 2.25.2 | `lib/loofah/html5/safelist.rb` |
| actiontext | 8.1.3.1 | `app/helpers/action_text/content_helper.rb`, `lib/action_text/attachment.rb`, `lib/action_text/content.rb`, `lib/action_text/engine.rb`, `app/models/action_text/rich_text.rb` |
| lexxy | 0.9.32 | `lib/lexxy/engine.rb`, `app/assets/javascript/lexxy.js` |
| railties | 8.1.3.1 | `lib/rails/application/finisher.rb` (boot order), `lib/rails/application/configuration.rb` (`load_defaults`) |
| nokogiri | 1.19.4 (`ruby` platform `.gem`, sha256 `50c95161…`; the lockfile pins only native builds of the same version) | `lib/nokogiri/html4/document_fragment.rb`, `lib/nokogiri/version/info.rb`, `ext/nokogiri/gumbo.c`, `ext/nokogiri/xml_node.c`; the bundled `ports/archives/libxml2-2.13.9.tar.xz`: `SAX2.c` |
| prose-rails | working tree, 2026-12-04 | `config/initializers/action_text.rb` (sha256 `533f28f3…`), `config/application.rb`, `app/views/posts/show.html.erb`, `app/services/toc_extractor.rb`, `app/views/youtube_videos/_youtube_video.html.erb` |

## What Prose's effective list is

1. **Rails' defaults.** `rails-html-sanitizer` `lib/rails/html/sanitizer.rb`
   line 83 `DEFAULT_ALLOWED_TAGS` (43 tags) and line 130
   `DEFAULT_ALLOWED_ATTRIBUTES` (`abbr alt cite class datetime height href
   lang name src title width xml:lang`). Lines 152–153 copy them into each
   safe-list sanitizer class's `allowed_tags`/`allowed_attributes`.
2. **Action Text's additions.** `app/helpers/action_text/content_helper.rb`
   line 9 makes the default sanitizer `Rails::HTML4::Sanitizer.safe_list_sanitizer`
   (libxml2's HTML4 parser). `lib/action_text/engine.rb` lines 89–94 swap
   it for `sanitizer_vendor.safe_list_sanitizer` when that is configured,
   and Prose configures it: see [Which parser Prose
   uses](#which-parser-prose-uses). Lines 68–74 add `action-text-attachment` (`lib/action_text/attachment.rb`
   line 22), `figure`, `figcaption` and `ActionText::Attachment::ATTRIBUTES`
   (line 24: `sgid content-type url href filename filesize width height
   previewable presentation caption content`).
3. **Prose's initializer.** `config/initializers/action_text.rb`, in
   `after_initialize`, sets the two lists to Rails' defaults plus the
   attachment tag, `figure`, `figcaption`, `iframe`, the attachment
   attributes and `frameborder allowfullscreen allow loading`.
4. **The TOC's second pass.** `app/views/posts/show.html.erb` line 51
   sanitizes the TOC-anchored body again with `id` added to both lists. So
   `id` survives on any element there, not only headings.

ADR 0031's list is Rails' 43 tags plus `figure` and `figcaption` (45), with
`iframe` admitted only through an `Embed`. ADR 0075 adds the eight table
elements for every rich-text caller, and `action-text-attachment` for a
sanitizer with attachment kinds. ADR 0093 adds `s` and `u` for every
rich-text caller.

## Differences from Prose

### Elements

| Element | Prose | Ours | Why |
|---|---|---|---|
| `action-text-attachment` | kept, with its content and every `ATTRIBUTES` name | without attachment kinds (`HTMLSanitizer()`, `.comment`): stripped, text kept, as in M2. With kinds (`HTMLSanitizer(attachments:)`): kept **emitted empty** when its reference is usable, with decision 2's subset (`sgid content-type url caption alt filename filesize width height presentation`); otherwise dropped with its content | ADR 0075 decisions 1–3: the body stores a reference; `RichText` expands it at render. |
| `table thead tbody tfoot tr th td caption` | **stripped** in production (Prose's initializer overwrites Lexxy's widening) | kept, with `colspan`/`rowspan` on `th`/`td` | ADR 0075 decision 8 (owner, 2026-12-15): ours is wider than production Prose on purpose. `colgroup` and `col` stay stripped. |
| `s`, `u` | **stripped**, text kept: neither is in Rails' 43 tags or Prose's additions | kept in rich text, stripped from comments | ADR 0093 (owner, 2026-12-23): ours is wider than Prose on purpose. Neither takes an attribute beyond `class title lang`. |
| `iframe` | any `src` whose scheme is one of Loofah's 27 | only `https://www.youtube.com/embed/<id>` through `Embed` | Decision 2b. Prose admits an iframe from any host. |
| `script`, `style` | **text kept**: `PermitScrubber#scrub_node` (`lib/rails/html/scrubbers.rb` lines 103–109) replaces a disallowed node with its children | dropped with their content | Decision 2. Rails' output is still inert (the text is escaped), but a script's source appearing as body text is not useful. |
| `noscript`, `template`, `textarea`, `title`, `xmp`, `noembed`, `noframes`, `object`, `select` | children kept | dropped with content | Decision 2 / mXSS: these change how a parser reads what follows. |
| `svg`, `math` | dropped with content, except HTML that breaks out of foreign content (below) | dropped with content | Ours is the stricter side. Corrected after the PR #237 review; see the next section. |

### Which parser Prose uses

The review of PR #237 pointed out that the `svg`/`math` row above
depended on the parser, and that libxml2's HTML4 parser probably does not
namespace foreign elements. Read from source, not run:

- **Prose runs the HTML5 sanitizer, not the HTML4 one.** prose-rails'
  `config/application.rb` line 12 is `config.load_defaults 8.1`. In
  railties' `configuration.rb`, 8.1 loads 8.0 (line 344), 8.0 loads 7.2
  (line 336), 7.2 loads 7.1 (line 323), and the 7.1 defaults set
  `action_text.sanitizer_vendor` and `action_view.sanitizer_vendor` to
  `Rails::HTML::Sanitizer.best_supported_vendor` (lines 315 and 320).
  rails-html-sanitizer's `sanitizer.rb` lines 7–15 make that
  `Rails::HTML5::Sanitizer` when `Loofah.html5_support?`, which loofah's
  `loofah.rb` lines 7–13 make true for Nokogiri above 1.14.0 with
  `uses_gumbo?` (nokogiri `version/info.rb` lines 211–213: true wherever
  libxml2 is used, so on CRuby). Action Text's `engine.rb` lines 89–94 then
  install `Rails::HTML5::SafeListSanitizer`, and the TOC pass's `sanitize`
  helper uses the Action View vendor, also HTML5.
- **Under HTML5, Rails prunes `svg` and `math`.** nokogiri's `gumbo.c`
  lines 186–198 give every element gumbo puts in the SVG or MathML
  namespace an XML namespace. rails-html-sanitizer's `scrubbers.rb` line
  106 then removes such a node with its children instead of keeping them.
  The HTML Standard's rules for foreign content move some HTML start tags
  (`<p>`, `<b>`, `<div>`, …) out of `svg`/`math` before the scrubber sees
  them, so in `<svg><p>x</p></svg>` Rails keeps `<p>x</p>`. That
  breakout follows from the spec gumbo implements; it was not run.
- **Under HTML4 the prune would not fire.** If the vendor were HTML4
  (`load_defaults` below 7.1, or no gumbo), Nokogiri's HTML4 fragment
  (`html4/document_fragment.rb` line 158) is parsed by libxml2 with
  `ctxt->html` set, and libxml2 2.13.9's `SAX2.c` `xmlSAX2StartElement`
  resolves namespaces only when `!ctxt->html` (line 1570). The element's
  `ns` stays NULL, so Nokogiri's `namespace` is nil (`xml_node.c` lines
  1372–1376), `scrub_node` takes the default `prune: false` path
  (`scrubbers.rb` lines 52–54, 106–108), strips the `svg` tag and keeps its
  children. That is the case the review describes, but it is not the
  configuration Prose runs.

Ours drops `svg` and `math` with everything up to the matching end tag,
breakout or not. Rails keeps the children (HTML4) or the breakout content
(HTML5); ours keeps neither. Under either parser, ours is the stricter
side.

### Attributes

| Attribute | Prose | Ours | Why |
|---|---|---|---|
| `abbr` | global | dropped | Not in decision 2's per-element table. No Prose body uses `<td abbr>`; `td` is kept since ADR 0075, `abbr` still is not. |
| `name` | global | dropped | Decision 2: DOM clobbering. Old `<a name>` anchors lose their name. |
| `xml:lang` | global | dropped | `lang` covers it. |
| Action Text's `ATTRIBUTES` (`sgid content-type url href filename filesize width height previewable presentation caption content`) | global | on `action-text-attachment` only (its own table; `class title lang` do not apply): **kept** `sgid content-type filename filesize width height presentation caption`, plus `url` on a remote image (no `sgid`) and Lexxy's `alt`; **dropped** `href previewable content`, `url` on a referenced attachment, and Lexxy's `data-sgid data-direct-upload-id` | ADR 0075 decision 2. `content-type` is required, `type/subtype` from `[a-z0-9.+-]` (at most 127 bytes), or exactly `image/*` (amendment 2026-12-16); `presentation` exactly `gallery`; `filesize`, `width`, `height` digits; `url` the `img src` rule. `SanitizerAllowlistAuditTests.attachmentAttributeSubset` checks it. |
| `colspan`, `rowspan` | not in Prose's list | on `th` and `td`: 1 to 4 digits, at most 1000 | ADR 0075 decision 8. |
| `href`, `src`, `cite`, `alt`, `width`, `height`, `datetime` | **global**, on any element | only on the elements decision 2 lists (`a href`; `img src alt width height`; `blockquote/del/ins cite`; `del/ins/time datetime`; `iframe` attributes) | Decision 2 narrows each attribute to the elements it means something on. |
| `width`, `height`, `frameborder` | any value | digits only | Decision 2 (`frameborder` digits-only is this implementation's reading; the ADR is silent). |
| `loading` | any value | `lazy` or `eager` | Decision 2. |
| `allow` | any value | narrowed to the YouTube partial's seven tokens | Decision 2b. |
| `id` | not in the initializer; any value on any element in the TOC pass | `h2`–`h4` only, and only `^[a-z0-9]+(-[a-z0-9]+)*$` | Decision 3. `TocExtractor#generate_id` (`app/services/toc_extractor.rb` line 41) produces only that pattern. |
| `style`, every `data-*`, every `on*` | dropped | dropped | Same. Rails drops `data-*` because an explicit attribute list is set (`scrub_attribute?`, `scrubbers.rb` line 91). |

### URL schemes

Loofah's `ACCEPTABLE_PROTOCOLS` (`lib/loofah/html5/safelist.rb` lines
988–1016) has **27** schemes: `afs aim callto data ed2k fax ftp gopher http
https irc line mailto modem news nntp rsync rtsp sftp sms ssh tag tel
telnet urn webcal xmpp`. ADR 0031 said "about 25"; the count is 27.

Ours: `http https mailto tel` for `href` and `cite`; `http https` for
`img src`; the `Embed` rule for `iframe src`. Every other scheme, including
`data`, is dropped. The URI attributes are a subset of Loofah's
`ATTR_VAL_IS_URI` (lines 582–592).

### What `removals(in:)` reports

Rails has no analogue: Loofah's scrubbers do not report what they drop.
Ours promises that `[]` means nothing was lost, so one case the review of
PR #237 found is reported too. A start or end tag that the end of input cuts
off (`keep <p title="oops>rest`, `<img src=x onerror=alert(1)//`) swallows
everything after it. The bytes are dropped, as the HTML Standard's "EOF in
tag" rule drops them, and the loss is reported as `.element(name)` for the
cut tag's name. When the input was over 4 MiB, the cut is the truncation's
and `.truncated` alone reports it. No `Removal.Kind` case was added. Both
examples are in `regressions.jsonl`, and `HTMLSanitizerTests` pins their
removals.

## Lexxy

### Lexxy versus Prose's initializer (reasoned from source, not run)

Lexxy's `lib/lexxy/engine.rb` lines 52–62 (initializer `lexxy.sanitization`)
register an `on_load(:action_text_content)` hook. It reads the current
lists through `sanitizer_allowed_tags`/`sanitizer_allowed_attributes` (which
return `allowed_tags` if set, else the defaults) and adds `video audio
source embed table tbody tr th td` and `controls poster data-language style
value start`. The hook fires when `ActionText::Content` loads
(`lib/action_text/content.rb` line 198).

Prose's initializer instead **assigns** the lists from Rails' class-level
defaults, ignoring whatever is already there, in `after_initialize`.

- **Production (eager loading).** railties' `finisher.rb` runs
  `:eager_load!` (line 76) before `:finisher_hook` (lines 92–93, which runs
  `after_initialize`). Eager loading loads `ActionText::RichText`, whose
  `serialize :body, coder: ActionText::Content` (`rich_text.rb` line 39)
  loads `Content` and fires Lexxy's hook first. Prose's assignment then
  replaces Lexxy's lists. **So production Prose strips Lexxy's tables,
  `data-language`, `style`, `value` and `start` today.**
- **Development (lazy loading).** `after_initialize` runs first, so
  `allowed_tags` is already Prose's list when `Content` first loads. Lexxy's
  hook reads that list through `sanitizer_allowed_tags` and adds to it, so
  both survive: tables **and** `iframe`. The plan expected the opposite
  (`iframe` stripped in development); reading `content_helper.rb` lines
  68–69, `allowed_tags ||` returns the list Prose set, so this audit
  records that development keeps both. Nothing loaded `Content` during
  boot in what was read, but an initializer that touches it would flip
  this.

Either way the production behaviour, which is what Prose's published posts
went through, already drops tables and the Lexxy attributes. ADR 0031 drops
them too, so for production content these are not new losses.

### Lexxy's client-side DOMPurify configuration

`app/assets/javascript/lexxy.js` line 7843 `ALLOWED_HTML_ATTRIBUTES` (`alt
class contenteditable href src style title`), line 7850
`DEFAULT_TAG_ATTRIBUTES` (`img`: `width height`), line 7909 `FORBID_ATTR`
(`data-controller data-action`). We keep all of them except
`contenteditable` (editor state) and `style`, and never keep either
forbidden attribute.

### What Lexxy emits, and what survives

The fidelity goldens (`Tests/CumulusViewTests/Sanitizer/Fixtures/fidelity/`)
are built from lexxy.js 0.9.32's export code (no captured editor output
exists in any repo) and pin each of these:

| Lexxy output | Where in lexxy.js | Result |
|---|---|---|
| Headings, paragraphs, `dir="ltr"` | Lexical element export | Tags kept; **`dir` dropped** |
| `h2`–`h4` `id` | (Prose's TOC pass) | Kept when it matches decision 3; others dropped |
| `<ol start>`, `<li value>` | line 16905 | **Numbering lost** |
| Checklist items: `role="checkbox"`, `aria-checked`, `tabindex` | ListItem export | **Checked state lost**; the items stay as plain `li` |
| `class="lexxy-nested-listitem"` and other theme classes | lines 11100–11114 | Kept (`class` is global) |
| Code block `<pre data-language spellcheck>` | lines 11468, 16760, 20007 | `pre` kept; **`data-language` and `spellcheck` dropped** |
| `style="white-space: pre-wrap;"` and highlight colours | `exportTextNodeDOM` line 15788, `unwrapSpans` line 15831 | **Every `style` dropped**; `mark` kept, colour lost |
| `<s>`, `<u>` | text format export | **Tags stripped**, text kept |
| Tables in `<figure class="lexxy-content__table-wrapper">` | line 16131 | `figure` and the table structure kept (ADR 0075); **`colgroup`/`col` and cell `style` lost** |
| `<action-text-attachment>` (uploads, pasted images, embeds) | lines 10414–10430, 10313–10327, 9584–9592 | with attachment kinds: kept as a reference, emitted empty (ADR 0075 decision 2); `content`, `previewable`, `data-*` lost and re-added by `RichText.editorHTML` |
| Gallery `<div class="attachment-gallery attachment-gallery--N">` | lines 13304–13308, 13362–13364 | kept (`div` and `class`) |
| Links with `target`/`rel` | link export | `href` and `title` kept; **`target` and `rel` dropped** |
| `video`, `audio`, `source`, `embed` | engine.rb additions | Not in decision 2's list; `embed` dropped, the others stripped |

### Planned losses

Each needs an ADR that extends 0031 before it can come back:

- a table's `colgroup` and `col` (Lexxy's column widths, all `style`);
  the table itself is kept since ADR 0075;
- `data-language`, `data-highlight-language` and `spellcheck` on code
  blocks;
- every `style`, including highlight colours;
- `ol start` and `li value` numbering;
- `dir`;
- `target` and `rel` on links;
- `<s>` and `<u>` (text kept);
- checklist `role`, `aria-checked` and `tabindex`.

`action-text-attachment` left this list in #443: it is kept as a reference
under a sanitizer with attachment kinds (ADR 0075).

## #218: the editor-feature check

The admin posts port (#218) saves its body through `HTMLSanitizer.post`
(the YouTube embed) on create and update. Its editor is a `<textarea>` of
HTML in M2, not Lexxy (#218's decision 4), so no editor adds these
attributes unasked; the check asks what a body written the way Lexxy
writes it would lose.

prose-swift's `Tests/AppTests/Fixtures/editor-features/body.html` uses each
feature in M2's scope, shaped like the fidelity inputs above.
`PostSanitizerTests` pins its `removals(in:)` exactly, in document order,
so a new loss or a newly allowed attribute fails the test:

| Feature | Removed |
|---|---|
| headings | `dir` on `h2` and `p` |
| lists | `start` on `ol`; `value` on each `li` |
| code blocks | `spellcheck`, `data-language`, `data-highlight-language` on `pre`; `style` on inline `code` |
| links | `target`, `rel` |
| images | nothing on the `figure` or `img`; `style` on `em` in the caption |
| YouTube embed | nothing |
| tables | `table`, `colgroup`, `col` (twice), `tbody`, `tr`, `th`, `td` (text kept). *2026-12-16: this row describes M2. Since ADR 0075 (#443) only `colgroup`, `col` and cell `style` are removed; prose-swift's `PostSanitizerTests` and README change when it next takes cumulus master.* |

Every removal is a planned loss (above). `data-highlight-language`,
`spellcheck`, `colgroup` and `col` were removed before this check too, but
the list did not name them; it does now. No allowlist addition was made
and no `extends 0031` record was written. Each one is a security decision
that should arrive with the editor that needs it (the Lexxy issue filed
from #218).

The visible cost in M2: a table an admin types is flattened, and its
cells' text is run together with nothing between (`<td>a</td><td>b</td>`
becomes `ab`). prose-swift's README says so.

## The comment preset (#393, ADR 0065)

`HTMLSanitizer.comment` is the second closed policy: Prose's
`sanitize_markdown`, for the HTML a Markdown renderer makes from a
visitor's comment. Written 2026-12-15 for issue #393. Its tables sit beside
the rich-text ones in `SanitizerAllowlist.swift`;
`SanitizerAllowlistAuditTests.commentListIsProses` and
`commentIsNarrowerThanRichText` check them against
`Fixtures/upstream/prose-comments-helper.txt`.

### Prose's lists

Read from prose-rails at commit `c176ff7`, not run:

- `app/helpers/comments_helper.rb` (sha256 `41ddd063a435f9de…`), line 2:
  `ALLOWED_TAGS = %w[p strong em a code pre ul ol li blockquote br h1 h2
  h3 del]` (15 names); line 3: `ALLOWED_ATTRIBUTES = %w[href title]`;
  line 9: `sanitized.gsub(%r{<a\s}, '<a rel="nofollow noopener"
  target="_blank" ')`.
- `app/services/markdown_renderer.rb` (sha256 `7fdc0dab566bd91b…`):
  Commonmarker with `render: { unsafe: trusted, hardbreaks: true }` and
  `extension: { autolink: true, strikethrough: true }`.
  `app/models/comment.rb` line 27 calls it with the default
  `trusted: false`.
- `comments/_comment.html.erb` line 19 and `admin/comments/index.html.erb`
  line 30 call `sanitize_markdown(comment.rendered_body)` on every render.
- `Gemfile.lock`: commonmarker 2.10.0, rails-html-sanitizer 1.7.1,
  loofah 2.25.2. The sanitizer is the HTML5 one, as for rich text; see
  [Which parser Prose uses](#which-parser-prose-uses), which applies to
  the `sanitize` helper unchanged.

Ours keeps exactly the 15 elements, `title` on each and `href` on `a`.

### Differences from Prose

| What | Prose | Ours | Why |
|---|---|---|---|
| `href`, `title` | on any of the 15 elements (`attributes:` is global) | `title` on any; `href` on `a` only | ADR 0031 decision 2, kept by 0065. `<p href>` loses its `href`; nothing Commonmarker or swift-markdown emits puts `href` anywhere but `a`. |
| URL schemes | Loofah's 27 (`lib/loofah/html5/safelist.rb` lines 988–1016) | `http https mailto tel`, or none | 0065 decision 4: 0031's link rule, unchanged. |
| `rel`, `target` | added by a `gsub` on the sanitized string | written by the serializer on every kept `a`, first, as ` rel="nofollow noopener" target="_blank"` | 0065 decision 3. The `gsub` has two faults, both read from the regex, not run: it misses a bare `<a>` (the pattern needs whitespace after `a`), and it rewrites `<a ` inside an attribute value, which the ADR records Nokogiri's serializer leaving unescaped. Ours writes the pair whether or not `href` survived, and only on a tag (`comment-gsub-inside-attribute-value`, `comment-rel-target-bare-a`). |
| `script`, `style`, `noscript`, `iframe`, `textarea`, `template`, … | text kept: `PermitScrubber#scrub_node` keeps a disallowed node's children (see [Elements](#elements)) | dropped with content; `iframe` always, as the preset has no embeds | 0031 decision 2, reused. |
| `img`, `hr` | stripped; void, so nothing is left | the same | A Markdown image vanishes in both. |
| `h1`–`h3` | kept | kept | 0065 decision 5: parity. Demoting headings is rejected for now. |

### What `removals(in:)` reports for `rel` and `target`

An author `rel` or `target` on an `a` is never copied. If its value,
entity-decoded and ASCII-lowercased with nothing else changed, is exactly
`nofollow noopener` (for `rel`) or `_blank` (for `target`), it is what the
preset writes and is not reported. Any other value (`noopener nofollow`,
two spaces, an empty value, a NUL) is reported as
`.attribute(element: "a", name:)`. A repeated `rel` or `target` is reported
by 0031's first-occurrence rule. On any element other than `a`, both are
outside the list and reported. So `removals(in: sanitize(x).value)` stays
`[]`, which the property run checks.

### Why Commonmarker's `unsafe: false` cannot be counted on in the port

In Prose, Commonmarker with `unsafe: false` already replaces raw HTML with
a comment before `sanitize` sees it, so the sanitizer is a second filter.
The port renders Markdown with `swiftlang/swift-markdown`, whose
`Sources/Markdown/Walker/Walkers/HTMLFormatter.swift` was read at commit
`ea1d88b` (2026-12-15, sha256 `853c0a0d9954d386…`):

- line 103, `visitHTMLBlock`: `result += html.rawHTML`;
- line 255, `visitInlineHTML`: `result += inlineHTML.rawHTML`;
- line 269, `visitLink`: `result += " href=\"\(destination)\""`, with no
  escaping (`visitImage`, lines 241–251, does the same for `src` and
  `title`).

So a visitor's `<script>`, `<img onerror>` or `[x](a" onclick="…)` reaches
the sanitizer intact, and the preset is the only filter. The comment
corpus has one entry for each (`comment-html-block-script`,
`comment-inline-html-img-onerror`, `comment-destination-quote-onclick`,
`comment-image-title-onerror`, …). This was read, not run: Cumulus does not
depend on swift-markdown.

### What swift-markdown output loses

Pinned by `Fixtures/comment-fidelity/swift-markdown/` (hand-written in
`HTMLFormatter`'s shapes; its README lists each with its visitor):

- images (`img` is void and outside the list);
- tables: the tags go, cell text and newlines stay;
- `h4`–`h6`: text kept, tag gone;
- a code block's language (`class="language-…"` on `code`);
- task-list checkboxes (`input`), leaving the space after them;
- `ol start` numbering;
- `.parseAsides` asides (`aside data-kind`): text kept;
- a thematic break (`<hr />`).

swift-markdown's soft break is `\n` where Prose's `hardbreaks` writes
`<br />`. Matching Prose's line breaks is #399's job (M4 draft 11), not
this preset's.

## M5 re-audit (#443, ADR 0075)

ADR 0031 asked for a look-again before M5's writers (API tokens, MCP, AI,
attachments; `0031-html-sanitizer.md:369`) and at `class` before non-admin
writers (`:360-363`). ADR 0075 made the decisions; #443 built them. Both
look-agains are recorded as done in ADR 0031.

### Every HTML writer in M5, and its preset

| Writer | Path into a body | Preset on save |
|---|---|---|
| Admin and writer, Lexxy (#255) | form → model `apply` | prose-swift's `HTMLSanitizer.post`: `HTMLSanitizer(embeds: [.youTube], attachments: [.blob, .remoteImage, .xPost, .youTubeVideo])` |
| REST API (#463) | Markdown → swift-markdown `HTMLFormatter` (raw HTML passes, see [the comment preset](#why-commonmarkers-unsafe-false-cannot-be-counted-on-in-the-port)) → model `apply` | `.post`. Raw HTML is kept, as in Prose (`trusted: true`); the same sanitizer stands behind the editor and the API. A raw `<action-text-attachment>` is held to decision 2 and can reach only what the render-time expansion resolves. |
| MCP (#464) | same converter, same save path | `.post` |
| AI (#466) | not a body writer: the chat streams escaped text into a drawer; the featured-image job writes a file | none needed; AI text an author pastes into Lexxy is saved like any edit |
| Newsletters | `Newsletter.apply` (`Newsletter.swift:197`) | `.post`, unchanged |
| X oEmbed HTML (draft 25, #452) | fetched once, stored as `XPost.embedHTML` | `HTMLSanitizer()` (the rich-text policy with no knobs), not a third preset |
| Attachment and embed pastes (#452, #255) | editor → stored `<action-text-attachment sgid="<kind>:<id>">` | `.post`; expanded at render by an app closure (`RichText`) |
| Comments (M4) | visitor Markdown | `HTMLSanitizer.comment`, unchanged (ADR 0065); it never keeps an attachment, a table or an iframe (`commentPresetIgnoresAttachments`) |

There is one body preset for every writer (owner decision 2, draft 36).
#463 and #464 must save through the model's `apply`, never set `bodyHTML`
any other way.

### The attachment reference and where authority is checked

The stored reference `sgid="<kind>:<id>"` is **not signed** (ADR 0075
decision 2; ADR 0041 rules out tokens that never expire). The sanitizer
checks only its shape: a kind the app listed, and an id of 1–64 bytes of
`[A-Za-z0-9_-]`. Whether the id names anything the page may show is the
render-time expansion's check: prose-swift's closure resolves only a public
file (a forged key, or an export's private key, resolves to nothing) or an
existing embed record, and `nil` renders nothing (`RichText`,
`forgedAttachmentRendersNothing`). A writer who types another record's id
gets nothing they could not already link to.

The element is emitted empty. Its content, `content`, `href`,
`previewable`, every `data-*`, `on*`, `class`, `style` and `id`, and `url`
on a referenced attachment are dropped and reported. An unterminated
element swallows the rest of the body, unreported when it is kept, as an
`iframe`'s content is (corpus `attachment-unterminated-swallows-rest`).

### `class`

`class` stays global (ADR 0075 decision 8, owner 2026-12-15). Lexxy's
classes (`lexxy-*`, `code-token__*`, `attachment*`) and Twitter's
`twitter-tweet` need it, and every writer is authenticated staff editing
their own posts. The overlay risk ADR 0031 named (a Tailwind `fixed
inset-0 z-50` in a body) is contained by the page, not the sanitizer:
prose-swift's body container gets `contain: paint`, to be checked against
full-bleed figures in #450/#255 (ADR 0075 named check 4). The
`attachment` element itself takes no `class`.

### Recorded divergences from Prose

- **`data-conversation` on the X embed is dropped.** Prose's
  `_x_post.html.erb` keeps it; ADR 0031's rule against `data-*` stands
  without exception, and Prose never asks for `hide_thread`, the only
  thing that writes it (ADR 0075 decision 6; live check in #452). The
  `x-oembed` golden pins it, with `dir` and the `widgets.js` script.
- **Tables are kept**, which production Prose strips (above).
- **A forged or missing attachment renders nothing**, where Rails renders
  "☒".
- **`srcset`, `sizes` and `decoding` are never stored**: a component writes
  them at render from stored files (ADR 0075 decision 5;
  `srcsetSizesDecodingNeverStored`).
- **`image/*` is accepted as a content type**, for Lexxy's pasted images
  (`lexxy.js:10322`; ADR 0075 amendment 2026-12-16). No other `type/*` is.

### The threats and their tests

| # | Test |
|---|---|
| T1 forged reference | `RichTextTests.forgedAttachmentRendersNothing`; the private-file half is prose-swift's (#450) |
| T2 unknown kind | `HTMLSanitizerAttachmentTests.referenceGrammar`; corpus `attachment-kind-*` |
| T3 `content` | `attachmentContentCannotSmuggleHTML`; corpus `attachment-content-*` |
| T4 nesting | `emittedEmpty`; corpus `attachment-nested*`, `attachment-inside-link` |
| T5 URL sinks | `remoteImage`; corpus `attachment-url-*`, `attachment-href-*` |
| T6 Hotwire | `attachmentAttributeAllowlist`; corpus `attachment-hotwire-*`; `x-oembed` golden |
| T7 oEmbed script | `x-oembed` golden under `HTMLSanitizer()`; corpus `attachment-oembed-script` |
| T8 iframe hosts | `HTMLSanitizerTests.refusedIframe`, `keptIframeLosesSrcdoc`; corpus `attachment-iframe-*` |
| T9 API Markdown | prose-swift's converter (#463); the sanitizer half is the existing corpus |
| T10 figure link | corpus `attachment-figure-link` |
| T11 caption | `RichTextTests.captionIsEscaped`; corpus `attachment-caption-*` |
| T12 grammars | `contentTypeAndValueGrammars`; `HTMLSanitizerTests.spans`; corpus `attachment-grammar-*` |
| T13 tables | `HTMLSanitizerTests.tableAttributes`; corpus `attachment-table-*` |
| T14 kinds off | `attachmentPayloadKindsOff`, `kindsOffIsUnchanged`, `commentPresetIgnoresAttachments` |

### When to look again

Any new attachment kind, any new embed host, or any change of Lexxy
version: the fidelity goldens are pinned to Lexxy 0.9.32's built
`lexxy.js`, re-read for #443 on 2026-12-16 (sha256 in the fidelity
README).

## Independent checks

- **Corpus:** 624 cited payloads (OWASP 248, PortSwigger 189, mXSS 98,
  entity-obfuscated schemes 33, Hotwire 19, regressions 37), each checked
  inert by `CanonicalGrammarChecker`, a fixed point, and equal to its
  recorded output. Sources and licences are in the corpus README. Since
  #443 each also runs under the attachment preset (`SanitizerFixtures.post`)
  and gives the same output, except `regression-action-text-attachment`
  (recorded in the corpus README).
- **Attachment corpus (#443):** 87 payloads in `attachments.jsonl`, each
  checked inert under the rich-text grammar with attachment kinds, a fixed
  point, and equal to its recorded `SanitizerFixtures.post` output; each
  also runs through `HTMLSanitizer()`, `HTMLSanitizer(embeds: [youTube])`
  and `.comment`, where no attachment survives (T14).
- **Comment corpus:** 42 payloads in `comment.jsonl`, each checked inert
  under the comment grammar, a fixed point, and equal to its recorded
  `HTMLSanitizer.comment` output. The 624 payloads above also run through
  `HTMLSanitizer.comment` (inert under the comment grammar, a fixed point,
  no removals in the output; no per-entry expectation).
- **Properties:** 20,000 generated inputs plus the corpus, with and
  without the YouTube embed and with nesting capped at 1 and 2:
  idempotent, canonical grammar, only allowlisted names under the
  sanitizer's own tokenizer, no removals in output, output at most 4 MiB.
  The generated run also asserts its own coverage: the depth limit is
  reached at least 4,000 times (8,915 measured; 8,919 on 2026-12-16 once
  tables were kept) and a heading `id` survives at least 2,000 times
  (4,558 measured).
- **Attachment properties (#443):** the same properties for
  `SanitizerFixtures.post` and for it with nesting capped at 1 and 2,
  checked with the rich-text grammar plus the attachment kinds, over 40,000
  generated inputs (the 20,000 above and 20,000 from a fragment list
  extended with the attachment element, its attributes, values and whole
  tags, and table tags) and over every corpus payload. A kept attachment
  element appears in at least 2,800 outputs (5,740 measured, 2026-12-16). A
  64-byte limit is checked over 2,000 inputs.
- **Comment properties:** the same properties for `HTMLSanitizer.comment`
  and comment sanitizers with nesting capped at 1 and 2, checked with the
  comment grammar, over 40,000 generated inputs (the 20,000 above and
  20,000 more from a fragment list extended with `rel`, `target` and the
  fixed pair) and over all 666 corpus payloads; every rich-text sanitizer
  also runs over the 42 comment payloads. The fixed pair is written in at
  least 4,000 outputs (7,953 measured, 2026-12-15). A comment sanitizer at
  a 64-byte limit is checked over 2,000 inputs.
- **html5lib oracle** (`tools/review/sanitizer-oracle/`, review time only):
  `parsed=20624 outputs-with-findings=0` on 2026-12-15 at commit `24d57e8`
  (the corpus has grown to 624 entries since the tool was added at
  `bf3b94b`, which recorded 20,622 in `baseline.txt`). For
  `HTMLSanitizer.comment` (`--preset comment`, the ADR 0065 grammar plus the
  exact `rel="nofollow noopener" target="_blank"` pair on every `a`):
  `links-checked=10444` and `parsed=40666 outputs-with-findings=0`, run on
  2026-12-15 at commit `24d57e8` (`Sources/` unchanged from `f3b723b`)
  over the 42 comment corpus payloads, the 624 main corpus payloads and the
  two 20,000-input generated sequences. Recorded in
  `tools/review/sanitizer-oracle/baseline-comment.txt`.
  Re-run on 2026-12-16 for #443 (master `e898a5e` plus the #443 working
  tree; the oracle's rich-text grammar now includes tables and
  `colspan`/`rowspan`): rich text `parsed=20624 outputs-with-findings=0`;
  comment unchanged, `links-checked=10444` and `parsed=40666
  outputs-with-findings=0`; and the new `--preset attachments`
  (`SanitizerFixtures.post`, decision 2's element grammar, the element
  required to be empty) over the 87 attachment payloads, the 624 corpus
  payloads and the two 20,000-input sequences: `attachments-checked=5649`
  and `parsed=40711 outputs-with-findings=0`. Recorded in `baseline.txt`
  and `baseline-attachments.txt`. html5lib builds the table tree (foster
  parenting included) and found no element or attribute the allowlist does
  not permit.

## Export round-trip

**Criterion 5 is not applicable** (decided 2026-12-04, #236 closed as not
planned). The test is kept and still runs when given an export.

`ProseExportRoundTripTests` reads `CUMULUS_PROSE_EXPORT_DIR` and expects
`removals(in: content_html)` to be empty, with the YouTube embed, for every
record in `posts.jsonl` and `pages.jsonl`, naming the slug of any that is
not. When the variable is unset it skips.

No real Prose export exists: its database has no content to export yet
(`docs/demos/m1/README.md`). The only export-shaped data is
prose-swift's `Tests/AppTests/Fixtures/prose-export/`, which was
**hand-written** for the importer's tests and is not a real export.

Fixture run, 2026-12-04: prose-swift `6945fce` (fixture last changed at
`ea15a77`; `posts.jsonl` sha256 `42a642a8…`, `pages.jsonl` sha256
`1a5173e9…`). 3 posts and 1 page, **0 removals**. This shows the test runs;
it says nothing about real Prose content.

With no existing content to carry over, the loss this criterion guarded
against cannot happen in M2. If M5's import of real Prose content (#122,
PRD §5) goes ahead, run this test against that export before cutover. The same concern now applies to posts
written through the Swift admin: Lexxy output the allowlist drops (tables,
above) would be stripped on save. That check belongs to the admin posts
port (#218), which saves a post using each editor feature. It expects
either `removals(in:) == []` or only removals listed above as planned
losses (tables, for one). Any other removal is a gap to raise against
ADR 0031.

2026-12-16 addendum: #476 deleted the importer, the `prose:export` script
and prose-swift's `Tests/AppTests/Fixtures/prose-export/`. The fixture run
above is history. `ProseExportRoundTripTests` stays, but it stays skipped
unless an export is restored from git history. The earlier sentence about
running the test if M5 imports real content no longer applies (#476).
