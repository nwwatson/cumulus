# 0075 — Attachments and embeds in rich text: a stored reference element, expanded at render by typed components

**Status:** accepted · 2026-12-15 · extends 0031 (the
HTML sanitizer) and amends its decision 2 (the attachment element, tables)
and its look-again list; leaves 0065 (`.comment`) unchanged

Issue #434 (draft 07). Implemented by #443 (draft 16). First consumers:
#452 (draft 25, paste embeds), #255 (Lexxy), #450 (draft 23, images in
bodies). Reads with ADR 0069 (#428, attachments and variants), which
decides what a stored file is and how its variants are named.

## Pulling need (M5)

M5 is "Rails Prose can be turned off". Three Prose features put things in a
post body that ADR 0031 strips today:

- **Images in bodies.** Lexxy uploads a file and stores an
  `<action-text-attachment>` in the body. Prose expands it at render into a
  `<figure>` with a responsive `<img>` and a `<figcaption>`.
- **X and YouTube paste embeds.** The editor stores an
  `<action-text-attachment>` whose `sgid` names an `XPost` or
  `YouTubeVideo` record. Prose expands it at render through a partial.
- **New writers.** The REST API (#463) and MCP (#464) write bodies from
  Markdown with raw HTML allowed. ADR 0031 asks for a look-again before
  they arrive (`0031-html-sanitizer.md:369`), and for a look at `class`
  before non-admin writers (`:360-363`).

## What Prose actually does (surveyed)

### The server side

- **The safelist.** `config/initializers/action_text.rb:1-8` sets Action
  Text's lists, in `after_initialize`, to Rails' defaults plus
  `action-text-attachment figure figcaption iframe`, Action Text's
  `ATTRIBUTES` and `frameborder allowfullscreen allow loading`.
  `ATTRIBUTES` in actiontext 8.1.3.1 (`lib/action_text/attachment.rb:24`,
  vendored in `Tests/CumulusViewTests/Sanitizer/Fixtures/upstream/actiontext-8.1.3.1.txt`)
  is: `sgid content-type url href filename filesize width height
  previewable presentation caption content`. Prose sanitizes on every
  render.
- **Lexxy's widening is overwritten in production.** Lexxy's
  `lib/lexxy/engine.rb:52-62` adds `video audio source embed table tbody tr
  th td` and `controls poster data-language style value start`. Prose's
  `after_initialize` assignment runs after it under eager loading. So
  production Prose strips tables, `style` and `data-language`
  (`docs/security/html-sanitizer-audit.md`, "Lexxy versus Prose's
  initializer").
- **Images.** `active_storage/blobs/_blob.html.erb:1-14` writes
  `<figure class="attachment attachment--preview attachment--<ext>">`, an
  image from `optimized_blob_image_tag`, and a `<figcaption
  class="attachment__caption">` holding the caption, or the filename and
  size. `image_optimization_helper.rb:36-47` picks widths 400/768/1536
  (sizes `(max-width: 768px) 100vw, 768px`), or 400/800 in a gallery.
  `:65-82` writes `srcset`, `sizes`, `loading="lazy"` and
  `decoding="async"`, all WebP q80. The `srcset` is written by the
  partial at render. It is never in the stored body.
- **Embeds.** `concerns/oembed_attachable.rb:4-6,24-31` makes `XPost` and
  `YouTubeVideo` attachable, with partials found by model name.
  - `admin/x_posts_controller.rb:3-14` answers `{sgid, html}`.
  - `x_posts/_x_post.html.erb:1-8` writes `<div class="x-post-embed"
    data-controller="x-post-widget">`. Inside it is the stored oEmbed HTML,
    re-sanitized to `blockquote a p br` with `href class cite
    data-conversation`, or a link to the post.
  - `x_post.rb:10-12` fetches `publish.twitter.com/oembed?…&omit_script=true`.
    It never passes `hide_thread`.
  - `youtube_videos/_youtube_video.html.erb:1-10` writes a fixed
    `/embed/<id>` iframe.
- **The editor's value.** Lexxy's `lib/lexxy/rich_text_area_tag.rb:25-33`
  renders each custom attachment's partial into its `content` attribute
  (JSON) before the editor loads. So the stored body does not need
  `content` for the editor to show an embed. The server re-derives it.
- **Markdown writers.** `api/v1/posts_controller.rb:36,49` and the MCP
  tools call `Mcp::MarkdownConverter.to_html`. That is
  `MarkdownRenderer.to_html(markdown, trusted: true)`, which is Commonmarker
  with `render: { unsafe: true }` (`mcp/markdown_converter.rb:4`,
  `markdown_renderer.rb:2,8`). Raw HTML in the Markdown reaches the body.
  The render-time sanitizer is the only thing behind it.

### The client side: what Lexxy 0.9.32 emits

The gem is not installed on this machine. I read it from the Lexxy source at
tag `v0.9.32` (commit `43e3fb98da6eb70a517f91644fb18b29bb9e4fc0`, read
through the GitHub API on 2026-12-15). The `.gem` (sha256 `f4139804…`) ships
`app/assets/javascript/lexxy.js` built from that source; the audit's line
numbers refer to that file. Paths below are in the source tree.

| Content | Element and attributes | Source |
|---|---|---|
| **Uploaded image or file** | `<action-text-attachment sgid previewable url alt caption content-type filename filesize width height presentation="gallery">`, empty. `null` values are left out (`helpers/html_helper.js:1-16`). `presentation` is always `gallery`. | `nodes/action_text_attachment_node.js:147-163` |
| **Pasted `<img src>`** | Becomes an attachment with no `sgid`: `url`, `filename` (from the URL), `caption` (from `alt`), `content-type="image/*"`, `width`, `height` | `action_text_attachment_node.js:46-60` |
| **Gallery** | `<div class="attachment-gallery attachment-gallery--N">` whose children are only attachment elements, with no text. On import, Lexxy recognises a gallery by exactly that shape. Only previewable images join. | `nodes/image_gallery_node.js:43-52,101-105,159-161` |
| **Caption** | The `caption` attribute. There is no `<figcaption>` in the stored form. The editor draws the figure itself. | `action_text_attachment_node.js:36,152` |
| **Pasted embed** (custom attachment) | `<action-text-attachment sgid content content-type>`. `content` is the preview HTML, raw. Older versions JSON-encoded it, and import still tries `JSON.parse` first. Import skips the element when `content` is empty. | `nodes/custom_action_text_attachment_node.js:21-27,37,117-121`; `helpers/storage_helper.js:13-21` |
| Prose's insert of that embed | `sgid`, `content-type="text/html"`, `content=JSON.stringify(html)`, for both X and YouTube | prose-rails `app/javascript/lib/action_text.js:3-9` |
| Attributes the editor accepts on the element | `alt caption content content-type data-direct-upload-id data-sgid filename filesize height presentation previewable sgid url width` | `extensions/attachments_extension.js:12-13` |
| **Table** | `<figure class="lexxy-content__table-wrapper"><table>…</table></figure>` | `nodes/wrapped_table_node.js:21-35` |
| Code block | `<pre data-language>`. Lexxy reads it back to highlight. | `helpers/code_highlighting_helper.js:4,14` |
| Highlight | `<mark style="color: …; background-color: …">` with `var(--highlight-N)` values. Only those two properties survive Lexxy's own filter. | `config/lexxy.js:22-31`; `config/dom_purify.js` (`ALLOWED_STYLE_PROPERTIES`, `styleFilterHook`) |
| Classes | `lexxy-content__*`, `lexxy-nested-listitem`, `code-token__*` (theme), `attachment*` | `config/theme.js` |

Lexxy's client sanitizer allows `data:` on an attachment's `url`
(`helpers/sanitization_helper.js`, `URI_BEARING_ATTACHMENT_ATTRIBUTES`). It
also forbids `data-controller` and `data-action` (`config/dom_purify.js`,
`FORBID_ATTR`). Neither binds the server. The client is not a security
boundary.

### Cumulus and prose-swift today

- `HTMLSanitizer` has the rich-text policy with one knob, `embeds`, and the
  closed `.comment` preset (`Sanitizer/HTMLSanitizer.swift:124,154`). A
  model runs it once, on save.
- prose-swift's `HTMLSanitizer.post` is `HTMLSanitizer(embeds: [.youTube])`
  (`app/models/Post+Sanitizer.swift`). `Newsletter` uses the same preset
  (`app/models/Newsletter.swift:197`). The newsletter mail writes
  `newsletter.bodyHTML` directly (`components/newsletter_mailer/content.html`).
- `posts/show.html:46,52` puts `data-controller="x-post-widget
  code-highlight"` on the body's container, not inside the body.
- A capitalized template tag compiles to `Name(label: …).render(into:
  &buffer, context: context)` (`TemplateCodegen.swift:125`). So a
  hand-written `Template` struct is a component.

## The app developer's code (prose-swift)

### The preset

```swift
// app/models/Post+Sanitizer.swift
import CumulusView

extension HTMLSanitizer {
    /// Post, page and newsletter bodies: rich text, the YouTube iframe, and
    /// Lexxy's attachments. Rails analogue: Action Text's `sanitize` with the
    /// lists `config/initializers/action_text.rb` widens.
    static let post = HTMLSanitizer(
        embeds: [.youTube],
        attachments: [.blob, .remoteImage, .xPost, .youTubeVideo])

    /// An X post's oEmbed HTML, cleaned once when it is fetched (draft 25).
    static let oEmbed = HTMLSanitizer()
}

extension HTMLSanitizer.AttachmentKind {
    static let blob = HTMLSanitizer.AttachmentKind("blob")
    static let xPost = HTMLSanitizer.AttachmentKind("x_post")
    static let youTubeVideo = HTMLSanitizer.AttachmentKind("youtube_video")
    // .remoteImage is the framework's own (decision 3)
}
```

### A stored body: one image, one X post, one YouTube video

What the admin's Lexxy form posts:

```html
<h2 id="launch">Launch</h2>
<p>Here is the board.</p>
<action-text-attachment sgid="blob:3f9a1c2e4b5d6f708192a3b4c5d6e7f8" previewable="true"
  url="/rails/active_storage/blobs/redirect/…/board.png" alt="" caption="The board"
  content-type="image/png" filename="board.png" filesize="48213" width="1600" height="900"
  presentation="gallery" data-direct-upload-id="7"></action-text-attachment>
<action-text-attachment sgid="x_post:6760a1f2c3d4e5f6a7b8c9d1" content-type="text/html"
  content="&lt;div class=&quot;x-post-embed&quot;&gt;…&lt;/div&gt;"></action-text-attachment>
<action-text-attachment sgid="youtube_video:6760a1f2c3d4e5f6a7b8c9d2" content-type="text/html"
  content="&lt;iframe src=…&gt;&lt;/iframe&gt;"></action-text-attachment>
```

What `HTMLSanitizer.post.sanitize` stores (canonical, decision 2):

```html
<h2 id="launch">Launch</h2>
<p>Here is the board.</p>
<action-text-attachment sgid="blob:3f9a1c2e4b5d6f708192a3b4c5d6e7f8" content-type="image/png" alt="" caption="The board" filename="board.png" filesize="48213" width="1600" height="900" presentation="gallery"></action-text-attachment>
<action-text-attachment sgid="x_post:6760a1f2c3d4e5f6a7b8c9d1" content-type="text/html"></action-text-attachment>
<action-text-attachment sgid="youtube_video:6760a1f2c3d4e5f6a7b8c9d2" content-type="text/html"></action-text-attachment>
```

### Rendering it

```swift
// app/views/rich_text/ProseAttachments.swift — resolves every reference before the render
struct ProseAttachments: Sendable {
    var images: [AttachmentKey: Attachment] = [:]  // ADR 0069's public Attachment, no collection
    var xPosts: [ObjectID: XPost] = [:]
    var videos: [ObjectID: YouTubeVideo] = [:]

    static func load(for body: SafeHTML, req: Request) async throws -> ProseAttachments {
        let refs = RichText.attachments(in: body)
        var loaded = ProseAttachments()
        // An image is rebuilt from the element (key, content type, filename, size), as
        // ADR 0069 decision 3 says. It is kept only if its original is in *public*
        // storage: a forged key, or an export's key (storage/private/), resolves to nothing.
        for ref in refs where ref.kind == .blob {
            guard let image = Attachment(rebuiltFrom: ref),                       // ADR 0069 addition
                  await req.attachments.exists(image) else { continue }           // ADR 0069 addition
            loaded.images[image.key] = image
        }
        // `ids(of:)` is a prose-swift helper: the ObjectIDs of one kind's references
        loaded.xPosts = try await XPost.where(.in(\.id, refs.ids(of: .xPost))).all(on: req.db).byID()
        loaded.videos = try await YouTubeVideo.where(.in(\.id, refs.ids(of: .youTubeVideo))).all(on: req.db).byID()
        return loaded
    }

    /// The page's expansion. `nil` renders nothing: an unknown, forged or
    /// private reference leaves no trace (decision 4).
    func web(_ attachment: RichText.Attachment) -> (any Template)? {
        switch attachment.kind {
        case .blob:
            guard let key = attachment.attachmentKey, let image = images[key] else { return nil }
            return BlobFigure(image: image, caption: attachment.caption, alt: attachment.alt,
                              inGallery: attachment.presentation == .gallery)
        case .remoteImage:
            return attachment.url.map { RemoteImageFigure(url: $0, caption: attachment.caption, alt: attachment.alt) }
        case .xPost:
            return attachment.objectID.flatMap { xPosts[$0] }.map(XPostEmbed.init(xPost:))
        case .youTubeVideo:
            return attachment.objectID.flatMap { videos[$0] }.map(YouTubeVideoEmbed.init(video:))
        default:
            return nil
        }
    }
}
```

```swift
// PostsController.show
let attachments = try await ProseAttachments.load(for: post.bodyHTML, req: req)
return Rendered(PostsShow(post: post, attachments: attachments, …))
```

```html
<!-- app/views/posts/show.html (the container keeps x-post-widget, as today) -->
<div class="prose post-body" data-controller="x-post-widget code-highlight">
  <RichText html={ post.bodyHTML } attachment={ attachments.web } />
</div>
```

```html
<!-- app/views/components/blob_figure.html — the partial _blob.html.erb ports to -->
@template(image: Attachment, caption: String?, alt: String?, inGallery: Bool)
<figure class={ "attachment attachment--preview attachment--\(image.contentType.fileExtension)" }>
  @if inGallery {
    <img src={ image.url(ImageVariant.gallery) } srcset={ image.srcset([ImageVariant.card, .gallery]) }
         sizes="(max-width: 800px) 100vw, 800px" alt={ alt ?? "" } loading="lazy" decoding="async">
  } @else {
    <img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.card, .column, .retina]) }
         sizes="(max-width: 768px) 100vw, 768px" alt={ alt ?? "" } loading="lazy" decoding="async">
  }
  <figcaption class="attachment__caption">
    @if let caption { { caption } } @else {
      <span class="attachment__name">{ image.filename }</span>
      <span class="attachment__size">{ image.byteSize.humanSize }</span>
    }
  </figcaption>
</figure>
```

`Attachment`, `url(_:)`, `srcset(_:)` and `ImageVariant` are ADR 0069's
(its "One rich-text image" sample). `contentType.fileExtension` and
`humanSize` are illustrative app helpers.

What the page then serves for the three attachments:

```html
<figure class="attachment attachment--preview attachment--png"><img src="/uploads/…/column.webp" srcset="/uploads/…/card.webp 400w, /uploads/…/column.webp 768w, /uploads/…/retina.webp 1536w" sizes="(max-width: 768px) 100vw, 768px" alt="" loading="lazy" decoding="async"><figcaption class="attachment__caption">The board</figcaption></figure>
<div class="x-post-embed"><blockquote class="twitter-tweet"><p lang="en">…</p>— Name (@name) <a href="https://twitter.com/name/status/1?ref_src=twsrc%5Etfw">December 1, 2026</a></blockquote></div>
<div class="youtube-video-embed"><div class="youtube-video-wrapper"><iframe src="https://www.youtube.com/embed/dQw4w9WgXcQ" title="…" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen loading="lazy"></iframe></div></div>
```

### The editor's value (#255)

```swift
// AdminPostsController.edit: Lexxy needs url/filename/previewable for images and `content` for embeds
let value = RichText.editorHTML(post.bodyHTML) { attachment in
    attachments.editorFields(for: attachment)   // nil leaves the element out
}
```

```swift
extension ProseAttachments {
    func editorFields(for attachment: RichText.Attachment) -> RichText.EditorFields? {
        switch attachment.kind {
        case .blob:
            guard let key = attachment.attachmentKey, let image = images[key] else { return nil }
            return .file(url: image.url(ImageVariant.column).description, filename: image.filename,
                         byteSize: image.byteSize, previewable: true)
        case .xPost:
            return attachment.objectID.flatMap { xPosts[$0] }.map { .content(XPostEmbed(xPost: $0)) }
        case .youTubeVideo:
            return attachment.objectID.flatMap { videos[$0] }.map { .content(YouTubeVideoEmbed(video: $0)) }
        default:
            return .unchanged
        }
    }
}
```

```html
<lexxy-editor name="post[body]" value={ value } …></lexxy-editor>
```

## Decisions

The issue's questions, answered:

| Q | Answer | Where |
|---|---|---|
| 1 | Expand at render. The body stores a reference element. | decision 1 |
| 2 | `sgid="<kind>:<id>"`, unsigned, with a fixed attribute subset. A forged or unknown reference renders nothing. | decisions 2, 4 |
| 3 | Lexxy 0.9.32's elements and attributes | survey table, decision 7 |
| 4 | Store the oEmbed HTML through `HTMLSanitizer()`. `data-conversation` is dropped. The widget attaches at the container. | decision 6 |
| 5 | `srcset`, `sizes` and `decoding` are written by a component, never stored | decision 5 |
| 6 | Raw HTML in API and MCP Markdown is kept. `.post` on save is the gate. | decision 9 |
| 7 | `class` stays. The overlay risk is contained by page CSS. | decision 8 |
| 8 | Mail expansion is a separate app closure: absolute URLs, `.digest`, no iframes | decision 10 |
| 9 | Corpus and look-again additions | decision 11, "Threats and their tests" |

### 1. Expansion happens at render. The body stores a reference element. (Q1)

The stored body keeps an `<action-text-attachment>` reduced to a reference
(decision 2). Each page render replaces it with the output of an
app-written, typed component. Nothing the editor or a writer sent becomes
part of the expansion, except a caption and alt text written as escaped
text.

This keeps ADR 0031's "sanitize once, on save". The stored value is
`SafeHTML` from the sanitizer. Expansion adds only component output, which
is a `Template` and escapes like any template. Nothing is sanitized a second
time, and nothing new is trusted:

- variant URLs and `srcset` live in no stored body, so a change of variants
  (ADR 0069) needs no re-clean;
- the embed record is the source of truth, so a re-fetched oEmbed shows
  everywhere;
- Lexxy round-trips, because the element and its `sgid` are what Lexxy
  imports (decision 7).

*Rejected:* **expand at save and store plain HTML.** Then the sanitizer must
allow `srcset` and `sizes`, which means parsing a URL list. Variant URLs
get baked into every body. Lexxy cannot edit the result back into an
attachment without a second, parallel representation, which then needs its
own sanitizer path.

*Rejected:* **keep `content` and sanitize the HTML inside the attribute
recursively.** That is HTML inside an attribute: a second decode, a second
tokenizer pass, and a place where the two levels can disagree. The server
can re-derive it from the record, as Lexxy's own
`rich_text_area_tag.rb:25-33` already does.

### 2. The attachment element's grammar, and how it names a record (Q2)

`<action-text-attachment>` is kept only by a sanitizer whose `attachments`
set is non-empty. It is emitted empty: its content is discarded with
everything inside it, as an iframe's is. That covers nested attachment
elements, markup and text.

It is kept only when, after entity decoding, it has a usable reference:

- **`sgid`**: `<kind>:<id>`, where `<kind>` is a kind in the sanitizer's
  set and `<id>` is 1–64 characters from `[A-Za-z0-9_-]`. ADR 0069's
  32-hex `AttachmentKey` (`blob:<key>`) and an ObjectID's 24 hex characters
  (`x_post:<id>`) both fit. The sanitizer checks only this shape; whether
  the id names anything is the expansion's question (decision 4). Anything
  else drops the element. That includes a Rails-shaped
  `BAh7…--…`, an unknown kind, and an empty or doubled `:`.
- or, for `.remoteImage` only, **no `sgid`** and a `url` that passes the
  `img src` rule (`http`, `https` or relative, never `data:`). The element
  is kept as kind `remote_image`. That is Rails' `RemoteImage`, which is
  what Lexxy makes of a pasted `<img>`.

When the element is kept, these attributes may stay, in source order, the
first occurrence winning (ADR 0031 decision 4):

| Attribute | Rule |
|---|---|
| `sgid` | the grammar above |
| `content-type` | required; `type/subtype` from `[a-z0-9.+-]`, at most 127 bytes, lowercased |
| `url` | `.remoteImage` only; the `img src` URL rule |
| `caption`, `alt`, `filename` | text |
| `filesize` | digits |
| `presentation` | exactly `gallery` |
| `width`, `height` | digits |

Every other attribute is dropped and reported by `removals(in:)`. In Action
Text's `ATTRIBUTES` that means `href previewable content`, plus `url` on a
referenced attachment. `filename` and `filesize` stay because ADR 0069
keeps no `blobs` collection: the element is where a body image's name and
size live, for the figcaption's fallback and the editor. Lexxy's `data-sgid` and
`data-direct-upload-id` go too, as does every `data-*`, `on*`, `class`,
`style` and `id`. ADR 0031's global attributes (`class title lang`) do not
apply to this element.

The element is never a URL sink on the page. A browser renders an unknown
element with no content as nothing. The page's expansion is what makes it
an image or an iframe.

`HTMLSanitizer.AttachmentKind` mirrors `Embed`. Its name must match
`[a-z][a-z0-9_]{0,31}`, and an invalid kind matches nothing. It is not an
error.

**The reference is not signed.** The attribute keeps the name `sgid`
because Lexxy reads that name. Rails signs it with a global id that never
expires. Here the authority check moves to the expansion (decision 4):

- the component resolves only records the page may show: public files,
  embed records;
- a writer who types another record's id gets nothing they could not
  already link to by its public URL.

*Rejected:* **a `SignedMessage` reference.** ADR 0041 decision 1 rules out
tokens that never expire, and a stored body needs one that never expires.
Rotating `SECRET_KEY_BASE` would also blank every image in every body,
which is a known Action Text failure. The signature buys nothing once the
render-time check refuses private and unknown records.

### 3. `attachments:` is a second knob on the rich-text policy, not a third preset

```swift
public struct HTMLSanitizer: Sendable {
    /// Rails analogue: `ActionText::Attachment` with its `sgid`; here a
    /// named kind the app lists, as `Embed` names an iframe source.
    public struct AttachmentKind: Sendable, Hashable {
        public init(_ name: String)
        /// A pasted image Lexxy keeps by URL: Rails' `RemoteImage`.
        public static let remoteImage: AttachmentKind   // "remote_image"
    }
    public init(embeds: Set<Embed> = [], attachments: Set<AttachmentKind> = [])
}
```

The default is empty, so `HTMLSanitizer()` and `.comment` do not change.
Post, page and newsletter bodies are the same rich text with the same
writers. A third preset would copy the rich-text list to add one element.

The X post's oEmbed HTML is cleaned with **`HTMLSanitizer()`**, the
rich-text policy with no knobs, once when draft 25 fetches it (Q4).

*Rejected:* **a closed oEmbed preset copying Prose's `blockquote a p br`.**
The rich-text policy already gives the guarantees that matter: no script,
no `data-*`, no `style`, and only allowed URL schemes. A third list to
maintain buys only the loss of `div` and `img`, which Twitter's HTML does
not use.

*Rejected:* **a free-form `allowedTags`/`allowedAttributes` widening.**
ADR 0031 rejected it, and this design gives no reason to revisit that.

### 4. A forged or unknown reference renders nothing

```swift
// CumulusView
public struct RichText: Template {
    public init(html: SafeHTML, attachment: @escaping @Sendable (Attachment) -> (any Template)?)
    public static func attachments(in html: SafeHTML) -> [Attachment]
    public static func editorHTML(_ html: SafeHTML,
                                  fields: (Attachment) -> EditorFields?) -> String

    public struct Attachment: Sendable, Hashable {
        public let kind: HTMLSanitizer.AttachmentKind
        public let id: String?                     // nil for .remoteImage
        public let url: String?                    // .remoteImage only
        public let contentType: String
        public let caption: String?
        public let alt: String?
        public let presentation: Presentation?     // .gallery
        public let width: Int?, height: Int?
    }
    public enum EditorFields: Sendable {
        case file(url: String, filename: String, byteSize: Int, previewable: Bool)
        case content(any Template)
        case unchanged
    }
}
```

The app's prose-swift extensions add `objectID` (`ObjectID(id)`) and
`attachmentKey` (`AttachmentKey(id)`), so CumulusView stays free of
CumulusData and CumulusCore.

`RichText` copies the body's bytes and replaces each attachment element
with the closure's template. A closure that returns `nil` leaves nothing,
not even a placeholder. Rails renders a "☒" for a missing attachable; we
choose silence.

`RichText` re-reads the body with the sanitizer's tokenizer. It trusts the
input only as far as `SafeHTML` already promises. An attachment element in
a hand-built `SafeHTML(trusted:)` is parsed the same way. Its attributes
reach the closure as typed values. They are never copied into the output.

Prose-swift's components resolve only:

- an image whose key, rebuilt into ADR 0069's `Attachment`, exists in
  public storage. A forged key resolves to `nil`. So does a private file's
  key (an export lives under `storage/private/`, ADR 0069 decision 7, which
  the public check never reads). Without this check a forged key would
  render a broken image, not nothing;
- an existing `XPost` or `YouTubeVideo`;
- a remote image, whose URL already passed the `img src` rule.

*Rejected:* **finding a partial from the stored `content-type` or the
record's class name**, as `to_attachable_partial_path` does. That is
string-driven dispatch from attacker-written data to code. The `switch`
over kinds the app declared is the same thing, checked by the compiler.
Partial lookup is more magic than it's worth here.

### 5. Images: `srcset`, `sizes` and `decoding` are written by a component, never stored (Q5)

The sanitizer still drops `srcset`, `sizes` and `decoding` on `img`, as
ADR 0031 does. `BlobFigure` writes them from ADR 0069's variants, using
Prose's widths: 400/768/1536, or 400/800 in a gallery. Every URL in them is
built by app code from a stored file. So the question "may `srcset` point
only at our `/uploads` paths?" does not arise. The sanitizer never parses a
URL list. That is good, because `srcset`'s comma-and-descriptor grammar is
a classic place for parsers to disagree.

The gallery is Lexxy's `<div class="attachment-gallery attachment-gallery--N">`,
already kept: `div` is allowed, and so is `class`. A gallery child uses
the gallery widths, mirroring `_blob.html.erb`'s `in_gallery`. Lexxy writes
`presentation="gallery"` on every attachment
(`action_text_attachment_node.js:159`), so the attribute alone cannot tell a
gallery image from a lone one. `RichText` sets `Attachment.presentation` to
`.gallery` only when the element sits directly inside such a `div`. The
stored attribute is kept for Lexxy's round-trip, not trusted for layout.

### 6. The X embed (Q4)

- **Stored**: `XPost.embedHTML` is `SafeHTML`, set once from
  `HTMLSanitizer.oEmbed.sanitize(oEmbed.html)` when the record is created
  (draft 25). The body holds only `x_post:<id>`.
  - `<script>` is dropped with its content. `omit_script=true` should mean
    none arrives, but the sanitizer does not rely on that.
  - `class="twitter-tweet"` survives. That is what `widgets.js` looks for.
  - `lang` survives; `dir` is dropped, as for every element.
- **`data-conversation` does not survive.** ADR 0031's rule against
  `data-*` stands without exception. Prose never asks for `hide_thread`,
  and as far as Twitter's oEmbed documentation goes, that is the only thing
  that writes `data-conversation`. So Prose's widening keeps an attribute
  Prose never receives. (Named check below.)
- **The widget attaches at the container.** prose-swift's
  `posts/show.html:46,52` carries `data-controller="x-post-widget"`.
  `XPostEmbed` writes `<div class="x-post-embed">` with no controller of
  its own. Component output is trusted, so it could carry one. One
  container-level controller is simpler, and it is already there.
- **Until #255**, draft 25 inserts the X HTML and the YouTube iframe into
  the body as markup. Both already survive `HTMLSanitizer.post` (`.youTube`
  embed, `blockquote`, `class`). After #255, the endpoints answer
  `{sgid: "x_post:<id>", html}` as Prose's do. `embeds: [.youTube]` stays,
  so a Markdown writer's pasted iframe keeps working.

### 7. Lexxy round-trips through `RichText.editorHTML` (Q3)

Lexxy imports an `<action-text-attachment>` as an image or file node
(needing `url`, `filename`, `previewable`), or as a custom node, which
needs a non-empty `content`. The stored element has neither. So the edit
form's value is built by `RichText.editorHTML`, the analogue of Lexxy's
`rich_text_area_tag.rb:25-33`. For each element it adds:

- for `.file(…)`: `url`, `filename`, `filesize` and `previewable`;
- for `.content(template)`: the template rendered into `content`, escaped
  as an attribute;
- for `.unchanged`: nothing (a remote image already has its `url`).

Returning `nil` leaves the element out, so a dangling reference disappears
on the next save. The result is a `String`. It goes into `<lexxy-editor
value>` and is escaped there like any attribute. On submit, the sanitizer
strips everything `editorHTML` added. So a save with no edits stores the
same bytes (decision 2, ADR 0031 decision 4).

Direct uploads (#255, with #436/#437) answer Lexxy's `attachable_sgid` as
`blob:<key>`. The draft-25 endpoints answer `sgid` the same way.

### 8. Tables are kept. `style`, `data-language` and `class` are unchanged. (Lexxy's extras, Q7)

- **Tables: kept.** `table thead tbody tfoot tr th td caption`, with
  `colspan` and `rowspan` (digits, at most 1000) on `th` and `td`, and the
  global `class title lang`. `colgroup` and `col` are stripped: they carry
  only Lexxy's `style` widths. This is the one place this ADR deliberately
  goes beyond production Prose, which strips tables because of the
  initializer ordering. The table button is in Lexxy's toolbar, so a writer
  who uses it today loses the table's structure without warning. Tables
  add no URL, script or style surface. Under ADR 0031 decision 5, loosening
  needs no re-clean. **Owner confirmed, 2026-12-15:** allow tables.
- **`style`: still dropped**, including Lexxy's highlight colours. `mark`
  is kept, so the highlight survives without its colour. That is the same
  as production Prose. Rewriting `var(--highlight-N)` into a class would be
  new behaviour with no Prose need.
- **`data-language`: still dropped.** prose-swift's `code-highlight`
  controller runs highlight.js auto-detection on `pre code`, and never
  reads `data-language` (prose-swift `code_highlight_controller.js`).
  Keeping it would be the first exception to ADR 0031's `data-*` rule,
  with no consumer.
- **`class` stays global (Q7).** Writers are authenticated staff who edit
  only their own posts (owner decision 2). Every body is attributable.
  Lexxy's classes (`lexxy-*`, `code-token__*`, `attachment*`) and
  `twitter-tweet` need it.
  - The risk ADR 0031 named is a Tailwind overlay (`fixed inset-0 z-50`)
    from a post body. The fix belongs to the page, not the sanitizer:
    prose-swift's body container gets `contain: paint` (owner confirmed
    keeping `class`, 2026-12-15). Under CSS
    Containment, that makes the container the containing block for
    `position: fixed` descendants and clips painting to its box. An
    overlay cannot leave the body's box.
  - Named check: it must not clip Prose's full-bleed figures.
  - *Rejected:* **a class vocabulary in the sanitizer.** It would encode
    Lexxy's and Twitter's class names in the framework, and break on the
    next Lexxy theme change.

### 9. Markdown writers keep raw HTML; the save path is the gate (Q6, the re-audit)

ADR 0031 `:369` look-again, for each new writer:

| Writer | Path into a body | Decision |
|---|---|---|
| Admin and writer, Lexxy (#255) | form → `HTMLSanitizer.post` | attachments per decisions 2–7 |
| REST API (#463) | Markdown → swift-markdown `HTMLFormatter` (raw HTML passes, ADR 0065) → `HTMLSanitizer.post` on save | **Raw HTML kept**, as in Prose (`trusted: true`). Escaping it would make the API weaker than the editor and protect nothing: the same sanitizer stands behind both. An API writer may write an `<action-text-attachment>`; decision 4 limits what it can reach. |
| MCP (#464) | same converter, same save path | same |
| AI (#466) | not a body writer | The chat streams into the drawer as escaped text (owner decision 2, "escaped stream chunks"). The featured-image job writes a file, not HTML. AI text an author pastes into Lexxy is saved like any edit. |
| Newsletters | `Newsletter.apply` → `HTMLSanitizer.post` (`Newsletter.swift:197`) | unchanged |

The writers share one rule (owner decision 2, draft 36). So there is one
preset, `.post`, for every body writer. #463 and #464 must call the model's
`apply`, never set `bodyHTML` from a request any other way.

### 10. Newsletters expand for mail with their own closure (Q8)

A mail render passes a different closure to the same `RichText`:

- **Images.** ADR 0069's mail variant: Prose's digest uses width 1072, in
  the original format, because mail clients lack WebP. The URL is absolute
  through `app.cumulus.baseURL` (ADR 0042 decision 4). There is no
  `srcset`, and no `loading` or `decoding`.
- **YouTube.** A linked thumbnail (`YouTubeVideo.thumbnailURL`, stored by
  draft 25) pointing at the watch URL. Mail clients do not run iframes.
- **X.** The stored `embedHTML` blockquote. Without `widgets.js`, that is
  the fallback Twitter designs it to be.

The mailer loads attachments the same way, outside the template, because
ADR 0042 renders with an empty `RenderContext`. CumulusView needs nothing
mail-specific. The difference is app code. The same holds for every other
HTML consumer of a body (the RSS `content:encoded`, ActivityPub #473, the
API and MCP serializers): each passes its own closure. `bodyPlain` reads
the stored body, where an attachment element has no text. A caption is not
part of the plain text (Rails' `to_plain_text` writes `[caption]`; a
planned loss).

### 11. The look-again list ADR 0031 gains (Q9)

ADR 0031's look-again list is amended. Its next trigger is any new
attachment kind, any new embed host, or any change of Lexxy version: the
fidelity goldens below are pinned to 0.9.32.

## Threats and their tests

Each threat gets a test in #443. Corpus lines go in a new
`Fixtures/corpus/attachments.jsonl`, using the existing format with `source`
and `reference`.

| # | Threat | Input (abridged) | Expected |
|---|---|---|---|
| T1 | Forged reference | `<action-text-attachment sgid="blob:ffffffffffffffffffffffffffffffff" content-type="image/png">` | Stored. `RichText` renders nothing when the resolver returns `nil` (CumulusView `RichTextTests`). In prose-swift, an unknown key and a private export's key both render nothing (#450). |
| T2 | Unknown kind | `sgid="export:…"`, `sgid="BAh7CEkiCGdpZA…--9f2c"`, `sgid="blob:"`, `sgid="blob:a:b"`, `sgid="Blob:…"` | element dropped, `removals == [.element("action-text-attachment")]` |
| T3 | Smuggled HTML in `content` | `content="&lt;img src=x onerror=alert(1)&gt;"`, JSON-encoded too | `content` dropped; the element is otherwise kept |
| T4 | Nested and wrapped attachments | an attachment inside an attachment; markup and `<script>` as children; an attachment inside `<a href="javascript:…">` | emitted empty; the children are gone; `href` is dropped from `a` |
| T5 | URL sinks on the element | `url="javascript:alert(1)"`, `url="data:image/svg+xml,…"`, `url="java&#x09;script:…"`, `href="javascript:…"` | `url` and `href` dropped. A `.remoteImage` left with no `url` is dropped. |
| T6 | Hotwire attributes in an embed or attachment | `data-turbo-method`, `data-controller`, `data-action`, `data-sgid`, `data-direct-upload-id` on the element; `data-turbo-frame` and `data-conversation` inside oEmbed HTML | all dropped |
| T7 | `<script>` in oEmbed HTML | the HTML `omit_script=false` returns: `<blockquote class="twitter-tweet">…</blockquote> <script async src="https://platform.twitter.com/widgets.js" charset="utf-8"></script>` through `HTMLSanitizer()` | blockquote kept with `class`; script dropped with its content |
| T8 | Iframe to another host | added to the existing iframe set (`HTMLSanitizerTests.swift:222-236`): `https://www.youtube-nocookie.com/embed/x`, `https://www.youtube.com/embed/..%2Fx`, an iframe with a valid `src` plus `srcdoc="<script>…"`, and plus `sandbox` and `name` | the off-host forms are dropped; `srcdoc`, `sandbox` and `name` are dropped from a kept iframe |
| T9 | Raw HTML in API Markdown | Markdown `<img src=x onerror=alert(1)>`, `<a href="/admin/posts/1" data-turbo-method="delete">x</a>`, `<iframe src="https://evil.example/embed/x">` through prose-swift's converter and `HTMLSanitizer.post` | inert (a prose-swift test in #463) |
| T10 | `javascript:` in a figure link | `<figure><a href="javascript:alert(1)"><img src="/x.png"></a><figcaption>c</figcaption></figure>` | `href` dropped; the rest kept |
| T11 | Caption injection | `caption="&lt;/figcaption&gt;&lt;script&gt;x&lt;/script&gt;"` | stored as an escaped attribute; `BlobFigure` writes it as escaped text (a `RichText` test with a component that writes `caption`) |
| T12 | Attribute grammars | `presentation="gallery x"`, `content-type="text/html; charset=x"`, `content-type` over 127 bytes, `width="100%"`, `colspan="99999"` | each attribute dropped; a missing or invalid `content-type` drops the element |
| T13 | Table attributes | `<table background="javascript:…" style="…">`, `<td style onmouseover>`, `<col style>` | the attributes are dropped; `colgroup` and `col` are stripped |
| T14 | Kinds off | every attachment input through `HTMLSanitizer()` and `.comment` | element dropped (no knob, no attachment) |

Property tests (ADR 0031 decision 4) add the attachment inputs to the
fixed-point and grammar checks. The grammar checker
(`CanonicalGrammarChecker.swift`) learns the element and its attribute set.

## Tests #443 must add

- `Fixtures/corpus/attachments.jsonl`: T2–T8 and T10–T14.
- `RichTextTests` (CumulusView):
  - T1 and T11;
  - byte-identical pass-through of a body with no attachments;
  - `attachments(in:)` order;
  - gallery detection;
  - `editorHTML` round-trip: a Lexxy-shaped value → sanitize → `editorHTML`
    → sanitize stores the same bytes;
  - a nested `SafeHTML(trusted:)` attachment is parsed, not copied.
- **Fidelity goldens**, Lexxy 0.9.32's shapes, input → stored:
  - `lexxy-image` (upload, all attributes, including `data-direct-upload-id`);
  - `lexxy-gallery` (a `div` with two attachments);
  - `lexxy-remote-image` (pasted `<img>` → attachment without `sgid`);
  - `lexxy-x-embed` (Prose's JSON-encoded `content` and Lexxy's raw re-export);
  - `lexxy-youtube-embed`;
  - `table`: the existing golden changes, and keeps structure now.
- `SanitizerAllowlistAuditTests` and `docs/security/html-sanitizer-audit.md`:
  - the attachment row moves from "stripped" to decision 2's subset;
  - tables move out of "Planned losses";
  - the `ATTRIBUTES` row lists which are kept.
- prose-swift (in its ports, not #443):
  - T9 in #463;
  - T1 with a private file in #450;
  - the X/YouTube expansion goldens in #452.

## Rails analogue and the divergence

| Rails / Action Text | Cumulus | Why |
|---|---|---|
| `<action-text-attachment sgid>` stored; `sanitize` with `ATTRIBUTES` on every render | The same element stored, cut to a reference by `HTMLSanitizer` on save | ADR 0031: one gate, on save. The stored `SafeHTML` is already clean. |
| Signed global id, `expires_in: nil` | `<kind>:<id>`, unsigned; checked at expansion | No non-expiring signed tokens (ADR 0041). A key rotation does not erase images. |
| `to_attachable_partial_path` finds a partial by class name | `switch` over `AttachmentKind`s the app declared, each to a typed component | No string-to-code dispatch. The compiler checks each case. |
| `MissingAttachable` renders "☒" | `nil` renders nothing | No placeholder for a forged reference. |
| Lexxy's `rich_text_area_tag` re-renders `content` for the editor | `RichText.editorHTML(_:fields:)` | Same idea, typed fields |
| Global `allowed_tags=` widened in initializers, whose order decides what survives | `attachments:` knob next to `embeds:` | Prose's tables vanished because two initializers raced. A value cannot race. |

## Implementation touches

- **CumulusView**:
  - `Sanitizer/HTMLSanitizer.swift`: `AttachmentKind`,
    `init(embeds:attachments:)`, doc comments;
  - `SanitizerAllowlist.swift`: the attachment element rule and its
    attribute rules (`reference`, `contentType`, `presentation`); tables,
    `colspan`, `rowspan`;
  - `SanitizerSerializer.swift`: the element is emitted empty, as an
    iframe is; the reference and remote-image checks;
  - `SanitizerURL.swift`: no change (it reuses the `img src` rule);
  - new `RichText.swift` (`Template`, `Attachment`, `EditorFields`,
    `attachments(in:)`, `editorHTML`).
- **No new dependency. No change to CumulusTemplates.**
- **Tests**: as listed. The audit document is updated.
- **prose-swift** (ports, not this framework issue):
  - `Post+Sanitizer.swift`;
  - `ProseAttachments`, `BlobFigure`, `RemoteImageFigure`, `XPostEmbed`,
    `YouTubeVideoEmbed`;
  - `posts/show.html`, page show, newsletter mail content and the feed
    templates;
  - `contain: paint` on the body container.

## Named checks (unverified here)

1. **Two additions to ADR 0069's surface** (#437): a public way to rebuild
   an `Attachment` from a body element's key, content type, filename and
   size (0069's sample says "the renderer turns it back into an
   `Attachment`" but its fields have no public init); and
   `exists(_ attachment: Attachment) async -> Bool` on the attachments
   service, a stat of the public original. Without `exists`, a forged key
   renders a broken image instead of nothing.
2. **Twitter's oEmbed output.** Run one live `publish.twitter.com/oembed`
   response through `HTMLSanitizer()` in #452. Confirm that
   `data-conversation` is absent without `hide_thread` and that the
   `blockquote.twitter-tweet` shape survives.
3. **Lexxy's built `lexxy.js`.** It was read from the v0.9.32 source tag,
   not the `.gem`. #443's fidelity inputs must be re-checked against the
   gem's `app/assets/javascript/lexxy.js` (sha256 in the fixtures README),
   as the audit did for the allowlists. Lexical's own `TableNode`/`CodeNode`
   export (`colgroup`, `pre` without an inner `code`) comes from
   `@lexical/*` and is pinned only through that bundle.
4. **`contain: paint`** on prose-swift's body container does not clip
   full-bleed figures (#450 or #255).
5. **prose-swift's `code-highlight`** selects `pre code`. Lexical exports
   a code block as `<pre>` with text directly. If so, highlighting never
   runs on Lexxy content (#255). This is not a sanitizer question.

## Out of scope

- The oEmbed fetch and the `XPost`/`YouTubeVideo` models (#452).
- The editor, direct uploads and the upload endpoint (#255, #436, #437).
- Variant generation and naming (ADR 0069, #437, #438).
- Lexxy's `video`/`audio`/`source`/`embed` (no Prose need; production
  Prose strips them), `style`, `data-language`, `ol start` and `li value`.
  These remain ADR 0031's planned losses.
- Re-running against real Prose content: there is none (owner,
  2026-12-15).

## Consequences

- `HTMLSanitizer` has two knobs. Both are named sets of values the app
  declares, and neither takes a free-form list.
- Every HTML consumer of a body must expand it. One that forgets serves an
  empty element: missing content, not a hole. The feed, ActivityPub and the
  API serializers each need a closure.
- Rendering a post costs one query per embed kind present and one file
  stat per body image, made in the controller before the render.
  `attachments(in:)` collects the references first, so there is no N+1
  query.
- The writer gate is still one preset, on save, for every writer.

## Amendment 2026-12-16

Owner decision during #443. Decision 2's `content-type` rule
(`type/subtype` from `[a-z0-9.+-]`) also accepts the exact value
`image/*`, after ASCII lowercasing. No other `type/*` and no `*/*` is
accepted.

Why: Lexxy 0.9.32 writes a pasted `<img>` as an attachment with no `sgid`
and `content-type="image/*"` (the gem's built
`app/assets/javascript/lexxy.js`, line 10322, in
`ActionTextAttachmentNode.importDOM`'s `img` conversion). Under the rule as
first written, every such element failed the `content-type` check and was
dropped on save, so `.remoteImage` could never keep what this decision says
it is for: "what Lexxy makes of a pasted `<img>`". The value names no
format and is never a URL or markup, so accepting it adds no surface. The
original text above is left unedited.

## Amendment 2026-12-21 (proposed, #255)

Owner decisions for the Lexxy port. The original text above is left
unedited.

**1. A fourth app kind, `file`.** A body may refer to a file that is not an
image, such as a video or a PDF, as `sgid="file:<ObjectID>"`. The id names a
prose-swift `BodyFile`, whose bytes are in private storage (ADR 0092). This
is the "new attachment kind" that decision 11 asks to look at again:

- **Sanitizer:** no framework change. `file:<24 hex>` fits decision 2's
  grammar, and the file's `content-type` fits its rule. prose-swift adds
  `.file` to `HTMLSanitizer.post`. `<video>` and `<audio>` stay out of what a
  body may contain; only the component writes them.
- **Expansion:** decision 4's rule holds. The component resolves only an
  existing `BodyFile`; a forged id renders nothing. An export has no
  `BodyFile`, so no id can name one. The element is chosen from the stored
  file's `inlineType`, never from the body's `content-type` attribute.
- **Output on pages:** a `<figure class="attachment attachment--file">`.
  A video or audio file is a player with controls that loads only its
  metadata and never starts by itself. A PDF is a link that opens it in a new
  tab, in the browser's own viewer. It is not embedded in the page, because
  Safari on iPhone shows only the first page of an embedded PDF and Chrome on
  Android may show none. Any other file is a download link. Every caption
  shows the caption, or the name and size; a player's and a PDF's also have a
  download link, which is the way out when a browser cannot decode a file.
- **Output elsewhere:** the feed, mail, API, ActivityPub and Markdown export
  carry an absolute link, not a player.
- **Editor:** `.file(…, previewable: false)`. Lexxy 1.0.4 shows a video,
  audio file or PDF as a file with its name, not as a player
  (`action_text_attachment_node.js`, `createDOM`). Writers see the player in
  the preview.
- **Access:** the address works for anyone who has it, as an image's URL
  does, even when the post is for paid members.

**2. Raw YouTube iframes become attachments when a body opens in Lexxy.**
Decision 6 keeps a Markdown writer's iframe in the stored body, and that does
not change. Lexxy has no node for an iframe and would drop it at the first
autosave. So prose-swift replaces each iframe that matches `.youTube` with a
`youtube_video:<id>` attachment before it calls `RichText.editorHTML`,
creating the `YouTubeVideo` if there is none. The stored body changes only
when the writer edits it. If a record cannot be created, the editor must not
open with the video missing.

**3. Lexxy 1.0.4, not 0.9.32.** This is decision 11's other trigger. The
fidelity goldens are re-captured from 1.0.4's own output in a browser, and
any difference is recorded here before the editor merges. One is known from
the source: 1.0.4 may write `href` on an attachment, which decision 2 drops.

**4. One multipart request per upload.** ADR 0069 decision 3 sketched Rails'
two-step direct upload for #255, "later". It is not built. A small script
pinned as `@rails/activestorage` gives Lexxy the `DirectUpload` class it
imports, over an `.acceptingUploads` route.
