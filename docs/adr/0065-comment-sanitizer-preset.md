# 0065 — `HTMLSanitizer.comment`: a second, closed preset for visitor-written Markdown

**Status:** accepted · 2026-12-15 · extends 0031 (the HTML sanitizer); serves
#393, blocks #399

ADR 0031 built one sanitizer policy (rich text, with an `embeds` knob) and
said: "M4's comments need a smaller list (Prose's `sanitize_markdown`). That
is when a second preset is designed, from that code." This is that design.

## Pulling need (M4)

M4's acceptance line is that comment flows work without full page loads
(#399). A comment body is Markdown typed by a visitor, not an admin. It is
the first HTML on the site that non-admins write, so it is the sanitizer's
hardest input.

Prose renders a comment in two steps:

```ruby
# app/models/comment.rb
def rendered_body
  MarkdownRenderer.to_html(body)   # Commonmarker, render.unsafe: false,
end                                # hardbreaks, autolink, strikethrough

# app/helpers/comments_helper.rb
ALLOWED_TAGS = %w[p strong em a code pre ul ol li blockquote br h1 h2 h3 del].freeze
ALLOWED_ATTRIBUTES = %w[href title].freeze

def sanitize_markdown(html)
  sanitized = sanitize(html, tags: ALLOWED_TAGS, attributes: ALLOWED_ATTRIBUTES)
  sanitized.gsub(%r{<a\s}, '<a rel="nofollow noopener" target="_blank" ').html_safe
end
```

`comments/_comment.html.erb` and `admin/comments/index.html.erb` call
`sanitize_markdown(comment.rendered_body)` on every render. Rails' versions
are pinned in Prose's `Gemfile.lock`: commonmarker 2.10.0,
rails-html-sanitizer 1.7.1, loofah 2.25.2.

The port renders Markdown with `swiftlang/swift-markdown`. That is a
prose-swift dependency, recorded in M4 draft 11; Cumulus's graph does not
change. swift-markdown's `HTMLFormatter` passes inline and block HTML
through verbatim, where Commonmarker with `unsafe: false` replaced it with
a comment. It also interpolates a link's destination into `href="…"`
without escaping it. (Read from `HTMLFormatter.swift` on `main`,
2026-12-15: `result += html.rawHTML`, `result += inlineHTML.rawHTML`,
`href="\(destination)"`.) So in the port the sanitizer is the only filter
between a visitor's `<script>` or `[x](a" onclick=…)` and the page. It must
hold on its own.

Two differences in shape matter to the port, not to this preset:
swift-markdown writes a soft break as `\n` where Prose's `hardbreaks`
writes `<br />`, and it writes no `title` on links. Matching Prose's
line breaks is draft 11's job (a formatter option or a walker in app
code).

## The surface

```swift
// prose-swift, app/models/Comment+Body.swift (app code)
import CumulusView
import Markdown   // swift-markdown, a prose-swift dependency

extension Comment {
    /// Prose's `sanitize_markdown(comment.rendered_body)`.
    var bodyHTML: SafeHTML {
        HTMLSanitizer.comment.sanitize(HTMLFormatter.format(body))
    }
}
```

```html
<!-- app/views/comments/_comment.html.swift -->
<div class="comment__body prose-comment">{{ comment.bodyHTML }}</div>
```

Framework addition, in `CumulusView`:

