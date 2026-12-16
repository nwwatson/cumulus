---
title: "Design: sanitizer for attachments and embeds"
labels: [complexity:high, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5. ADR 0031 asks for a re-audit "before M5 adds API tokens, MCP and AI
writers, or attachments" (`0031-html-sanitizer.md:369`), and says
`<action-text-attachment>` "is not allowed … M5's paste embeds bring this
back" (`:187-188`). M5 brings all of those.

What Prose stores and serves:
- **The safelist** is Rails' default plus the attachment element,
  `figure`, `figcaption`, `iframe`, Action Text's attachment attributes and
  `frameborder allowfullscreen allow loading` (`config/initializers/action_text.rb:1-8`).
  Prose sanitizes on every render.
- **Rich-text images** are stored as attachment elements and expanded at
  render by `active_storage/blobs/_blob.html.erb:1-14` into a `<figure>`
  with an `<img>` carrying `srcset`, `sizes`, `loading` and `decoding`
  (`image_optimization_helper.rb:65-82`) and a `<figcaption>`.
- **Embeds** are `ActionText::Attachable` records (`concerns/oembed_attachable.rb:4-6,24-30`).
  The editor gets an `sgid` and preview HTML from
  `admin/x_posts_controller.rb:7-10` (and the YouTube twin). At render,
  `x_posts/_x_post.html.erb:1-8` writes a wrapper with
  `data-controller="x-post-widget"` and the oEmbed HTML re-sanitized to
  `blockquote a p br` with `href class cite data-conversation`;
  `youtube_videos/_youtube_video.html.erb:1-10` writes the iframe.
- **API and MCP writers** send Markdown rendered with
  `render: { unsafe: true }` (`mcp/markdown_converter.rb:4`,
  `markdown_renderer.rb:2,8`), so raw HTML in Markdown reaches the body and
  only the render-time sanitizer stands behind it.

What Cumulus has: `HTMLSanitizer` with the rich-text preset (one `embeds`
knob) and `.comment` (ADR 0031, 0065; `Sanitizer/HTMLSanitizer.swift:124,154`),
run once on save. The rich-text list allows `figure` and `figcaption` and an
`iframe` only when it matches a configured `Embed`, and drops every
`data-*`, `srcset`, `sizes` and `style` attribute (ADR 0031 decision 2).
prose-swift's `HTMLSanitizer.post` is `HTMLSanitizer(embeds: [.youTube])`
(`app/models/Post+Sanitizer.swift`), and `posts/show.html` attaches
`x-post-widget` on the body's container, not inside the body.

## App-developer API
A sketch. `/design-api` settles it, with draft 01's ADR deciding how a
blob is referenced.
```swift
// app/models/Post+Sanitizer.swift
extension HTMLSanitizer {
    static let post = HTMLSanitizer(embeds: [.youTube], attachments: [.blob, .xPost, .youTubeVideo])
}

// app/views/posts/show.html — attachments expanded after the sanitizer, from typed components
{ post.body.rendered(with: [
    .blob { BlobFigure(attachment: $0, variants: [.card, .column, .retina]) },
    .xPost { XPostEmbed(xPost: $0) },
] ) }
```

The ADR must decide:
1. **Save-time or render-time expansion.** ADR 0031 sanitizes once on
   save (#215). Either the body stores a reference element (an
   allowlisted `<action-text-attachment>` with a typed reference) that a
   render step replaces with trusted component output, or the editor's
   expansion is stored and sanitized as HTML. The first keeps variant
   URLs out of stored bodies; the second needs `srcset`/`sizes` and the
   embed markup in the allowlist.
2. **The reference.** Rails uses a signed global id. Decide the
   attribute set an attachment element may keep (Action Text's
   `ATTRIBUTES` as of actiontext 8.1.3.1, re-read from the gem), how it
   names a blob or an embed record, and that a forged or unknown
   reference renders nothing.
3. **Lexxy's output.** What Lexxy 0.9.32 emits for an image, a gallery,
   a caption and a pasted embed. The gem is not installed in this
   checkout; the ADR reads it and lists the elements and attributes. #255
   depends on this list.
4. **The X embed.** Its oEmbed HTML comes from `publish.twitter.com`, a
   third party. Decide whether it is stored and sanitized with its own
   closed list (Prose's `blockquote a p br`), whether `data-conversation`
   survives (ADR 0031 drops all `data-*`), and how the widget controller
   attaches (prose-swift's container-level `data-controller`).
5. **Images in bodies.** `srcset`, `sizes` and `decoding` are dropped
   today. If expansion is render-time they are written by a component,
   not allowed in the stored body.
6. **Markdown writers.** API and MCP Markdown with raw HTML is passed
   through `HTMLSanitizer.post` on save, like an admin body. Decide
   whether raw HTML in API Markdown is kept (Prose) or escaped. It is
   not a ledger-listed defect, so owner decision 2 (fix the listed
   defects, 2026-12-15) does not settle it; the ADR does.
7. **`class` with non-admin writers.** ADR 0031 kept `class` for Lexxy and
   flagged it for review "before M5 adds non-admin writers". API tokens
   belong to users who may be writers, held to the admin's post rule
   (owner decision 2, 2026-12-15; draft 36).
   Decide whether `class` stays.
8. **Newsletters.** Newsletter bodies use the same rich text
   (`newsletter.rb:11`) and render into mail. Decide how attachments
   expand in a mail render (absolute URLs, no WebP, ADR 0042 decision 3).
9. **The audit.** Which corpus cases ADR 0031's look-again adds:
   attachment-element smuggling (nested, unknown content types, an
   `sgid`-shaped `href`), iframe `src` variants, oEmbed HTML with
   `<script>`.

## Rails analogue / deliberate divergence
Action Text's `sanitize` with widened `allowed_tags`, attachment expansion
through `to_attachable_partial_path`, and `rails-html-sanitizer`.
Divergences: sanitize on save, not render (ADR 0031); attachments
expanded by typed components; no global mutable allowlist.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–9 and amends ADR 0031
      (the attachment element) and its look-again list.
- [ ] The ADR lists the exact elements and attributes Lexxy 0.9.32 emits
      for images and embeds, read from the gem, with the version.
- [ ] The ADR shows a post body with an image and both embeds, stored
      and rendered, as prose-swift would write it.
- [ ] The ADR names threats with a test for each: an attachment element
      with a forged reference, an iframe to another host, a `data-turbo-*`
      attribute inside an embed, `<script>` in oEmbed HTML, raw HTML in
      API Markdown, `javascript:` in a figure link.
- [ ] The ADR names the tests draft 16 must add, including fidelity
      goldens for Lexxy's image and embed output.

## Tests
None. This is a design issue; draft 16 carries the tests.

## Out of scope
- The oEmbed fetch and the embed models (draft 25).
- The editor itself (#255).
- Re-running the sanitizer against real Prose content: there is none
  (owner, 2026-12-15).
