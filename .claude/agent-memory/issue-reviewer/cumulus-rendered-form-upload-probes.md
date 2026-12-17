---
name: cumulus-rendered-form-upload-probes
description: How PR #538 (issue #527, ADR 0085 — RenderedForm reads multipart forms, file input decodes as .emptyInput) was reviewed; clean by reading alone, what was checked, and the gaps #450/#447/#448/#449 inherit
metadata:
  type: project
---

PR #538 (issue #527, ADR 0085, 2026-12-16): no Blocking, one Should fix (PR
body gate line named the pre-merge master SHA), three nits. Reviewed by
reading only; the gate had been run by the requester.

**Why:** the upload forms of #450, #447, #448 and #449 write their
round-trip tests on this; its gaps decide what those tests see.

- An AC box superseded by the ADR (public `enctype` / file-input names) is
  graded n/a, not unmet, when the requester says the owner superseded it.
- `RenderedForm.decode` and the server share
  `FormDecoder.decode(_:fromURLEncoded:files:)`, so parity questions are
  answered by reading `Keyed.decodeNil` / `decodeFile` once. A missing file
  key and an `.emptyInput` both map to `.missing`, so only a text+file name
  clash can tell whether `files:` is passed at all.
- The scanner never reads the form's `method`: a multipart form with
  `method="get"` (or none) and a file input passes decision 4's check.
  Undocumented; filed as a nit.
- A file-typed input named after a non-file optional property is skipped by
  `unsetFields`; the round trip's final `saved == post` is what catches it.
- File arrays (`name="images[]"`, `[UploadedFile]`) decode on neither side:
  `Keyed.files` matches the top-level name exactly.
- The fixture profile form has no `value` on `name`, so its "round trip"
  proves reading, not value fidelity.

**How to apply:** for a later PR on this scanner, the mutants worth running
are: drop `files:`, drop the `fileInputs.contains` guard, drop the
end-of-scan throw, compare `enctype` case-sensitively, and build the
dictionary with `uniqueKeysWithValues`. All have a pinning row as of #538.

Related: [[cumulus-rendered-form-probes]], [[cumulus-multipart-upload-probes]],
[[cumulus-form-decoding-probes]].
