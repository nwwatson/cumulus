# Issue #443: View: sanitizer preset for attachments and embeds, plus the M5 writer re-audit (per the ADR from draft 07)

## Understanding

Build what **ADR 0075** (accepted 2026-12-15, extends 0031) decided. The
issue's last section, "Changes from the accepted M5 ADRs (2026-12-15)",
overrides the earlier text, so despite the title there is **no third
preset**. The work is:

1. `HTMLSanitizer` gains a second knob, `attachments: Set<AttachmentKind>`,
   and the framework kind `.remoteImage`. With a non-empty set the rich-text
   policy keeps `<action-text-attachment>`, emitted **empty**, with a
   cut-down attribute list and an **unsigned** reference
   `sgid="<kind>:<id>"`.
2. Tables are kept by the rich-text policy for every caller (`table thead
   tbody tfoot tr th td caption`, numeric `colspan`/`rowspan`). `class`
   stays global. `style`, `data-*`, `srcset`, `sizes` and `decoding` stay
   dropped.
3. A new public `RichText` view in CumulusView expands each stored element
   at render through an app closure, and offers `attachments(in:)` and
   `editorHTML(_:fields:)`.
4. Tests: `attachments.jsonl`, `RichTextTests`, six new fidelity goldens,
   the changed `table` golden, property and grammar-checker growth, the
   allowlist audit tests; and the M5 writer re-audit in
   `docs/security/html-sanitizer-audit.md`.

`HTMLSanitizer.comment` does not change at all.

### Prose and upstream sources read (prose-rails at `c176ff7`)

- `config/initializers/action_text.rb` (8 lines): the lists are assigned in
  `after_initialize`.
- `app/views/x_posts/_x_post.html.erb`: `<div class="x-post-embed"
  data-controller="x-post-widget">` around `sanitize x_post.embed_html,
  tags: %w[blockquote a p br], attributes: %w[href class cite
  data-conversation]`, or a `<blockquote><a href=url>url</a></blockquote>`
  fallback.
- `app/views/youtube_videos/_youtube_video.html.erb`: the fixed iframe; it
  is already the `youtube` fidelity golden.
- `app/views/active_storage/blobs/_blob.html.erb`: the figure the app's
  `BlobFigure` ports (app code, not this issue).
- `app/javascript/lib/action_text.js`: `sgid`, `content-type="text/html"`,
  `content=JSON.stringify(html)`.
- `app/models/x_post.rb:10-12`: `omit_script=true`, never `hide_thread`.

**Not read by the planner:** Lexxy 0.9.32's built `lexxy.js`. ADR 0075's
survey table was read from the source tag, and its named check 3 hands the
re-check against the gem to this issue. It is step 2 below.

### What is on master today (verified)

- `Sources/CumulusView/Sanitizer/`: `HTMLSanitizer.swift` (one public init
  `init(embeds:)`, an internal init with `policy`/limits),
  `SanitizerAllowlist.swift` (`keptElementNames` = 45,
  `ElementRule`, `AttributeRule`, `elementAttributes`,
  `globalAttributeNames`), `SanitizerSerializer.swift` (one pass; `iframe`
  is the model for "kept, emitted empty"), `SanitizerURL.swift`,
  `HTMLTokenizer.swift` (`position` is `private(set)`, readable).
- `<action-text-attachment>` has no rule, so it is `.strip`: tag removed,
  content kept. Table elements are `.strip` too.
- No `RichText` type exists anywhere in `Sources/`, `Tests/` or `Plugins/`.
- ADR 0069's `Attachment` is **not built** (#437 is open and blocked).
- The 624-entry corpus and the 8 fidelity inputs contain no
  `action-text-attachment`. Nine corpus inputs contain a table element; in
  five (`mxss.jsonl`) it sits inside `<math>`, which is dropped with its
  content, so only four change (see Test Strategy).
- Planner probe (Swift 6.4.4, `-swift-version 6 -warnings-as-errors`,
  stub protocol): ADR 0075 decision 4's `RichText` shape typechecks,
  including passing a method of a `Sendable` struct (`attachments.web`) as
  the `@escaping @Sendable` closure, `EditorFields.content(any Template)`
  as `Sendable`, and an enum case with a defaulted associated value
  (used by the grammar checker below). **Not probed on Swift 6.2** — step 9.

### Interpretations this plan fixes (each goes in the PR body)

ADR 0075 is the contract. Where it is silent or its sample disagrees with
its own rule, this plan reads it as follows. None adds API beyond the ADR
except I1, which the ADR's prose requires.

- **I1. `RichText.Attachment` also carries `filename: String?` and
  `byteSize: Int?`.** Decision 4's sketch omits them, but decision 2 keeps
  `filename`/`filesize` "for the figcaption's fallback and the editor", and
  named check 1 and ADR 0069's `Attachment(rebuiltFrom:)` need "key, content
  type, filename and size". Without the two fields #437 cannot rebuild an
  `Attachment`. `byteSize` is the name ADR 0069 and `EditorFields.file` use.
- **I2. Attributes are written in source order.** Decision 2 says so. The
  ADR's "What `.post` stores" sample shows `content-type` before `alt`,
  which is not the input's order; the sample is illustrative. The goldens
  pin source order.
- **I3. With a non-empty `attachments` set, the element owns its content
  whether it is kept or dropped.** Everything up to the matching end tag
  (counting nested `action-text-attachment` start tags; a `/>` does not
  close it) is discarded and not reported, as `iframe` content is today.
  A dropped element reports one `.element("action-text-attachment")`. With
  an **empty** set the element stays `.strip`, exactly as today, so
  `HTMLSanitizer()`, `HTMLSanitizer(embeds:)` and `.comment` are unchanged
  byte for byte.
- **I4. A present `sgid` must match, even an empty one.** `sgid` with kind
  `remote_image` is refused: that kind has no ids. A remote image is "no
  `sgid` attribute at all, plus a usable `url`".
