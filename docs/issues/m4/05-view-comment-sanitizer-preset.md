---
title: "View: a second HTMLSanitizer preset for comments (Prose's `sanitize_markdown`)"
labels: [complexity:high, area:view, kind:feature, needs-adr]
depends_on: []
---
## Milestone & why now
M4. Comment bodies are visitor-written Markdown. Prose renders them with
commonmarker (`comment.rb:26-27`, `MarkdownRenderer.to_html(body)`), then
`sanitize_markdown` (`comments_helper.rb`):
- tags: `p strong em a code pre ul ol li blockquote br h1 h2 h3 del`
- attributes: `href title`
- then every `<a ` gets `rel="nofollow noopener" target="_blank"`.

This is the first HTML on the site written by people who aren't admins,
so it is the sanitizer's hardest input. ADR 0031 has one preset (post
bodies) and one knob. It says "M4's comments need a smaller list … That
is when a second preset is designed, from that code." This issue is that
design.

## App-developer API
To be settled by `/design-api`. Starting sketch:
```swift
// prose-swift, Comment+View.swift
var bodyHTML: SafeHTML {
    HTMLSanitizer.comment.sanitize(MarkdownRenderer.html(from: body))
}
```

Rendering Markdown is the app's job. **There is no Markdown renderer in
Cumulus or in prose-swift.** `swiftlang/swift-markdown` (cmark-gfm based)
exists, and adding it to prose-swift's `Package.swift` is the port's
dependency, not the framework's. Draft 11 records that choice. Cumulus's
dependency graph does not change.

The ADR must decide:
1. **How a preset is spelled.** A second static (`.comment`) beside the
   post preset, keeping ADR 0031's "no free-form allowlist" rule.
2. **How link attributes are added.** Prose rewrites every `<a` with
   `rel="nofollow noopener" target="_blank"`. Decide whether the preset
   adds them as it emits each `a` (preferred, since nothing is
   string-replaced after sanitizing), and whether an author-supplied
   `rel`/`target` is dropped.
3. **`href` schemes.** Allow `http`, `https` and `mailto`, as the post
   preset does (ADR 0031).
4. **Headings.** `h1` in a comment breaks the page outline. Prose allows
   it. Decide to keep parity or demote it, and record the choice.

## Rails analogue / deliberate divergence
`sanitize(html, tags:, attributes:)` plus a regex. The divergence is
that the list is a named preset, not an argument, and the link
attributes are added structurally, not by `gsub` on sanitized output.

## Acceptance Criteria
- [ ] ADR 0031 is amended (or a new ADR is accepted) answering 1–4.
- [ ] `HTMLSanitizer.comment` keeps exactly the listed tags and
      attributes. Every other element is unwrapped or dropped per ADR
      0031's rules. Test `commentPresetAllowlist`.
- [ ] Every surviving `<a>` carries `rel="nofollow noopener"` and
      `target="_blank"`, whatever the input said. Test
      `commentLinksGetRelAndTarget`.
- [ ] `href="javascript:…"`, `data:` and entity-obfuscated schemes are
      removed. Corpus lines are added under
      `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/` for the comment
      preset, and the whole existing corpus also runs against it.
- [ ] `docs/security/html-sanitizer-audit.md` gains a section for the
      comment preset.

## Tests
Unit tests plus the adversarial corpus, as for ADR 0031.

## Out of scope
- Markdown rendering. That is app code with an app dependency (draft 11).
- A configurable allowlist.
- Spam filtering or link limits. Prose has none.
