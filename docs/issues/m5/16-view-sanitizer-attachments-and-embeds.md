---
title: "View: sanitizer preset for attachments and embeds, plus the M5 writer re-audit (per the ADR from draft 07)"
labels: [complexity:high, area:view, kind:feature]
depends_on: [07-design-sanitizer-attachments-and-embeds]
---
## Milestone & why now
M5. This implements the ADR from draft 07. Prose's initializer widens
Rails' safelist (`config/initializers/action_text.rb`):
- tags: `action-text-attachment`, `figure`, `figcaption` and `iframe`;
- attributes: `ActionText::Attachment::ATTRIBUTES` (`sgid content-type
  url href filename filesize width height previewable presentation
  caption content`, `actiontext/lib/action_text/attachment.rb:24`) plus
  `frameborder allowfullscreen allow loading`.

Attachments expand at render through partials:
- an image blob becomes `<figure class="attachment …">` with an `img`
  carrying `srcset`, `sizes`, `loading` and `decoding`
  (`active_storage/blobs/_blob.html.erb`, `image_optimization_helper.rb:75-82`);
- a YouTube video becomes a fixed iframe
  (`youtube_videos/_youtube_video.html.erb`);
- an X post becomes oEmbed HTML, re-sanitized to `blockquote a p br`
  with `href class cite data-conversation` (`x_posts/_x_post.html.erb:3`,
  `x_post.rb:11` with `omit_script=true`).

The paste endpoints answer `{sgid, html}` (`admin/x_posts_controller.rb:7-10`).

Cumulus today (ADR 0031, ADR 0065):
- `figure` and `figcaption` are kept
  (`Sanitizer/SanitizerAllowlist.swift:30-35`);
- `iframe` is kept only when its `src` matches an `Embed`
  (`:55,154-157`), and prose-swift admits `.youTube`
  (`app/models/Post+Sanitizer.swift`);
- `img` allows `src alt width height loading` only (`:143-146`);
- `<action-text-attachment>` is not allowed (ADR 0031 :187-188).

ADR 0031 :369 asks for a look-again before M5 adds API tokens, MCP, AI
writers or attachments. Its :360-363 asks to revisit `class` before
non-admin writers arrive, and Prose's writer role is exactly that. The
audit also found that production Prose strips the tables, `style` and
`data-language` that Lexxy adds (`docs/security/html-sanitizer-audit.md`,
"Lexxy").

There is no real Prose content (owner fact, 2026-12-15), so the corpus
lines added here are the regression suite.

First port consumer: draft 25 (X and YouTube paste embeds), then #255
(Lexxy) and draft 23 (images in bodies).

## App-developer API
As the ADR from draft 07 settles it. The shape below is illustrative:
```swift
extension HTMLSanitizer {
    // prose-swift: rich text with attachments and the two embeds
    static let post = HTMLSanitizer(embeds: [.youTube], attachments: .signed)
}
post.bodyHTML = HTMLSanitizer.post.sanitize(draft.bodyHTML)

// render: each verified attachment expands through a typed component
<RichText html={ post.bodyHTML } attachment={ ProseAttachment.self }/>
```

## Rails analogue / deliberate divergence
Action Text's `allowed_tags` and `allowed_attributes` widened in an
initializer, plus attachment partials found by name. The divergences:
- the widening is a named knob on a fixed policy (ADR 0031's "no
  free-form allowlist");
- an attachment's reference is verified, and expands through a typed
  component, never through a partial chosen by a string in the stored
  HTML.

## Acceptance Criteria
- [ ] ADR 0031 is extended (an `extends 0031` record) as the ADR from
      draft 07 says. `SanitizerAllowlist`'s doc comment and
      `docs/security/html-sanitizer-audit.md` list every addition.
- [ ] `<action-text-attachment>` is kept with only the attributes the
      ADR allows. `url` and `href` follow the link and image scheme
      rules after entity decoding. Test `attachmentAttributeAllowlist`.
- [ ] The `content` attribute (HTML inside an attribute) cannot smuggle
      markup: it is dropped, or sanitized under the same preset, as the
      ADR says. Test `attachmentContentCannotSmuggleHTML`, with
      `<script>`, `onerror` and entity-encoded `javascript:` inside
      `content`.
- [ ] An attachment whose reference is forged, unsigned, signed for
      another purpose, or names a missing record renders nothing, or
      its caption only, as the ADR says. Test `forgedAttachmentRendersNothing`.
- [ ] If the ADR stores expanded markup: `img srcset` is allowed with
      every candidate URL checked (http, https or a relative path), and
      `sizes` and `decoding` are allowed. Test
      `srcsetCandidatesSchemeChecked`. Otherwise this item is struck
      and the ADR says why.
- [ ] The YouTube partial's exact markup, and the X partial's
      blockquote, survive in canonical form. `data-conversation` is
      dropped (no `data-*`, ADR 0031), and the drop is recorded as a
      divergence. Fidelity fixtures are added under
      `Tests/CumulusViewTests/Sanitizer/Fixtures/fidelity/`.
- [ ] Lexxy's tables, `style` and `data-language` follow the ADR. The
      ADR records whether it keeps Prose's accidental stripping or
      admits them.
- [ ] `HTMLSanitizer.comment` is unchanged: all of the above stays
      stripped there. Test `commentPresetIgnoresAttachments`.
- [ ] The adversarial corpus gains lines for nested attachments, an
      attachment inside `<a>`, oversized and duplicate attributes, and
      obfuscated schemes in each URL attribute. The whole existing
      corpus still passes under every preset.
- [ ] Idempotence holds for the new elements:
      `sanitize(sanitize(x)) == sanitize(x)` (`SanitizerPropertyTests`).
- [ ] The re-audit in `docs/security/html-sanitizer-audit.md` gains a
      section covering:
      - each M5 HTML writer (REST API and MCP, whose Markdown goes to
        HTML at `api/v1/posts_controller.rb:49`; AI output; attachment
        and embed pastes), and the preset each one uses;
      - the decision on `class` now that non-admin writers exist.
      ADR 0031 :369's look-again is recorded as done.
- [ ] `ProseExportRoundTripTests` and the existing fidelity tests still
      pass.

## Tests
Unit tests, the adversarial corpus, fidelity fixtures, and property
tests, as for ADR 0031 and ADR 0065.

## Out of scope
- Fetching oEmbed data and the `x_posts` and `youtube_videos` models
  (draft 25).
- The Lexxy editor and direct uploads (#255).
- Image variants inside rich text (draft 11 and draft 23).
- Prose's `OembedFetcher` certificate-store defect (draft 25).
