---
name: cumulus-attachment-storage-facts
description: Facts for planning anything on attachments, storage, image variants or file serving (#437, then #438 vips, #447-#450 ports, #463 API assets) - the Swift Testing `Attachment` name clash, Vapor FileIO needing a Request, HTTPMediaType equality, the #437/#438 split, boot-sweep hazard, how to measure a streamed download
metadata:
  type: project
---

Found 2026-12-16 planning #437 (cumulus b3a0b40, ADR 0069/0075/0079/0081). Re-check before citing.

- **`Attachment` clashes with Swift Testing.** Probed on 6.4.4 (macOS) with a stub package: a file
  importing `Testing` and a module that declares `public struct Attachment` fails on the bare type
  name with `'Attachment' is ambiguous for type lookup in this context`; `Module.Attachment`
  compiles; inferred uses need nothing. Not probed on 6.2/Linux. ADR 0023's name rule and
  `PublicTypeNameTests` cover Foundation and Vapor only, so they do not catch a Testing clash.
- ADR 0069 decision 9's `attach(_:to:of:accepting:save:)` with `save: (inout M) async throws -> Void`
  and the call `{ try await $0.save(on: req.db) }` compiles under Swift 6 with warnings as errors.
- **Vapor's `FileIO` (`asyncStreamFile`) exists only on `Request`**; `Application.fileio` is a bare
  `NonBlockingFileIO`. Anything that streams a file as a `Response` needs a request.
  `asyncStreamFile(at:mediaType:)` sets ETag, Last-Modified, Range and 304 itself.
- `HTTPMediaType ==` answers true when either side's type is `*` and compares without case; do
  not rely on synthesized `Hashable` for a struct that stores one.
- Vapor re-exports only `class HTTPClient` and a few NIO names; tests have no streaming client
  without a new import, and the tester collects bodies. Pin streaming structurally
  (`response.body.buffer == nil`) and record RSS by `getrusage` against a buffering control run.
- **#437/#438 split:** #437 owns every part of ADR 0069 that does not run `vips` (variant types,
  spec names, URL parse, 404 for unregistered, dev fallback, the Swift header read for 40 MP);
  #438 owns the builder, timeouts and the vips boot check. #438's body says it adds no API.
- **Boot handlers run for every command**, so "a boot handler empties the spool" would delete
  in-flight uploads when `App routes` runs beside a server; limit such sweeps to `serve`. Writable
  checks need the `assets` exemption (image build stage has no volume) and a probe write
  (`access(2)` lies for root; `chmod`-based failure tests pass as root, use a root under a file).
- `FileManager.temporaryDirectory` follows `TMPDIR`: point it at a named volume to run temp-root
  tests on that volume in a container.
- prose-swift items in a cumulus issue: check the port issue's body first (#450 already listed the
  volume move); record the carry-over as an unticked ledger line under the framework issue.
- A fixture change from "no model" to a stored model makes its request suite Mongo-gated; keep a
  no-Mongo twin of the behaviour in the owning target's tests.

**Why:** each changed a design line, a test method or a gap in the #437 plan; none is in the ADR.

**How to apply:** cite for #438 and the upload ports; when an ADR adds a public type name, probe
it beside `import Testing` as well as Foundation and Vapor. Related:
[[cumulus-multipart-and-body-stream-facts]], [[cumulus-streaming-response-facts]],
[[cumulus-public-type-naming-facts]], [[cumulus-vapor-http-and-boot-facts]].
