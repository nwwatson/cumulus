---
name: port-body-attachment-consumers-facts
description: Facts for planning any prose-swift port that renders a post, page or newsletter body somewhere new (feed, mail, API, ActivityPub, admin views) or touches ProseAttachments/BlobFigure - which consumers still print a blob element as nothing, the single exists() guard, Rails URL forms per consumer, the bodyPlain guard trap, store-less test helpers, vips now installed
metadata:
  type: project
---

Read 2026-12-18 planning #546 (cumulus 9133460f, prose-swift f9e5ef0, prose-rails c176ff7). Nothing was built; re-check before citing.

- **Only `.blob` is an attachment kind in prose-swift.** #452's X/YouTube embeds are inserted as
  HTML in the body; the `x_post`/`youtube_video` kinds wait for #255. So ADR 0075 decision 10's
  mail thumbnail/blockquote has nothing to expand yet.
- **Body consumers left unexpanded after #546's scope:** admin newsletter show "Content Preview",
  `PostJSON.contentHTML` (API/MCP; README documents it), ActivityPub (`ActivityPubDocuments`
  has a TODO). Only the campaign mail prints a body among the mails.
- **The one guard against forged and private keys is `AttachmentStore.exists`** inside
  `ProseAttachments.load` (false for a `storePrivate` key, a forged key, a content-type
  mismatch, and before `configure`). `app.cumulus.attachments` works in a job, so a loader that
  takes the store needs no `Request`. A gated post's body must be filtered out before the load.
- **Rails URL forms differ by consumer:** a view (`feeds/index.xml.builder`, `post.content.to_s`)
  writes relative variant paths; a mailer writes absolute WebP with `srcset`. ADR 0075
  decision 10 overrides the mail form (`.digest`, no `srcset`).
- **`Attachment.srcset` is relative only;** an absolute one is composed from `url(_:)`,
  `BaseURL.absolute` and the public `transform.width`. Not a gap, but worth telling the owner.
- **`pages/show.html` guards on `bodyPlain.isBlank`;** an attachment element has no plain text,
  so an image-only body is skipped. Rails' `content.present?` is true for it.
- All three newsletter templates have a 536 px content column (600 less 2 x 32), the digest
  image's `width`; 1072 is its 2x.
- `Mail.init` renders the HTML at construction, so attachments are resolved in the job.
- `NewslettersTestDatabase.withApp` configures no temporary storage root (PostsTestDatabase
  does): call `configureTemporaryRoot` in the test body.
- `FeedTests`, `FeedsControllerTests`, `NewslettersTests` and `BodyAttachmentsTests` hold
  byte-exact pins; `RichText` copies a body with no attachment element verbatim.
- **vips is installed on this Mac now** (`/opt/homebrew/bin/vips`); older notes saying it is
  absent are stale. The `bin/linux-check` container still has none (vips suites skip there);
  the production image built by `bin/demo-m1` has `libvips-tools`.

Added 2026-12-18 planning #608 (prose-swift 37de3cc); the "left unexpanded" bullet above is what
#608 closes, so re-check it.

- **ActivityPub documents are built in three places:** `PostsController.article`, the outbox
  controller and `FederatePostJob` (no request; `job.application.cumulus.attachments`). The
  `Article`/`Create`/`Update` inits are sync, so anything loaded is passed in.
- **`Post.federatedDigest` hashes `bodyPlain`,** so an image-only (or any attachment-only) edit
  of a published post sends no `Update`.
- **`CanonicalHTML.tokens` ends a tag at the first `>`;** compiled templates escape `>` and `"`
  in attribute values, so template output is safe to pass through `Article.absolutized`.
- **X/YouTube embeds are finished HTML pasted into the body** (admin controllers answer
  `{html}`), so a changed embed record cannot change a saved post without render-time work.
- `PostJSON.load` had 14 call sites (API 7, MCP 7), all holding a `Request`.
- The app's own `configure` sets a storage root (the repo's `storage/`), so a suite whose
  helper sets none (`ActivityPubTestDatabase`, `NewslettersTestDatabase`) calls
  `configureTemporaryRoot` in the test body; `ApiTestSupport` (and MCP through it) already does.
- A one-line component file with no trailing newline (`x_post_embed.html`) is the idiom when
  the output must carry no stray whitespace.

**Why:** these decided the scope split, the exposure tests and the test-helper choices in the
#546 plan, and none is written in an ADR.

**How to apply:** cite for #255, the API/ActivityPub expansion follow-up and any new mail that
prints a body. Related: [[cumulus-port-upload-form-facts]], [[cumulus-attachment-storage-facts]],
[[cumulus-port-comment-reply-facts]].

Added 2026-12-21 planning #623 (prose-swift fe6fcfa, prose-rails c176ff7); read, not run.

- **Rails `body_plain` contains `[caption || filename]` for every stored image**
  (`ActionText::Content#to_plain_text` renders attachments first; actiontext 8.1.3.1
  `engine.rb:50-52`). The port's `PlainText.from` gives an attachment element no text, an
  unlisted difference. So any Rails rule keyed on `body_plain` (federation's
  `federated_attributes_changed?`, reading time, search, teasers) sees image add/remove/caption
  edits in Rails and not in the port. An issue saying "Rails has the same gap" about images
  needs this checked.
- **`federatedDigest` is never stored on a post;** it lives only in pending `FederatePostJob`
  payloads (about two minutes). Changing its input cannot re-federate old posts; the only
  deploy cost is pending Updates whose digest no longer matches. Appending new input only when
  present keeps old digests byte-identical.
- The admin post form is a plain `<textarea name="bodyHTML">` of the stored HTML (no Lexxy
  `editorHTML` in the app yet), so a no-op save round-trips an attachment element unchanged.