- **I5. A remote image's `url` must be non-empty after cleaning.**
  `SanitizerURL.cleaned` accepts an empty value as relative; an empty `url`
  names nothing, so the element is dropped.
- **I6. `colspan`/`rowspan`:** 1 to 4 ASCII digits whose value is at most
  1000, written as given. (ADR: "digits, at most 1000".)
- **I7. `content-type`** is ASCII-lowercased, then must be
  `type "/" subtype`, both non-empty, bytes from `[a-z0-9.+-]`, at most 127
  bytes. Lowercasing is not a reported removal (`loading` is the precedent).
  `presentation` is byte-exact `gallery`.
- **I8. `Attachment.presentation` is decided by the parent alone:**
  `.gallery` exactly when the element's direct parent is a `div` whose
  `class` has the token `attachment-gallery`. The stored `presentation`
  attribute is not read for it (decision 5: "not trusted for layout").
- **I9. Content inside a kept attachment element is not reported by
  `removals(in:)`**, following `iframe` (`matchingIframe` pins that today).
  `removals(in:)`'s doc comment gains that sentence.
- **I10. `content-type="image/*"` is accepted (owner, 2026-12-16).** Lexxy
  writes a pasted `<img>` as an attachment with no `sgid` and
  `content-type="image/*"` (`lexxy.js:10322`), which I7's `[a-z0-9.+-]`
  subtype grammar would reject, dropping every pasted image. The exact
  value `image/*` (after lowercasing) is therefore also valid; no other
  `type/*` is. A dated amendment note (2026-12-16) is appended to the end
  of ADR 0075, leaving its original text unedited. `CanonicalGrammarChecker`
  and the review oracle learn the same rule; the `lexxy-remote-image`
  golden keeps the element; `attachments.jsonl` pins that `text/*`,
  `*/*` and `image/**` are still dropped.

### Corrections found at build time (2026-12-16)

- `owasp.jsonl`: three expectations change, not four. U+00A0 is not tag
  whitespace, so the `-verbatim` lines tokenize differently:
  `owasp-050` → `<table></table>`; `owasp-050-verbatim` stays `""`;
  `owasp-051` → `<table><td></td></table>`; `owasp-051-verbatim` →
  `<table></table>`. Write the values the sanitizer returns and list each.
- Lexxy never exports `data-direct-upload-id` (it is import-only,
  `lexxy.js:16614`). The `lexxy-image` input may keep it as an
  editor-accepted attribute, but the PR body says that input is not pure
  export output.

## Milestone

