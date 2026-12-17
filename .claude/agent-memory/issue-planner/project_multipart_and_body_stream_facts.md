---
name: cumulus-multipart-and-body-stream-facts
description: Probed facts for planning anything on streamed request bodies, multipart parsing, upload routes or body limits (#436, then #437 storage, #439 acceptingBody) — what Vapor 4.122.1 hands a `.stream` route, what MultipartKit 4.7.1's parser does and does not report, header-parameter case, and where tests would litter the repo
metadata:
  type: project
---

Probed 2026-12-16 on macOS (Swift 6.4, Vapor 4.122.1, MultipartKit 4.7.1) with a throwaway
suite in `Tests/CumulusCoreTests`; **not run on Linux**.

- **A `.stream` route does not always get a stream.** A small body whose `Content-Length`
  matches the first chunk arrives already `.collected`; the in-memory tester always hands a
  collected body; a bodyless request has no storage at all. `for try await chunk in req.body`
  handles all three (no chunk for none; `checkBodyStorage()` in Vapor is dead code). Never
  branch on `req.body.data` to detect "streamed". Only `.running(port: 0)` shows real chunks.
- **Answering early is safe on macOS:** throwing 413 half-way through the sequence, or without
  reading it, answered 413 with no "BodyStream deinitialized before closing" assertion and the
  next request worked. Vapor's own `collect` drains instead; that is the fallback.
- `req.body.collect(max:)` on a `.stream` route stores the buffer, so `req.body.data`,
  `req.content` and Cumulus's readers work afterwards. Its limit test is `>= max`.
- **`MultipartParser` reports nothing on truncation** and its state is private: cut mid-part,
  cut at `--x-` of the closing delimiter (the last `onPartComplete` has already fired), an empty
  body and a body with no boundary all return without throwing. `--x--\r\n` alone and LF-only
  line endings throw its private `Error.syntax`. A part with no `Content-Disposition` or no
  `name` is delivered like any other. `init` preconditions a non-empty boundary. A consumer
  must track the closing delimiter itself (rolling tail) and test every chunk split point.
- The parser is a non-Sendable class with synchronous callbacks; using it inside one async
  function with callbacks capturing a local class compiles under warnings-as-errors. Record
  events in the callbacks and act after `execute(chunk)` returns if anything must be awaited.
- `HTTPMediaType.parameters[...]` is case-sensitive (`BOUNDARY=x` is not found);
  `boundary=` and `boundary=""` both read as `""`; `type`/`subType` keep the sender's case.
- `headers.contentDisposition?.filename` unquotes and unescapes; `filename=""` is `""`, none
  is `nil`; `filename*=` comes back undecoded.
- **Tests run with the package root as cwd**: any default path under the working directory
  (`storage/…`) is created inside the repo unless every test table and the fixture repoint it.
- `RenderedForm` reads an upload form since #527 (ADR 0085): a file input decodes as
  `.emptyInput`; a test that sends a file still builds the body with `TestBrowser.multipart`.

**Process:** an ADR that names a test helper or a `RouteEntry` field without spelling it is
reported as an ADR-coverage gap with one proposed spelling, placed in a late step so the rest
of the plan does not wait on it. When an older criterion and an ADR-added test seem to
conflict (413 vs 415 for multipart on a plain route), tabulate by request shape: size decided
which answer comes first, and both held.

**Why:** each of these changed a design line or a test method in the #436 plan.

**How to apply:** cite for #437 (spool rename, boot sweep), #439 (`acceptingBody`, the unread
body named check), and any later streamed-body route. Related:
[[cumulus-form-decoding-facts]], [[cumulus-csrf-and-turbo-facts]],
[[cumulus-swift62-existential-hang]].