```swift
extension HTMLSanitizer {
    /// Visitor-written Markdown, rendered to HTML: Prose's
    /// `sanitize_markdown`. Keeps `p strong em a code pre ul ol li
    /// blockquote br h1 h2 h3 del`, `href` on `a`, `title` on any kept
    /// element, and gives every `a` `rel="nofollow noopener"` and
    /// `target="_blank"`.
    ///
    /// Rails analogue: `sanitize(html, tags: ALLOWED_TAGS, attributes:
    /// ALLOWED_ATTRIBUTES)` followed by a `gsub` adding `rel` and `target`.
    public static let comment: HTMLSanitizer
}
```

That is the whole addition. `sanitize(_:)`, `removals(in:)`, `Removal`
and `init(embeds:)` are unchanged. `.comment` has no embeds and no knob.

Where it runs: on render, from the stored Markdown, as Prose does. The
stored field is the Markdown `body: String`; there is no stored HTML to
make `SafeHTML`. This differs from posts (0031 cleans on save) because
here the source of truth is not HTML. Whether #399 caches the rendered
HTML is #399's decision; if it does, it stores this preset's output.

### Rails analogue and where we diverge

| Rails (Prose) | Cumulus | Why |
|---|---|---|
| `sanitize(html, tags:, attributes:)` with arrays | a named, closed preset `HTMLSanitizer.comment` | 0031's rule: no free-form allowlist, so no list is widened where a reviewer can't see it. A third preset is another `extends 0031` record. |
| `attributes:` applies to every listed tag | per element: `href` on `a` only, `title` anywhere | 0031 decision 2. Same output for anything Commonmarker or swift-markdown emits. |
| `gsub(/<a\s/, …)` on the sanitized string | `rel` and `target` written by the serializer as it emits each `a` | Nothing string-replaces after the gate. The `gsub` also misses a bare `<a>` and hits `<a ` inside an attribute value, which Nokogiri's serializer leaves unescaped. |
| Loofah's 27 protocols | `http`, `https`, `mailto`, `tel`, relative | 0031's link rule, reused unchanged. |

## Decisions

### 1. Spelling: a framework-defined static beside the rich-text init

`HTMLSanitizer.comment` is a `public static let` in CumulusView. The rich
text policy keeps its spelling, `HTMLSanitizer(embeds:)`, which the app
names (`.post`).

Inside, `HTMLSanitizer` gains an internal policy value: `.richText` or
`.comment`. `SanitizerAllowlist`'s tables gain a comment column. The
tokenizer, the URL check, the serializer and the limits (depth 256,
4 MiB) are shared, so the corpus that proves one proves most of the other.

No public initializer takes a policy, so an app cannot build a third
list. The name is `comment` because that is the only caller. It also fits
any Rails-style app whose visitors leave Markdown comments. If Prose's
author bio (`bio_html`, rendered with plain `sanitize` today) is ported,
it uses the rich-text init as Prose does, not this preset.

### 2. The list: Prose's, exactly, per element

**Elements kept** (contents kept), 15 names:

```
p strong em a code pre ul ol li blockquote br h1 h2 h3 del
```

`br` is the only void one. Every other element follows 0031's rules
unchanged:

- the content-is-not-text set (`script`, `style`, `svg`, `math`,
  `template`, `noscript`, `iframe`, …) is dropped with its content.
  `iframe` is always dropped: the preset has no embeds.
- `img` and `hr` are void, so stripping them leaves nothing. A Markdown
  image vanishes, as in Prose.
- anything else (`h4`, `table`, `span`, `div`, `turbo-frame`, …) loses its
  tag and keeps its text.

**Attributes:**

| Element | Attributes |
|---|---|
| any kept | `title` |
| `a` | `href` (0031's link URL rule), plus the fixed `rel` and `target` of decision 3 |

So `class` (swift-markdown's `language-swift` on `code`), `lang`, `id`,
`cite`, `datetime`, `style`, every `data-*` and every `on*` are dropped.
Prose drops them too.

### 3. Link attributes are written, not copied

Every kept `a` is written with `rel="nofollow noopener"` and
`target="_blank"` as its first two attributes, then its kept attributes in
source order. This matches Prose's output order. It applies whether or not
`href` survived, so `<a>` and `<a href="javascript:…">` get them too. They
are harmless without `href`.

An author's `rel` and `target` are never copied. On input:

- `rel` equal to `nofollow noopener` and `target` equal to `_blank`, after
  decoding and ASCII-lowercasing, are not reported by `removals(in:)`.
  They are what the preset would write. This keeps 0031's property that
  `removals(in: sanitize(x).value) == []`.
- any other `rel` or `target` value is reported as
  `.attribute(element: "a", name:)` and replaced.

The output is still canonical, so `sanitize` remains a fixed point.

### 4. `href` schemes: 0031's link rule

`http`, `https`, `mailto`, `tel`, or no scheme, checked after full entity
decoding as 0031 decision 2 says. `javascript:`, `data:`, `vbscript:` and
every entity- or whitespace-obfuscated form fail. A failing `href` is
dropped and the `a` keeps its text.

`tel` is kept although the issue named three schemes. It is one rule for
both presets, it is harmless, and it is one fewer thing to audit.

Relative links stay allowed. A visitor can write `[x](/admin/posts/1)`.
That is a plain GET link, with no `data-turbo-method` (dropped), so it does
nothing an address-bar visit can't.

### 5. Headings: parity with Prose, `h1`–`h3` kept

A comment's `# Title` becomes an `h1` inside the post page, which already
has an `h1`. That breaks the document outline for screen-reader users.
Prose accepts this, and its `.prose-comment` styles size the headings down.

