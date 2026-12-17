---
name: cumulus-port-settings-upload-facts
description: Facts read while planning #448 (newsletter settings port, first prose-swift consumer of attachments) that #447, #449, #450 and any upload port reuse - turning storage on shadows the seeds' /uploads/ files, production needs a writable /app/storage, app code cannot build ValidationErrors, humanized names of embedded fields, test images are package, RenderedForm refuses multipart
metadata:
  type: project
---

Read 2026-12-16 (cumulus 977ea6b, prose-swift f1b54a0, prose-rails c176ff7). Nothing was built; re-check before citing.

- **Calling `attachments.configure` in prose-swift shadows the legacy upload files.** `AttachmentMiddleware` 404s every `/uploads/` path that is not `/<32 hex>/<name>.<ext>` and never falls through; prose-swift still serves `public/uploads/*.png` (seed images, inline body images) through `FileMiddleware`, and `bin/demo-m1` fetches `/uploads/og-default.png`. Until #449/#450 replace the path fields, the first port to configure storage must call `configure` after the `FileMiddleware` line (middleware runs in the order added; unprobed) or break those. Check whether it has landed before planning another upload port.
- **Production boot needs a writable root** (ADR 0082 decision 11): prose-swift's image has root-owned `/app`, so the first storage consumer adds `install -d -o 1000 /app/storage`. Owner decision (2026-12-15, reaffirmed on #448): one `uploads` volume, remounted at `/app/storage` by #450 — never propose a second volume.
- **`ValidationErrors.init()` is internal and `ValidationFailed`'s init is `package`**: app code can add field errors only inside a `.custom` rule. A value the model's type cannot hold (an unknown enum raw value from a form) is refused with plain strings from the Draft (`Newsletter.Draft.audienceErrors` is the precedent), or the field is stored as a `String` with `.format` (`Newsletter.template`).
- **Field names shape messages.** `ValidationErrors.humanized` splits camel case: `email.socialGitHub` reads "Email social git hub". Name embedded fields so the humanized path equals Rails' attribute (`socialGithub`).
- `attach` has no removal form: set the field to `nil`, save, then `purge(old)`; restore the field before re-rendering a failed form. `attach` on a KeyPath through an `@Embedded` value was not probed (cumulus tests use a top-level field).
- CumulusTesting's `TestImages` is `package` (ADR 0082 decision 10): app tests carry their own bytes. `RenderedForm` refuses multipart forms, so upload pages are tested with `TestBrowser.multipart` and string checks. Tests must call `configureTemporaryRoot()` after `configureServices`, or uploads land in the repository's `storage/`.
- Prose facts: `newsletter_settings` has only `edit`/`update` (no page at the bare path); the logo shows in the `mailer` layout and the branded campaign template only; social links in branded and editorial only; Prose's default hex message is "(e.g. #1a1a2e)" while the label model's is "#6B7280" (the port's `Newsletter` reuses the label's); `NavigationItem.fullyMatches` is `fileprivate`.
- #447 and #448 both touch `SiteSetting`: two `static var validations` in different files merge cleanly and fail only at build.

**Why:** each changed a step, a file or a flag in the #448 plan.

**How to apply:** #447, #449, #450, #463 and any port that adds a file input. Related: [[cumulus-attachment-storage-facts]], [[cumulus-port-admin-twin-facts]], [[cumulus-multipart-and-body-stream-facts]], [[cumulus-port-comment-reply-facts]].