**M5** ("Rails Prose can be turned off", PRD §5). The Prose needs that pull
it: images in post, page and newsletter bodies (#450), X and YouTube paste
embeds (#452), the Lexxy editor (#255), and the new Markdown writers
(#463 REST, #464 MCP) that ADR 0031 `:369` says need a look-again first.

## ADR Coverage

**Covered. No `/design-api` needed.**

- **ADR 0075** (accepted) covers every new app-facing name:
  `HTMLSanitizer.AttachmentKind`, `.remoteImage`,
  `HTMLSanitizer.init(embeds:attachments:)`, `RichText`,
  `RichText.Attachment`, `RichText.Attachment.Presentation`,
  `RichText.EditorFields`, `RichText.attachments(in:)`,
  `RichText.editorHTML(_:fields:)`. It is itself the "`extends 0031`
  record" the issue's first acceptance criterion asks for.
- **I1** (`filename`, `byteSize` on `RichText.Attachment`) is not in the
  ADR's code sketch but is required by its decision 2 and named check 1.
  Flag it in the PR body; if the reviewer wants it recorded, that is a
  short extends-0075 note, not a redesign.
- ADR 0031 (base policy), 0065 (`.comment`, unchanged) and 0069
  (`Attachment`, built by #437, **not** used here) are read-only inputs.
- Accepted ADRs are not edited, except the one-line "extended by" and
  "done" pointer notes that `0031` already carries for 0065 (lines 4 and
  368).

## Files to Touch

Sources (CumulusView only; no `Package.swift` change, no new dependency,
no `import`):

- `Sources/CumulusView/Sanitizer/HTMLSanitizer.swift` — add
  `AttachmentKind`, `attachments` stored set, public
  `init(embeds:attachments:)` replacing `init(embeds:)` (defaults keep
  every call site compiling), `attachments:` on the internal init (default
  `[]`), pass usable kinds to the serializer, rewrite the type doc comment
  (two knobs, tables), add I9 to `removals(in:)`.
- `Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift` — add
  `tableElementNames` (8), `ElementRule.attachment`, `attachmentElementName`,
  `attachmentAttributes` (its own table, no global attributes),
  `AttributeRule` cases `.reference`, `.contentType`, `.presentation`,
  `.span`; `colspan`/`rowspan` on `th`/`td`; doc comment lists every
  addition and cites ADR 0075.
- `Sources/CumulusView/Sanitizer/SanitizerAttachment.swift` — **new**,
  internal. The one reading of the reference grammar, shared by the
  serializer and `RichText`: parse a start tag's attributes into kind, id,
  url, content type and the typed text/number fields; kind-name and id
  validators.
- `Sources/CumulusView/Sanitizer/SanitizerSerializer.swift` — handle
  `.attachment` (kept empty or dropped, content skipped), the new attribute
  rules, `url` only on a remote image; make the attribute-value escaper
  callable from `RichText` (drop `private`).
- `Sources/CumulusView/RichText.swift` — **new**, public. `RichText`,
  `Attachment`, `Presentation`, `EditorFields`, `attachments(in:)`,
  `editorHTML(_:fields:)`.
- `Sources/CumulusView/Sanitizer/SanitizerURL.swift` — **no change** (the
  `img src` rule is reused).
- `Sources/CumulusView/TurboStream.swift`, `HTMLBuffer.swift`,
  `HTMLTokenizer.swift` — **must not change** (#440 edits `TurboStream`;
  `HTMLBuffer` is fenced by the #14 plan).

Tests:

- `Tests/CumulusViewTests/Sanitizer/HTMLSanitizerAttachmentTests.swift` —
  **new** suite, named cases for decision 2 and the issue's named tests.
- `Tests/CumulusViewTests/RichTextTests.swift` — **new** suite.
- `Tests/CumulusViewTests/Sanitizer/HTMLSanitizerTests.swift` — table
  element/attribute cases; `table`/`td` leave the stripped list; T8 iframe
  additions.
- `Tests/CumulusViewTests/Sanitizer/SanitizerFixtures.swift` — fixture
  kinds, the `post` sanitizer with attachments, checker kind names.
- `Tests/CumulusViewTests/Sanitizer/CanonicalGrammarChecker.swift` — the
  checker's own copy of tables and of the attachment grammar; new
  reject/accept cases.
- `Tests/CumulusViewTests/Sanitizer/SanitizerCorpusTests.swift` — load and
  pin `attachments.jsonl`; run it with kinds on and off; run the existing
  corpus under the attachments sanitizer.
- `Tests/CumulusViewTests/Sanitizer/SanitizerFidelityTests.swift` — 14
  cases, two sanitizers.
- `Tests/CumulusViewTests/Sanitizer/SanitizerPropertyTests.swift` —
  attachment sanitizers, `attachmentFragments`, a coverage floor, a third
  oracle dump.
- `Tests/CumulusViewTests/Sanitizer/SanitizerAllowlistAuditTests.swift` —
  recorded-difference tables updated; new attachment-attribute test.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/attachments.jsonl` —
  **new**.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/owasp.jsonl` — four
  `expected` values change (tables kept).
- `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/README.md` — the new
  file's row, its checks, the changed lines.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/fidelity/table/expected.html`
  — changes: structure kept.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/fidelity/{lexxy-image,lexxy-gallery,lexxy-remote-image,lexxy-x-embed,lexxy-youtube-embed,x-oembed}/{input,expected}.html`
  — **new**.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/fidelity/README.md` — new
  rows with `lexxy.js` line numbers; "table structure" leaves the losses.
- `Tests/CumulusViewTests/Sanitizer/Fixtures/upstream/lexxy-0.9.32.txt` and
  `upstream/README.md` — a `[client-attachment-attributes]` section (the
  editor's accepted attributes on the element) with its line numbers.

Docs and tools:

- `docs/security/html-sanitizer-audit.md` — element/attribute rows, Lexxy
  table, planned losses, the new "M5 re-audit" section, refreshed
  "Independent checks" figures.
- `docs/adr/0031-html-sanitizer.md` — pointer notes only: status line
  "extended by 0075", and "(done: ADR 0075, #443)" on the two look-again
  bullets (`class` before non-admin writers; before API/MCP/AI/attachments).
- `tools/review/sanitizer-oracle/oracle.py`, `README.md`, `baseline.txt`,
  new `baseline-attachments.txt` — the review-time html5lib oracle learns
  tables and the attachment element, and is re-run.
- `docs/issues/m5/README.md` — tick line 455, `- [ ] #443 (16-view-sanitizer-attachments-and-embeds)`.

## Order of Operations

Each step ends with `swift build --build-tests` clean; steps 3–8 end with
the named suites green.

0. `git fetch origin`; rebase onto `origin/master`. Sessions on #436, #440,
   #441, #442, #480 and #435 run in parallel. If `TurboStream.swift` or
   `docs/issues/m5/README.md` conflicts, take theirs and re-apply only the
   one-line tick.

1. **Fixtures first (no code).** Write `table/expected.html`:

   ```
   <figure class="lexxy-content__table-wrapper"><table><tbody><tr><th class="lexxy-content__table-cell--header"><p>Name</p></th><th class="lexxy-content__table-cell--header"><p>Value</p></th></tr><tr><td><p>alpha</p></td><td><p>1</p></td></tr></tbody></table></figure>
   ```

   (keep the file's existing trailing-newline state). Change the four
   `owasp.jsonl` `expected` values by hand: `owasp-050` and
   `owasp-050-verbatim` become `<table></table>`; `owasp-051` and
   `owasp-051-verbatim` become `<table><td></td></table>`. The five
   `mxss.jsonl` lines with `<table>` inside `<math>` stay `""`.

2. **Named check 3: read the gem.** Download `lexxy-0.9.32.gem` from
   `https://rubygems.org/downloads/`, verify sha256 `f4139804085bd877…`
   (full value in `Fixtures/upstream/README.md`), unpack into the
   scratchpad, and confirm `app/assets/javascript/lexxy.js` has sha256
   `16b7d2ce27169a02…` (`Fixtures/fidelity/README.md`). Find in it, and
   record line numbers for: the attachment node's export (attribute order
   `sgid previewable url alt caption content-type filename filesize width
   height presentation`, nulls omitted), the pasted-`<img>` import, the
   gallery node's `div` classes, the custom attachment node's export
   (`sgid content content-type`), and the editor's accepted attribute list
   (`alt caption content content-type data-direct-upload-id data-sgid
   filename filesize height presentation previewable sgid url width`).
   Write the six fidelity inputs from what the file says. If the built file
   disagrees with ADR 0075's survey table, the file wins for the *input*;
   say so in the PR body. The gem is read, never run, and never committed.

3. **Tables.** `tableElementNames = ["table", "thead", "tbody", "tfoot",
   "tr", "th", "td", "caption"]`, each `.keep(isVoid: false)` under
   `.richText` only. `keptElementNames` stays the 45 (the audit test
   `railsTags` depends on it). `.span` on `th`/`td` `colspan`/`rowspan`
   (I6). `colgroup`/`col` stay unlisted, so stripped. Update
   `HTMLSanitizerTests`, the checker's lists, and the audit test's tables
   (below). Verify: `HTMLSanitizerTests`, `SanitizerFidelityTests`,
   `SanitizerCorpusTests`, `SanitizerPropertyTests`,
   `SanitizerAllowlistAuditTests`.

4. **`AttachmentKind` and the init.**

   ```swift
   public struct AttachmentKind: Sendable, Hashable {
       public init(_ name: String)
       public static let remoteImage: AttachmentKind   // "remote_image"
   }
   public init(embeds: Set<Embed> = [], attachments: Set<AttachmentKind> = [])
   ```

   The name is stored as bytes and is internal. A name outside
   `[a-z][a-z0-9_]{0,31}` is kept as given and matches nothing (filter
   usable kinds in `run`, as `isUsableEmbed` does). `///` docs with the
   Rails analogue from the ADR.

5. **`SanitizerAttachment` + serializer.** For `.attachment`:
   - kinds empty: behave as `.strip` (I3). Nothing else changes.
   - else: `defer` skipping to the matching end tag (nested count, `/>`
     ignored). Decide on the **first occurrence** of `sgid`, `content-type`
     and `url`, values with NUL removed and CR as LF as for every attribute:
     - `content-type` missing or invalid (I7): drop.
     - `sgid` present: must be `<kind>:<id>`, kind in the set and not
       `remote_image`, id 1–64 bytes of `[A-Za-z0-9_-]`; else drop (I4).
     - `sgid` absent: `.remoteImage` in the set and `url` cleaned by
       `SanitizerURL.cleaned(_, allowing: imageSchemes)` and non-empty
       (I5); else drop.
     - depth: as `iframe`, dropped when `openElements.count >=
       maximumDepth`.
   - kept: write `<action-text-attachment`, the kept attributes in source
     order, `></action-text-attachment>`, under the same byte-limit guard as
     `iframe`. Attribute rules: `sgid` as given; `content-type` lowercased;
     `url` cleaned, and only when there is no `sgid` (with a `sgid` it is
     dropped and reported); `caption`, `alt`, `filename` text; `filesize`,
     `width`, `height` digits; `presentation` exactly `gallery`. No
     `class`/`title`/`lang`: `rule(forAttribute:on:policy:)` must not fall
     back to the global table for this element. Everything else is reported
     as `.attribute(element: "action-text-attachment", name:)`.
   - `rule(forElement:policy:)` returns `.attachment` only for `.richText`;
     `.comment` keeps `.strip`.

6. **`HTMLSanitizerAttachmentTests`**, `attachments.jsonl`, the corpus,
   fidelity, checker, property and audit test changes (Test Strategy).

7. **`RichText`.**

   ```swift
   public struct RichText: Template {
       public init(html: SafeHTML, attachment: @escaping @Sendable (Attachment) -> (any Template)?)
       public static func attachments(in html: SafeHTML) -> [Attachment]
       public static func editorHTML(_ html: SafeHTML, fields: (Attachment) -> EditorFields?) -> String

       public struct Attachment: Sendable, Hashable {
           public let kind: HTMLSanitizer.AttachmentKind
           public let id: String?            // nil for .remoteImage
           public let url: String?           // .remoteImage only
           public let contentType: String
           public let caption: String?
           public let alt: String?
           public let filename: String?      // I1
           public let byteSize: Int?         // I1, from `filesize`
           public let presentation: Presentation?
           public let width: Int?
           public let height: Int?
           public enum Presentation: Sendable, Hashable { case gallery }
       }
       public enum EditorFields: Sendable {
           case file(url: String, filename: String, byteSize: Int, previewable: Bool)
           case content(any Template)
           case unchanged
       }
   }
   ```

   `Attachment` has no public initializer; tests and apps get one from
   `attachments(in:)`.

   One internal scan drives all three entry points:
   - Work on `Array(html.value.utf8)` with `HTMLTokenizer(preprocessed:)`.
     Do **not** normalize newlines: pass-through must be byte-identical.
     Never use `Character`/`String` search on markup.
   - Read `tokenizer.position` before and after each `next()`. Bytes of
     every token that is not part of an attachment element are copied
     verbatim by range (coalesce runs; append with
     `buffer.raw(SafeHTML(trusted: String(decoding: slice, as: UTF8.self)))`).
   - Fast path: if the bytes hold no ASCII-case-insensitive
     `<action-text-attachment`, `render` is `buffer.raw(html)`.
   - Keep a stack of open element names with an "is gallery `div`" flag;
     void names (`br hr img` and the other HTML void elements) are not
     pushed; an end tag pops to the innermost match. For `script`, `style`,
     `textarea`, `title`, `xmp`, `noembed`, `noframes`, `noscript`, `iframe`
     and `plaintext` in a hand-built `SafeHTML`, call
     `skipRawText(endingAt:)`/`skipToEnd()` and copy those bytes verbatim, so
     markup-looking text inside them is never read as an attachment.
   - At an `action-text-attachment` start tag: parse with
     `SanitizerAttachment` (any well-formed kind name is accepted here; the
     closure's `default: return nil` handles unknown kinds), skip to the
     matching end tag, and emit nothing from the element itself. If it does
     not parse (no content type, bad reference), it renders nothing and is
     not in `attachments(in:)`.
   - `render`: call `attachment(parsed)`; non-nil renders
     `template.render(into: &buffer, context: context)`; `nil` writes
     nothing. Attribute values reach the closure only as typed values.
   - `attachments(in:)`: the parsed values in document order, duplicates
     kept.
   - `editorHTML`: non-attachment bytes verbatim; for each element, `nil`
     omits it; otherwise re-write `<action-text-attachment` + the element's
     recognised attributes in their stored order, escaped with the
     serializer's attribute escaper, then:
     - `.file`: `url`, `filename`, `filesize`, `previewable`
       (`"true"`/`"false"`); `filename`/`filesize` replace the stored ones
       in place when present, else are appended; `url` and `previewable` are
       appended;
     - `.content(template)`: append `content` =
       `template.renderedHTML()` attribute-escaped;
     - `.unchanged`: nothing;
     then `></action-text-attachment>`.
   - `///` docs on every public name: Rails analogue (`ActionText::Content#
     render_attachments` and partials; Lexxy's `rich_text_area_tag` for
     `editorHTML`), and the divergence (typed closure, `nil` renders
     nothing, no "☒").

8. **Docs:** audit document, ADR 0031 pointer notes, fixture READMEs, the
   ledger tick.

9. **Gates.** `swift format --in-place --recursive Sources Tests Plugins`,
   then `bin/check` green; state the result in the PR body. Build and run
   `CumulusViewTests` in a `swift:6.2-noble` container on its native
   filesystem with a timeout (the `RichText` shape was probed on 6.4 only;
   the lowercase-hyphenated fixture directories are a case-sensitivity
   check too). The CLI generator is untouched, so
   `CUMULUS_GENERATOR_BUILD=1` is not needed.

10. **Review-time oracle.** Extend `oracle.py`'s own allowlist (tables,
    `colspan`/`rowspan`, and an `--preset attachments` that admits the
    element with decision 2's attributes and requires it to be empty),
    extend `oracleDump` to write `sanitizer-attachments.jsonl`, run all
    three presets, and record `parsed=… outputs-with-findings=0` in
    `baseline.txt` and `baseline-attachments.txt` and in the audit
    document. It needs network for `pip`; if that is not available, say in
    the PR body that the oracle was **not** re-run and leave the old figures
    marked as pre-#443. Do not invent figures.

11. **PR body** carries: the `bin/check` result; I1–I9; the T1–T14 and
    acceptance-criteria tables below; the changed goldens line by line; and
    this paragraph for #437:

    > **What #437 plugs in.** Nothing in CumulusView changes. `RichText`
    > takes a closure, so it does not import or name ADR 0069's
    > `Attachment`. #437 must ship the two additions ADR 0069 already
    > accepts: `Attachment(rebuiltFrom:)` — built from
    > `RichText.Attachment`'s `id` (as `AttachmentKey`), `contentType`,
    > `filename` and `byteSize` — and `req.attachments.exists(_:) async ->
    > Bool`, true only for a file in public storage. Since CumulusView
    > cannot be imported by name from the attachment's home without a
    > dependency decision, `rebuiltFrom` should take those four values (or
    > the app writes the two-line adapter); that is #437's call. prose-swift
    > (#450, #452, #255) then writes `ProseAttachments.load`/`web`/
    > `editorFields` and the `attachmentKey`/`objectID` extensions, and
    > upload endpoints answer `sgid` as `blob:<key>`. Until then a `.blob`
    > reference is stored and renders nothing.

## Test Strategy

Swift Testing throughout. Bytes are compared as `Array(x.utf8)`. No corpus
or fidelity update mode exists or may be added: every `expected` is written
or read by hand.

Shared fixtures (`SanitizerFixtures`): `blob = AttachmentKind("blob")`,
`xPost = AttachmentKind("x_post")`, `youTubeVideo =
AttachmentKind("youtube_video")`; `post = HTMLSanitizer(embeds: [youTube],
attachments: [blob, .remoteImage, xPost, youTubeVideo])`.

### `HTMLSanitizerAttachmentTests` (new suite "HTMLSanitizer attachments")

- `attachmentAttributeAllowlist` — one element with every attribute Action
  Text and Lexxy know plus `class style id title lang onclick data-sgid
  data-direct-upload-id href previewable content`; output is exactly the
  decision-2 subset in source order; `removals` lists each dropped
  attribute.
- `attachmentContentCannotSmuggleHTML` — `content` holding `<script>`,
  `<img src=x onerror=…>`, entity-encoded `javascript:`, and the
  `JSON.stringify` form; `content` is gone, the element is otherwise kept,
  and the output has no `script`, `onerror` or `javascript` bytes.
- `referenceGrammar` (arguments) — T2's five, plus `sgid=""`,
  `sgid="remote_image:x"`, a 65-byte id, a 64-byte id (kept), `sgid`
  doubled with a bad first value, a kind not in the set.
- `remoteImage` — kept with `http`, `https`, relative; dropped for
  `javascript:`, `data:`, `java&#x09;script:`, empty `url`, missing `url`,
  and when `.remoteImage` is not in the set; `url` on a referenced
  attachment is dropped and reported.
- `contentTypeAndValueGrammars` — T12's rows; `IMAGE/PNG` stored as
  `image/png` with no removal.
- `emittedEmpty` — text, markup, `<script>`, a nested attachment, and an
  unterminated element (rest of input gone); I9's `removals == []` for a
  kept element with content.
- `invalidKindMatchesNothing` — `AttachmentKind("Blob")`, `""`, a 33-byte
  name, `"a:b"`.
- `srcsetSizesDecodingNeverStored` — `img srcset sizes decoding` dropped
  under `post`.
- `commentPresetIgnoresAttachments` — a Lexxy image, an X embed and a
  table through `.comment`: no `action-text-attachment`, `table`, `figure`
  or `iframe` bytes; and each equals what `.comment` returned before this
  change (literal expected strings).
- `kindsOffIsUnchanged` — `HTMLSanitizer()` and `HTMLSanitizer(embeds:
  [youTube])` strip the element and keep its text, as today.
- `depthAndByteLimits` — the element at the depth limit is dropped; at a
  small byte limit the output stays a fixed point.

### `HTMLSanitizerTests` (changed)

- "every table element round-trips" over `tableElementNames`; the count is
  8; they are disjoint from the tokenizer-state elements.
- The stripped-elements arguments at line 71 lose `table` and `td` and gain
  `colgroup` and `video`. Not a regression: owner decision 2026-12-15.
- `colspan`/`rowspan`: `1`, `1000`, `0999` kept; `1001`, `99999`, `00001`,
  `2x`, empty dropped; dropped on any element but `th`/`td`.
- T13: `<table background style>`, `<td style onmouseover>`, `<col style>`.
- T8: `refusedIframe` gains `https://www.youtube-nocookie.com/embed/x` and
  `https://www.youtube.com/embed/..%2Fx`; a new case shows `srcdoc`,
  `sandbox` and `name` dropped from a kept iframe.

### Corpus

- `attachments.jsonl`, loaded on its own like `comment.jsonl`
  (`CorpusEntry.attachmentsFile`, `attachmentsCount` pinned,
  `everyCorpusFileIsListed` and `citations` updated). `expected` is
  `SanitizerFixtures.post`'s output. Ids start `attachment-`. `source` is
  "ADR 0075 threats (#443)"; `reference` names the threat row and the Lexxy
  or Prose file. Lines for T2–T8 and T10–T14, plus the issue's list: nested
  attachments, an attachment inside `<a href="javascript:…">`, oversized
  values (a 65-byte id, a 128-byte content type, a long caption), duplicate
  attributes (first wins), and an obfuscated scheme in each URL attribute
  (`url`, `href`).
- `attachmentPayload(entry:)` — under `post`: checker accepts with
  attachment kinds, equals `expected`, fixed point, no removals in output.
- `attachmentPayloadKindsOff(entry:)` (T14) — under `HTMLSanitizer()`,
  `HTMLSanitizer(embeds: [youTube])` and `.comment`: the output has no
  `<action-text-attachment` bytes, the checker (no kinds / comment grammar)
  accepts, fixed point, no removals.
- `payload(entry:)` gains: `SanitizerFixtures.post` returns the same
  `expected` for all 624 existing entries. With `existingCorpusUnderComment`
  that is "the whole existing corpus passes under every preset".
- Four `owasp.jsonl` expectations change (step 1): tables are kept. Read
  each: the `background` attribute is gone and nothing else is left.

### Fidelity (`SanitizerFidelityTests`)

`cases` grows from 8 to 14; `caseCount` pins 14. Every case runs under
`SanitizerFixtures.post`. The eight old cases and `x-oembed` also run under
`HTMLSanitizer(embeds: [youTube])` and must give the same golden.

- `table` — changed (step 1).
- `lexxy-image` — an upload with every attribute, including
  `data-direct-upload-id`, `previewable` and `url`.
- `lexxy-gallery` — `<div class="attachment-gallery attachment-gallery--2">`
  with two attachments; the `div` and its `class` survive.
- `lexxy-remote-image` — the no-`sgid` form.
- `lexxy-x-embed` — Prose's `JSON.stringify` `content` and Lexxy's raw
  re-export, two elements; both store as `sgid` + `content-type` only.
- `lexxy-youtube-embed` — the same for the video kind.
- `x-oembed` — the X partial's output: the wrapper `div` with
  `data-controller`, a `blockquote class="twitter-tweet"
  data-conversation="none"` with `p lang dir`, links, and a trailing
  `widgets.js` `<script>`. Built from the partial and Twitter's documented
  oEmbed shape, not fetched (ADR named check 2 belongs to #452). Expected:
  `data-controller`, `data-conversation` and `dir` gone, script gone with
  its content, `class` and `lang` kept. Also asserted under
  `HTMLSanitizer()`, the preset draft 25 will use (T7).

### Properties (`SanitizerPropertyTests`)

- `attachmentSanitizers`: `post`, `post` at depth 1 and 2, checked with the
  rich-text grammar plus kinds. Added to `sanitizers`, so the `corpus`
  property covers them; the corpus loop adds `CorpusEntry.attachments`.
- `HostileInput.attachmentFragments = fragments + […]` (`fragments` itself
  is not edited): `action-text-attachment`, ` sgid=`, `"blob:abc"`,
  `"x_post:6760a1f2c3d4e5f6a7b8c9d1"`, `"BAh7--x"`, ` content-type=`,
  `"image/png"`, ` url=`, ` content=`, ` caption=`, ` presentation=`,
  `"gallery"`, ` colspan=`, whole valid start and end tags, `<table>`,
  `<tr>`, `<td>`.
- `generatedAttachments` — 20,000 inputs from each list through the three
  sanitizers, with a floor on outputs that contain a kept element
  (`minimumKeptAttachments`: measure, set to about half, record the date).
- `firstNameOutsideAllowlist` learns `.attachment` (allowed only when the
  sanitizer has kinds) and the table rows.
- `smallLimit` gains the attachments sanitizer at 64 bytes.
- The `generated` floors are minimums and tables only raise depth hits;
  re-measure and update the recorded figures in the comment and the audit
  document.

### `CanonicalGrammarChecker`

Typed again from ADR 0075, sharing no code with `Sources`:
`Grammar.richText(embeds:attachments: [String] = [])`; the 8 table names;
`colspan`/`rowspan` on `th`/`td` with the I6 rule; the element name allowed
only with kinds (the name check must admit `-`, for this one name only);
its attribute set with no `class`/`title`/`lang`; `content-type` required;
`sgid` kind in the list and not `remote_image`; no `sgid` requires `url`
with the image schemes and `remote_image` in the list; `url` with `sgid` is
a violation; the start tag must be followed at once by its end tag. New
`rejects` rows for each rule and `accepts` rows for a referenced element, a
remote image and a table.

### `SanitizerAllowlistAuditTests`

- `ourElements` = kept ∪ tables ∪ `iframe` ∪ `action-text-attachment`.
- `elementsProseHasAndWeDropped` becomes empty; `elementsWeAddedOverProse`
  gains the 8 table names (reason: ADR 0075 decision 8, owner 2026-12-15).
- `ourAttributes` also unions `attachmentAttributes`.
  `attributesProseHasAndWeDropped` keeps `abbr` (reword: `td` is kept now,
  `abbr` still is not), `name`, `xml:lang`, `previewable`, `content`.
  `attributesWeAddedOverProse` gains `colspan`, `rowspan`.
- `lexxyServerLosses` loses `table tbody tr th td`.
- New `attachmentAttributeSubset`: of actiontext's 12 `ATTRIBUTES`, each is
  in `attachmentAttributes` or in a recorded table (`href`, `previewable`,
  `content`, each with its reason; `url` noted as remote-image only); the
  only name we keep beyond `ATTRIBUTES` is `alt` (Lexxy's); every name in
  the new `[client-attachment-attributes]` section is kept or recorded
  (`data-sgid`, `data-direct-upload-id` join the dropped table).

### `RichTextTests` (new suite "RichText")

- `forgedAttachmentRendersNothing` (T1) — a stored `blob:ffff…` with a
  closure returning `nil`: the output has the surrounding markup and no
  byte of the element, its caption or a placeholder.
- `captionIsEscaped` (T11) — a caption `</figcaption><script>x</script>`
  through a test component that writes `buffer.text(caption)`; the output
  has it escaped.
- `passThroughIsByteIdentical` — bodies with no attachment, including
  CRLF, multi-byte text, a combining mark after `<`, and the 8 old fidelity
  goldens.
- `attachmentsInDocumentOrder` — kinds, ids and typed fields; duplicates
  kept.
- `galleryDetection` — direct child of the gallery `div`: `.gallery`; a
  grandchild, a sibling after the `div` closes, and `presentation="gallery"`
  outside a gallery: `nil`; inside a gallery without the attribute:
  `.gallery` (I8).
- `editorHTMLRoundTrip` — `sanitize(editorHTML(sanitize(x))) ==
  sanitize(x)` for the `lexxy-*` inputs, with `.file`, `.content` and
  `.unchanged`; `nil` removes the element; `content` is attribute-escaped
  (a template writing `"` and `<`).
- `handBuiltSafeHTMLIsParsedNotCopied` — `SafeHTML(trusted:)` holding an
  attachment with `onclick`, a nested attachment and a `<script>` child:
  one closure call, output is only the component's.
- `unparseableElementRendersNothing`, `uppercaseElementName`,
  `markupInsideScriptIsNotAnAttachment`.
- `methodReferenceIsAccepted` — passes `loaded.web` of a `Sendable` struct,
  so the ADR's call shape is compiled on both toolchains.

### Threat map (ADR 0075)

| # | Test |
|---|---|
| T1 | `RichTextTests.forgedAttachmentRendersNothing`. The private-file half is prose-swift's, #450. |
| T2 | `referenceGrammar`; corpus `attachment-kind-*` |
| T3 | `attachmentContentCannotSmuggleHTML`; corpus `attachment-content-*` |
| T4 | `emittedEmpty`; corpus `attachment-nested`, `attachment-inside-link` |
| T5 | `remoteImage`; corpus `attachment-url-*`, `attachment-href-*` |
| T6 | `attachmentAttributeAllowlist`; corpus `attachment-hotwire-*`; `x-oembed` golden |
| T7 | `x-oembed` golden under `HTMLSanitizer()`; corpus `attachment-oembed-script` |
| T8 | `HTMLSanitizerTests.refusedIframe` additions and the `srcdoc` case; corpus `attachment-iframe-*` |
| T9 | #463 (prose-swift's converter). The sanitizer half is already pinned: `hotwire-turbo-method`, the `owasp` `img onerror` lines, `refusedIframe`. |
| T10 | corpus `attachment-figure-link` |
| T11 | `RichTextTests.captionIsEscaped`; corpus `attachment-caption-markup` (stored escaped) |
| T12 | `contentTypeAndValueGrammars`; `HTMLSanitizerTests` span cases; corpus `attachment-grammar-*` |
| T13 | `HTMLSanitizerTests` table attributes; corpus `attachment-table-*` |
| T14 | `attachmentPayloadKindsOff`; `kindsOffIsUnchanged`; `commentPresetIgnoresAttachments` |

### Acceptance criteria map

| Criterion | Status |
|---|---|
| ADR 0031 extended; doc comment and audit list every addition | ADR 0075 is the record. Steps 3, 5, 8. |
| Element kept with only the allowed attributes; `attachmentAttributeAllowlist` | That test. **Amended by decision 2:** `href` is always dropped; `url` is kept only on a remote image under the `img src` rule (`remoteImage`). |
| `content` cannot smuggle markup; `attachmentContentCannotSmuggleHTML` | That test. The ADR chose "dropped". |
| Forged, unsigned, wrong-purpose, missing record renders nothing; `forgedAttachmentRendersNothing` | That test for forged and missing. **"Unsigned" and "signed for another purpose" are struck:** decision 2 has no signature; a Rails-shaped signed id is dropped on save (`referenceGrammar`). "Caption only" is struck: decision 4 renders nothing. |
| `img srcset` with candidates checked; `srcsetCandidatesSchemeChecked` | **Struck** (decision 5: never stored, the sanitizer never parses a URL list). `srcsetSizesDecodingNeverStored` pins the opposite. |
| YouTube partial and X blockquote survive; `data-conversation` dropped and recorded | `youtube` golden (unchanged) and `x-oembed`; the divergence is in the audit section. |
| Lexxy's tables, `style`, `data-language` follow the ADR | `table` golden (kept); `code-block` and `inline-formatting` goldens unchanged (dropped). |
| `.comment` unchanged; `commentPresetIgnoresAttachments` | That test, `commentPayload`, `existingCorpusUnderComment`. |
| Corpus lines; whole corpus under every preset | `attachments.jsonl`; `payload` under two rich-text sanitizers, `existingCorpusUnderComment`. |
| Idempotence for the new elements | `generatedAttachments`, `corpus`, `smallLimit`. |
| Re-audit section | Step 8. |
| `ProseExportRoundTripTests` and existing fidelity pass | Unchanged code path; `table` changes on purpose. |

### The audit document

- Elements table: the attachment row becomes "kept with `attachments:`,
  emitted empty, decision 2's subset"; a tables row (ours is wider than
  production Prose, on purpose).
- Attributes table: the `ATTRIBUTES` row lists kept (`sgid content-type
  filename filesize width height presentation caption`, `url` on a remote
  image) and dropped (`href previewable content`); `colspan`/`rowspan`.
- Lexxy table and "Planned losses": tables leave (only `colgroup`/`col` and
  cell `style` are lost); `action-text-attachment` leaves.
- New section "M5 re-audit (#443, ADR 0075)": the writer table from
  decision 9 (Lexxy, REST #463, MCP #464, AI #466, newsletters — each uses
  `.post` on save; the AI chat is not a body writer); the `class` decision
  (stays; `contain: paint` on prose-swift's body container, to be checked in
  #450/#255); `data-conversation` as a recorded divergence from Prose; the
  unsigned reference and where authority is checked; ADR 0031 `:360-363`
  and `:369` look-agains recorded as done; the next triggers (a new kind, a
  new embed host, a Lexxy version change).
- The #218 section's table row for tables gets a dated note that it
  describes M2; do not rewrite history.
- "Independent checks": new counts and measured figures.

## Non-Goals

- **No third preset** and no `HTMLSanitizer.post` in the framework: `.post`
  is prose-swift's.
- **No use of ADR 0069's `Attachment`**, `AttachmentKey`, storage or
  variants; no `CumulusData`/`CumulusCore` import in CumulusView; no
  `objectID`/`attachmentKey` helpers (app extensions).
- **No signing** of references and no `SignedMessage`.
- **No `srcset` parsing**, no `sizes`/`decoding` on `img`.
- **No `style`, `data-language`, `ol start`, `li value`, `video`, `audio`,
  `source`, `colgroup`, `col`**; no class vocabulary; no rewriting of
  highlight colours.
- **No table-context enforcement** (a stray `<td>` is kept as written; the
  sanitizer builds no tree). If review wants it, that is a follow-up issue.
- **No change to `.comment`**, `SanitizerURL`, `HTMLTokenizer`,
  `HTMLBuffer`, `RenderContext`, `TurboStream`, CumulusTemplates, the build
  plugin or `Package.swift`.
- **No public initializer on `RichText.Attachment`** and no public `name`
  on `AttachmentKind`: neither is in the ADR.
- **No components** (`BlobFigure`, `XPostEmbed`, …), no oEmbed fetch, no
  upload endpoint, no mail closure, no feed/ActivityPub closures: prose-swift
  ports (#450, #452, #255, #463, #464, #473).
- **No prose-swift edits.** Its `PostSanitizerTests` pins table removals and
  its README says tables are flattened; both change when it next takes
  cumulus master. Name that in the PR body; do not fix it here.
- **No live Twitter call, no running Lexxy, no committed gem.**
- No refactor of the serializer beyond the new rule; no update mode for any
  fixture.

## Risks

- **Tables under a real tree builder.** The sanitizer has no tree, so
  `<table><p>x</p></table>` is written as is and a browser foster-parents
  the `p`. That moves nodes; it cannot add an element or attribute the
  serializer did not write, and no raw-text or foreign element is ever
  emitted. Step 10's html5lib run is the independent check; if it reports a
  finding, stop and raise it rather than loosen the oracle.
- **Silent content loss inside the element** (I3, I9): an unterminated
  `<action-text-attachment …>` typed by an API writer swallows the rest of
  the body, unreported when the element is kept. This matches `iframe`
  today. A corpus line pins it and the audit section says it; a reviewer
  may ask for a report instead, which is a one-line change.
- **The ADR's sample disagrees with its rule** on attribute order (I2), and
  its sketch omits two fields (I1). Both are called out; neither blocks.
- **Lexxy's built file may differ from the source tag** (step 2). Inputs
  follow the gem; a difference in *what the editor needs* (not just shape)
  goes back to the ADR's owner before merging.
- **Swift 6.2**: the closure and existential shapes were probed on 6.4
  only. Step 9's container run is the proof. Do not change `some`/`any` on
  existing signatures to make it pass.
- **Measured floors move**: tables change depth-hit counts; re-measure,
  never guess.
- **Cross-repo**: prose-swift's pinned table removals fail on its next
  cumulus bump (above).
- **Parallel sessions**: conflicts are likely only in
  `docs/issues/m5/README.md`. Stage explicit paths; never `git add -A`.
- **Render cost**: a body with attachments is tokenized once per render,
  and `attachments(in:)` once more in the controller. Bodies are capped at
  4 MiB and the no-attachment path is a byte search; no cache is planned.

## Complexity Assessment

**high** — security-critical allowlist growth with a new element grammar
shared by two readers, a new public render-time type, an independent
checker that must be re-typed from the ADR, about a dozen fixture families
read by hand, and nine recorded interpretations of an accepted ADR. It
agrees with the `complexity:high` label.

## Review follow-ups (owner, 2026-12-16)

The review of PR #494 found nothing blocking. The owner approved these
changes to the same PR:

1. **`RichText.editorHTML` doc comment** (`Sources/CumulusView/RichText.swift`):
   reword the "Saving the editor's value…drops all that this added"
   paragraph so it matches what a save keeps. A save drops `content`,
   `previewable`, `url` (on a non-remote kind) and `data-*` again, but
   `filename` and `filesize` from `.file` are kept attributes, replaced in
   place. A save with no edits stores the same bytes only when `fields`
   passes the element's own `filename`/`filesize`.
2. **`RichText.render(into:context:)`** gets a `///` doc comment like
   `Slot.swift`'s: it writes `html` through unchanged, replacing each
   attachment element with what the expansion closure returns, or nothing.
3. A cumulus issue for the prose-swift follow-up, plus a ledger box for it
   in `docs/issues/m5/README.md`, under #443.
4. Notes on #463 (an attachment element missing its end tag silently
   swallows the rest of the body) and #255 (every Lexxy save with an
   attachment reports removals).

Items 1–2 are doc-only. No behaviour, test or golden changes.
