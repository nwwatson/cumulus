---
name: cumulus-port-upload-form-facts
description: Facts for planning any prose-swift port that adds a file field or configures attachment storage (#450 featured image, then #447/#448/#449, #255, #463) - RenderedForm refuses multipart forms and file inputs, configuring storage takes over /uploads/, the autosave script is shared with a non-upload route, how tests build an Attachment, seeds and store idempotency, vips absent on the Mac
metadata:
  type: project
---

Read 2026-12-16 planning #450 (cumulus 977ea6b, prose-swift f1b54a0). Nothing was built; re-check before citing.

- **`RenderedForm` throws `.unsupported` for `enctype="multipart/form-data"` and for a named file
  input the form owns** (`form=` controls included). Any port that adds a file field to a form
  breaks every `RenderedForm(…, id:)` test of that form. #436 left it out on purpose; the fix is a
  framework gap needing a record that extends ADR 0028. Count the form's `RenderedForm` uses first.
- **`attachments.configure` installs a middleware that owns `/uploads/` and never falls through.**
  Every flat `/uploads/<name>` path (seeded avatars, default OG image, inline body images, old
  development databases, `bin/demo-m1` rows) 404s from that commit. The first port to configure
  storage must move all seeded images, including fields another issue owns: write the stored
  original's path into the still-string field as the interim.
- **`autosave_controller.js` is shared by posts and pages.** Pages' route takes no uploads, so
  multipart there is 415: the script cannot post `FormData` unconditionally as Prose does. Branch
  on the form's `enctype`. Its retry-after-5-s loop would re-upload a refused file for ever; Prose
  never refuses, the port does (422, and 413 from the route limit).
- **An issue's "over the size cap is 422" hides two answers:** over the route's byte limit is 413
  before any filter; over 40 megapixels is 422 with a field error.
- **`Attachment` has no public memberwise init:** tests that need one without a file decode it
  from JSON (it is `Codable` with four keys). `TestImages` is `package`; app tests bring bytes.
- **`store` draws a random key each call**, so find-or-insert seeds must check the record exists
  before storing, or a second seed run adds files.
- Test apps boot `configureServices` with the package root as cwd: add
  `configureTemporaryRoot(variants:)` in the `withApp` helper or uploads and spool files land in
  the repository.
- `vips` is not installed on this Mac (`which vips` empty), so variant tests skip locally; say
  where they will actually run. Swift 6.2 cannot type-check two prose-swift query files, so a
  Linux test build is not available; the image build plus the demo script is the Linux proof.
- **An issue's "Changes from the accepted ADRs" section can contradict its own "Out of scope"**
  (#450: body images). Read the ADR's "first consumers", its test assignments and any follow-up
  issue that names this one, plan the narrowest reading, and flag it for the owner.
- Sibling port worktrees for the same wave (`prose-swift-447/-448/-449`) need the same
  `configure` line, variant enum, seeds and Docker files: name who owns the volume move.

**Why:** each of these changed scope or a step order in the #450 plan, and none is in an ADR.

**How to apply:** cite for #447, #448, #449, #255 and #463. Related:
[[cumulus-attachment-storage-facts]], [[cumulus-multipart-and-body-stream-facts]],
[[cumulus-port-admin-twin-facts]], [[cumulus-port-editor-layout-facts]],
[[cumulus-form-test-helper-facts]].
