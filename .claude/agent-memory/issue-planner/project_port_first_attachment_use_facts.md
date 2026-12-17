---
name: cumulus-port-first-attachment-use-facts
description: Facts for planning any prose-swift port that is the first (or an early) caller of app.cumulus.attachments.configure, or that has an upload form (#447-#450) - configure makes every legacy /uploads/<name> static file a 404, production boot then needs a writable root, RenderedForm refuses multipart forms, Attachment has no public init, embedded-path error humanization, Rails settings facts
metadata:
  type: project
---

Read 2026-12-16 planning #447 (cumulus 977ea6b, prose-swift f1b54a0, prose-rails c176ff7). Nothing was built; re-check before citing.

- **Calling `attachments.configure` changes what `/uploads/` serves.** `AttachmentMiddleware` never
  falls through: a path that is not `/uploads/<32 hex>/<name>.<ext>` is a 404 before
  `FileMiddleware`. prose-swift's seeds still copy static files to `public/uploads/` and point
  `avatarPath`, `featuredImagePath` and one inline body image there, so the first port to call
  `configure` breaks them (and `bin/demo-m1`'s `/uploads/og-default.png` row). ADR 0069 decision 10
  assumed draft 23 (#450) replaces every path field at once, but drafts 20/21 depend only on #437.
  The seeded inline image (`/uploads/inline-diagram.png`) is owned by no issue.
- **An upload route forces the call**: outside development and testing, boot throws
  `uploadRouteWithoutStorage` without it, and with it needs a writable root
  (`rootNotWritable`). prose-swift's image has a root-owned `/app` and runs as uid 1000, so a
  `Dockerfile` `install -d -o 1000` for `/app/storage` is needed before the volume moves; the
  volume cannot move while seeds copy into `public/uploads/`.
- **`RenderedForm` throws for `enctype="multipart/form-data"` and a named file input** (documented
  as deliberate, no ADR asks for more). The render → decode → `unsetFields` round trip is
  unavailable for every upload form: file it as a non-blocking `area:testing` gap.
- `Attachment` has no public initializer: a view test decodes one with `JSONDecoder`
  (`{"key":"<32 hex>","filename":…,"contentType":"image/png","byteSize":1}`), written
  `CumulusCore.Attachment`. `TestImages` is `package` (ADR 0082 decision 10): the app's tests
  carry their own bytes.
- `configureServices` in tests now points storage at `<cwd>/storage/`; an uploading suite must call
  `configureTemporaryRoot()` after it (a second call replaces the root and the spool).
- `ValidationErrors.humanized` joins every path segment: a rule on `\.typography.headingFont`
  prints "Typography heading font …". To match Rails' text for a field in an embedded document,
  add the full sentence as a base message. `defaultOGImage` humanizes to "Default og image".
  There is no inclusion or numericality rule: use `.custom`.
- Declared `@Model` defaults apply to stored documents lacking the key; whether a saved `nil`
  optional writes the key is unprobed, so an optional with a declared default may not round-trip
  a cleared value.
- Template shapes that compile (probed, binary from a sibling worktree's
  `.build/out/Products/Debug/`): multipart form + file input, interpolation inside `style="…"`,
  static `onclick`, `Double` and `Int?` in `value=`, ternaries in `aria-checked` and `class`.
- **Rails settings facts:** validation order follows concern include order with `site_name`
  last; `ai_max_tokens` column default is 4096; the body-size slider (step 0.125) snaps the
  stored 1.13 to 1.125 in a browser; Prose's update assigns only the sent params, a Cumulus
  form type needs all of them; the range-slider CSS and the three `lib/` files
  `custom_select` imports are already in the port.
- Parallel-session shared files for upload ports: the `configure` line, `Support/TestImages.swift`,
  `components/admin/custom_select.html` and `color_pair.html`, their two controllers. Fix the
  exact text and path in the plan so both sides write the same thing.

**Why:** the issue said only "blocked by #437"; the storage call's side effects on seeds, the
demo script and production boot showed only by reading the middleware and the boot handler.

**How to apply:** #448, #449, #450, #463, #470 and any later upload form; check who called
`configure` first and what is still served from `public/uploads/`. Related:
[[cumulus-attachment-storage-facts]], [[cumulus-port-admin-twin-facts]],
[[cumulus-port-navigation-facts]], [[cumulus-port-taxonomy-and-picker-facts]].