We keep parity. The port is meant to render what Prose renders, and the
fix is a design change, not a porting one. It belongs in prose-swift's
markup or styles, or in a later ADR that demotes headings for every
caller.

Rejected for now: **demoting `h1`–`h3` to `h4`–`h6`** (structurally, in
the serializer). It is correct for the outline. But it is a renaming rule
the sanitizer has never had, and it changes Prose's look for a gain Prose
never asked for.

## Tests (#393's acceptance)

- `commentPresetAllowlist`: each of the 15 elements and 2 attributes
  survives. A representative of every other 0031 class (stripped,
  dropped-with-content, void, `img`, `hr`, `h4`, `class`, `id`, `data-*`)
  is removed as specified.
- `commentLinksGetRelAndTarget`: `<a>`, `<a href>`, `<a rel=… target=…>`
  in any case or spelling, and a `javascript:` `href` all come out with
  exactly the fixed pair. Removals are reported as decision 3 says.
- **Corpus.** A new `Fixtures/corpus/comment.jsonl` holds entries whose
  `expected` is the comment preset's output. It covers schemes (including
  `data:` and entity-obfuscated ones), author `rel`/`target`, raw HTML
  inside Markdown output, and swift-markdown's actual output shapes. The
  whole existing corpus (624 entries) also runs against `.comment`: no
  per-entry `expected`, but the output must be accepted by
  `CanonicalGrammarChecker` in a comment mode that admits only this
  grammar. It must also be a fixed point with no removals.
- **Fidelity golden**: one hand-written swift-markdown output
  (paragraphs, hard breaks, emphasis, strikethrough, a fenced code block
  with a language, lists, a quote, a link, an inline-HTML link with a
  `title`, an image, a table with `align`, a heading of each level, and
  a `.parseAsides` `<aside data-kind>`) → its expected comment output.
  The input is copied from `HTMLFormatter`'s shapes as read above, not
  generated: Cumulus does not depend on swift-markdown.
- `docs/security/html-sanitizer-audit.md` gains a section on the comment
  preset: Prose's list, the differences above, and why the
  `unsafe: false` filter cannot be counted on in the port.

## What it touches

- `Sources/CumulusView/Sanitizer/`: `HTMLSanitizer.swift` (the static and
  an internal policy), `SanitizerAllowlist.swift` (the comment tables),
  `SanitizerSerializer.swift` (the policy, plus writing `rel` and
  `target`).
- Tests under `Tests/CumulusViewTests/Sanitizer/`; the corpus README.
- `docs/security/html-sanitizer-audit.md`.
- No new target, dependency or migration.

## Consequences

- The sanitizer now has two policies, so there are two lists to keep
  honest. The comment column is small enough to check by eye against
  `comments_helper.rb`.
- A Markdown renderer that emits new HTML shapes, such as a future
  swift-markdown table or task-list change, loses tags to stripping.
  It never gains any. That is the safe failure direction.
- 0031's "look again before M4 comments" point is closed by this record.
  The "before M5 non-admin writers" point stays open for the rich-text
  preset.

## Rejected

- **Make `allowedTags:`/`allowedAttributes:` public**, as Rails does.
  This is 0031's rejection again, and it is stronger now: the second caller
  is exactly where a too-wide list would hurt.
- **A public `Policy` enum with `HTMLSanitizer(policy:)`.** It adds a type
  and an init for one value. A static says the same with less surface.
- **Post-process `sanitize`'s output to add `rel`/`target`**, as Prose
  does. That is string-rewriting after the gate, and it has the `gsub`'s
  two bugs.
- **Escape all raw HTML in comments in the app before Markdown**, as
  Commonmarker's `unsafe: false` does, and skip the sanitizer. That moves
  the boundary into app code and swift-markdown's formatter. 0002 puts it
  at the one type that makes `SafeHTML`. The app may still do this as
  well; the preset does not rely on it.
- **Demote headings**: see decision 5.
