---
name: cumulus-multipart-upload-probes
description: How PR #490 (issue #436/#230, ADR 0069 d4/d5, ADR 0079 — MultipartBody reader, UploadedFile, acceptingUploads, spool files) was reviewed; the one Blocking (part headers are an uncounted in-memory channel), the probe shapes, and Vapor/MultipartKit facts to reuse on #437 storage and #439 acceptingBody
metadata:
  type: project
---

PR #490 (2026-12-16) r1: one Blocking, the rest sound. Spool naming (128-bit
random, `O_EXCL`, 0600), cleanup on every exit, limits before token/filters,
and truncation detection all held under probing.

**Why:** #437 (storage) and #439 (`acceptingBody`) build on this reader; the
same questions come back.

- **The Blocking: memory bound defeated through part headers.**
  MultipartKit 4.7.1's `parseHeaderValue`/`parseHeaderName` append to a
  `[UInt8]` without limit, and the reader counted only `total <= limit` plus
  text-part names and values. A 3.5 MB `X-Pad:` header, or a 3.5 MB `name=`
  on a part that has a `filename`, was read on a 4 MiB route. Docs and ADR
  0069 d4 promise "text parts plus one chunk". Whenever a reader caps
  "text" and "file" separately, look for the third channel (headers, names
  of file parts, preamble) that neither cap counts.
- **Client disconnect is not an error in Vapor 4.122.1.**
  `HTTPServerRequestDecoder.channelInactive` calls `bodyStreamState.didEnd()`,
  so the async sequence just ends. Only the reader's own truncation check
  refuses it. A test that feeds a *throwing* stream covers a path Vapor
  does not take; the truncated-body rows are the real disconnect proof.
- Leaving the `for try await` early on a running server is safe (413/400
  answered, spool empty, next request served) — probed, but the suite has no
  such row: its running-server 413 is a 4,097-byte single-read body, which
  arrives `.collected` and dies on the `Content-Length` check.
- Parser facts: one `onBody` call per `\r` in file data (a file of 0x0D is
  one event, one `write(2)`, per byte — 6x slower in a debug run);
  `onPartComplete` fires on the byte after the delimiter, before a syntax
  error; a body ending `…\r\n--x\r\n--x--` is accepted with the parser left
  in header state (harmless, unpinned).
- Decoder edges that read as nil, not `invalid`: a blank text part under
  `UploadedFile?`, and an empty file input under `String?`. Bare `..` stays
  the display filename (pinned on purpose).

**How to apply:** scratch suite in `Tests/CumulusCoreTests` using the shared
`readMultipart`/`MultipartFixture`/`withSpoolDirectory` helpers, own
`Resources(...).acceptingUploads` table (controller name gives the path:
`ProbesController` → `/probes`; a one-letter name 404s), `.running(port: 0)`
for real chunks, bodies over ~1 MB so they stream. Malformed and over-cap
bodies are refused before the token, so the probe needs no form token. Run
through the gate throttle; ~3 min including the wait.

Related: [[cumulus-form-decoding-probes]], [[cumulus-form-token-probes]],
[[cumulus-review-workflow]].
