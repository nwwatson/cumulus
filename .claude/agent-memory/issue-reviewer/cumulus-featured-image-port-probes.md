---
name: cumulus-featured-image-port-probes
description: Review notes for #450 (prose-swift PR #59, featured image + variants) — autosave file-input churn, any-422-is-a-file-refusal, dropped ignore lines, restore-vs-attach race
metadata:
  type: project
---

#450 (2026-12-17, head 31361d3): no Blocking, four Should Fix. Read-only,
about 30 tool calls, no runs (gate taken from the session).

**Why:** #449 (avatars), #255 (gallery), #546 (body images in pages, feed and mail)
reuse the same autosave script, `attach` and `ImageVariant`; the same holes come back.

**How to apply:**

- **Autosave + file input:** read `autosave_controller.js` for (a) whether
  the file input is cleared after an `ok` save that sent a file (it was not,
  so every later autosave re-uploads and re-keys the image), (b) the drawer's
  `input->scheduleAutosave` plus `change->handleChange`, because a file input fires
  both, which means two uploads per choice, and (c) whether any 422 with a file is
  treated as a file refusal (it was, so an unrelated slug error drops a valid
  file). Prose-rails re-uploads too (`autosave_controller.js:75-86`), so
  grade it Should Fix, not Blocking.
- **Ignore lines:** when a PR retires `public/uploads/`, check that
  `.gitignore`/`.dockerignore` still ignore it. Old seed copies exist in
  developers' checkouts.
- **Replace-save races with `attach`:** any whole-document `save` of a
  stale Post (e.g. `Post.restore`) can write back an image that `attach`
  just purged. Look for this with every attachment field.
- The framework's `attach` contract is at
  `Sources/CumulusData/AttachmentStore+Attach.swift`: a refused file throws a field-only
  `ValidationFailed` before `save`; a failed `save` purges the new file.
- 413 over the route cap is ADR 0069's answer. An AC saying "422" for the byte
  cap is overridden; check the 413 test has an old image to keep (#450's
  did not).
- Rails oracle: `image_optimization_helper.rb`, `structured_data_helper.rb:18`
  (JSON-LD has no default-image fallback), `_related_posts.html.erb:9`.

Related: [[cumulus-newsletter-settings-port-probes]],
[[cumulus-multipart-upload-probes]], [[cumulus-autosave-json-outcome-probes]].
