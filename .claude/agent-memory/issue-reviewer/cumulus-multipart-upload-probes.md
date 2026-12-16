---
name: cumulus-multipart-upload-probes
description: How PR #490 (issue #436/#230, ADR 0069 d4/d5, ADR 0079 — MultipartBody reader, UploadedFile, acceptingUploads, spool files) was reviewed; r1 Blocking (part headers uncounted), r2 Blocking (per-part header cap still retains file-part names up to the route limit), r3 (event log holds 3 MB per CR-filled chunk, doc bound low by a constant), the probe shapes, and Vapor/MultipartKit facts to reuse on #437 storage and #439 acceptingBody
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

- **r2 (b0c4167, 16 KiB per-part header cap): the cap mechanics held, the
  bound did not.** A per-part cap times a part count is not a bound when
  something from each part is *retained*: 644 file parts with a 16,200-byte
  `name` and `filename=""` read fine on a 10 MiB route, 10.4 MB of dictionary
  keys kept, no spool file. Same through `Content-Type` of a file part. When
  a fix adds "N per item, at most M items", multiply it out, compare with the
  route limit, and ask what outlives the item. (My own r1 fix text suggested
  the per-part bound; check a suggested fix as hard as the code.)
- r2 probes that came back clean and need not be repeated unless the slice
  loop changes: reference-parser oracle (feed a second `MultipartParser` one
  byte at a time to find each part's first body/complete event) with the span
  set to cap+1 / cap+2 for six first-body shapes, first part and after a file
  part, 4,400 chunkings incl. empty chunks and non-zero `readerIndex`;
  24,000 random-token chunkings vs the one-chunk outcome; cleanup matrix at
  three chunk sizes. Debug-build read is ~1.3 s/MB, the cut scan ~6% of it.

- **r3 (c62904b, file-part metadata counted via `addText`): the route-limit
  channel is closed, the documented number is still low by a constant.**
  Budget is exact (128 parts x 8,192 counted bytes read; one byte more is
  413, either order, spool empty). What the counted bytes miss, all constant:
  the event log (MultipartKit emits one freshly allocated 1-byte `ByteBuffer`
  per CR, so a 64 KiB chunk of 0x0D is 65,536 events: 11.5 MB during apply,
  3.1 MB kept by `removeAll(keepingCapacity:)` while the client stalls;
  scales with chunk size, 184 MB for a 1 MiB in-memory chunk); 16 KiB of
  `a:` header lines holds 400 KB; `urlEncodedText` is 3x the text. Measure
  with `malloc_zone_statistics(nil, &stats).size_in_use` around a read fed
  from `AsyncStream.makeStream()` and stalled between yields (serialized
  suite, `--filter`, 17 s). A doc that says "at most N" needs the held
  memory measured, not the counted bytes added up.
- r3 test gap: line 365's `name` term is unpinned (row 1 is the empty-input
  path, row 2 pins only the content type). NIO caps request headers
  (`headerOverflow`), so the boundary is bounded.

**How to apply:** scratch suite in `Tests/CumulusCoreTests` using the shared
`readMultipart`/`MultipartFixture`/`withSpoolDirectory` helpers, own
`Resources(...).acceptingUploads` table (controller name gives the path:
`ProbesController` → `/probes`; a one-letter name 404s), `.running(port: 0)`
for real chunks, bodies over ~1 MB so they stream. Malformed and over-cap
bodies are refused before the token, so the probe needs no form token. Run
through the gate throttle; ~3 min including the wait.

Related: [[cumulus-form-decoding-probes]], [[cumulus-form-token-probes]],
[[cumulus-review-workflow]].
