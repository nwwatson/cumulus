# Issue #558: Gap: a request racing a purge answers 500 instead of 404

**ADR gate: clear.** The fix adds no app-developer-facing API. Every new
type is `internal` to CumulusCore. It does replace a mechanism that ADR 0069
decision 7 names (`req.fileio.asyncStreamFile(at:)`), so two accepted ADRs
get dated pointer notes (see ADR Coverage). Nothing here needs `/design-api`.

## Understanding

`AttachmentMiddleware` (`Sources/CumulusCore/Storage/AttachmentMiddleware.swift`)
looks at a file with `AttachmentStore.isRegularFile` (a `stat`) and then
hands the *path* to Vapor's `request.fileio.asyncStreamFile(at:mediaType:)`.
Read from `.build/checkouts/vapor` (4.122.1, `Sources/Vapor/Utilities/FileIO.swift:485-590`),
Vapor then does two more things by path:

1. `FileSystem.shared.info(forFileAt:)`, a second `stat`. It returns `nil`
   for a missing file, and Vapor answers that with
   `throw Abort(.internalServerError)` (line 493-495). There is no "no such
   file" error to match: the signal is a bare 500 `Abort`.
2. Inside the body closure, which runs only when the response is being
   written (after the whole middleware chain has returned and the 200 head
   with `Content-Length` has gone out), `readFile(at:)` calls
   `fileSystem.openFile(forReadingAt:)`. If that fails, the closure writes
   `.error` and the connection is cut partway.

So there are two windows: W1, between the middleware's `stat` and Vapor's
`stat` (a 500 page and an error log), and W2, between Vapor's `stat` and its
open (a 200 head and a broken body). W2 is the longer one. A `purge` from
any process can land in either.

**The decision the issue asks for: open the file once and stream from that
descriptor.** Why, and why not the alternative:

- **Mapping Vapor's error to 404 cannot meet the first criterion.** It can
  cover W1 (catch, `stat` again, answer 404 when the file is gone), but in W2
  the status line is already sent, so no mapping can turn it into a 404.
  The criterion says "between the middleware's check and the stream
  opening", which is W1 and W2 together. It would also rest on a 500
  `Abort` that Vapor throws for a missing file and nothing else documents.
- **Vapor exposes no way to stream a descriptor we already hold.**
  `FileIO.init` is `internal`; `asyncStreamFile`, `readFile` and
  `streamFile` all take a path and open it themselves. So "open once" means
  CumulusCore builds the response itself for `/uploads/`.
- **Which primitive.** Three were read:
  - `_NIOFileSystem` (`FileSystem.shared.openFile`, what Vapor uses): its
    handle's `deinit` is a `fatalError("Leaking file descriptor…")` when it
    was not closed (`Sources/_NIOFileSystem/Internal/SystemFileHandle.swift:127-142`).
    A response whose body closure never runs would drop the handle unclosed
    and kill the server. That happens for every `HEAD` request
    (`HTTPServerResponseEncoder.swift:35-45` skips the body), for a response
    an outer middleware replaces, and for a client gone before the write.
    It is also an underscored module of a package we do not declare.
    Refused.
  - `NonBlockingFileIO` with `NIOFileHandle`: the public initialisers that
    take a descriptor are deprecated (warnings are errors here) and
    `NIOFileHandle` also traps when dropped open. Refused.
  - **Plain POSIX, chosen:** `open(2)` + `fstat(2)` on the descriptor, held
    by a small `final class` whose `deinit` calls `close(2)`, read with
    `pread(2)` on Vapor's blocking thread pool
    (`application.threadPool.runIfActive`, the async overload at
    `swift-nio/Sources/NIOPosix/NIOThreadPool.swift:454`). Dropping the
    response in any way closes the descriptor; nothing can trap.
- No lock and no cache are added. The open *is* the existence check.

What the request sees after the fix:

- File unlinked before our `open`: `ENOENT`, 404, nothing logged.
- File unlinked after our `open`: the descriptor still names the inode, so
  the whole file is sent with a 200. This is the "request already past its
  `stat` … can still be answered with the file" half of ADR 0084's
  amendment, unchanged. The "or fail with a 500" half goes away.
- There is no third outcome, so W1 and W2 no longer exist for the served
  file. For a variant, the middleware still `stat`s the original first
  (the serving guarantee, unchanged); a purge between that `stat` and the
  variant's `open` gives either a 404 or the whole variant, never a 500.

**Interpretation, flagged.** Criterion 1 reads "unlinked between the check
and the stream opening answers 404". With one `open` there is no gap
between the two for an original or an on-disk variant, so the plan reads it
as: *every* path in the middleware that used to check and then stream now
answers 404 when the file is gone at open time, and a file that goes after
the open is served whole. The paths that keep a real gap (an `await`
between a check and the open) are the development fallback and the open
after a build; both get the 404.

**The `VariantBuilder.build` early return** ("A build that finished between
the caller's look and now") is left as it is. The middleware has already
required the original, and the open that follows now answers 404 on its own.

**Scope decisions made while planning:**

- `Range` requests. Vapor's `asyncStreamFile` answers a single byte range
  with 206 and a malformed `Range` with 400. No ADR asks for ranges on
  `/uploads/`, no test pins them, Vapor never advertised them there (it
  sends no `Accept-Ranges`), and RFC 9110 lets a server ignore `Range`. The
  plan does not reimplement them: `/uploads/` answers 200 with the whole
  image whatever `Range` says. This is a behaviour change and is recorded in
  the ADR note. If the owner wants ranges kept, that is about 40 more lines
  mirroring `FileIO.swift:497-561` and three test rows; say so at the plan
  gate.
- ETag, `Last-Modified` and the `If-None-Match` 304 are kept byte for byte
  (same ETag format), so browser caches from before the deploy still
  revalidate.
- `AttachmentStore.download` (private files) has the same check-then-stream
  shape and `purge(_: PrivateAttachment?)` exists, so it has the same race.
  The issue names only the middleware; it stays on Vapor here (and keeps
  `Range`, which matters for a large export). See Non-Goals.

**No Prose source file is named by the issue, and none applies.** This is a
`kind:gap` found in review of the framework's own serving path, not a port
of Rails behaviour. The Rails analogue (Active Storage's proxy controllers)
answers a missing file with 404, which is what the criteria ask for. The
plan is written against the framework code and ADRs 0069 and 0084.

**Not run.** Planning ran no build, test or container (gate slots). Every
Vapor and NIO statement above was read from `.build/checkouts`; the POSIX
and Swift spellings in Order of Operations are from the platform headers and
existing code in this repo, not compiled. Step 2 names the ones to check
first.

## Milestone

M5. The need is Prose's image deletion (featured images, avatars, site
images; `req.attachments.purge` after `delete`, issues #447 to #450): a
deleted image must stop being served cleanly, with a 404 and no error log.
Found by the reviewer of #536 (PR #551).

## ADR Coverage

No new API surface. `OpenedFile` and its error are `internal`; no `public`
or `package` declaration is added or changed, and no production test seam is
needed (see Test Strategy).

Two accepted ADRs describe what this changes, and each gets a dated note
(the house form: `*Amended <date> (#558): …*` in place, as 0084 already
carries for #535 and #536). Use the date the PR is opened.

- **ADR 0084, the 2026-12-17 amendment, needs its pointer.** Its serving
  guarantee bullet ends: "A request already past its `stat` when the purge
  lands can still be answered with the file, or fail with a 500 when Vapor's
  own `stat` or open finds the file gone; that is true of the original too,
  and #558 tracks it." The fix changes exactly this sentence.
- **ADR 0069 decision 7** says the middleware "streams with
  `req.fileio.asyncStreamFile(at:)`". The mechanism changes; the decision
  (one middleware owns `/uploads/`, the listed headers) does not.

This is flagged for the plan gate: replacing a mechanism an ADR names is
recorded as an amendment, not treated as new design. The issue's own second
criterion offers "opens the file once and streams from that descriptor".

## Files to Touch

- `Sources/CumulusCore/Storage/OpenedFile.swift` (new) — `internal final class OpenedFile: Sendable` (descriptor, size, modification time; `deinit` closes), `static func open(_:)`, `func response(mediaType:on:)`, and `internal struct OpenedFileError`.
- `Sources/CumulusCore/Storage/AttachmentMiddleware.swift` — `serve` opens instead of calling Vapor and answers 404 itself when the file is gone; the `.original` and on-disk variant branches lose their `isRegularFile` pre-checks; the type's doc comment gains the race behaviour and loses nothing else.
- `Tests/CumulusCoreTests/OpenedFileTests.swift` (new) — unit suite for the helper.
- `Tests/CumulusCoreTests/AttachmentServingTests.swift` — the race tests and the header pins.
- `Tests/CumulusCoreTests/VipsTestSupport.swift` — one new `FakeVips.Mode`, `versionFailsRemoving(path:)`.
- `docs/adr/0084-variant-builder-spellings-and-libvips-probe.md` — in-place dated note under the serving guarantee bullet, plus a short `## Amendment, <date> (#558)` section at the end.
- `docs/adr/0069-attachments-storage-and-image-variants.md` — one in-place dated note under decision 7's first bullet, pointing at 0084's new section.
- `docs/adr/README.md` — the 0084 index line gains "a served file is opened once (amended <date>)".
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence beside line 1217-1218 ("A variant is never served without its original…"): a request racing a purge gets a 404 or the whole file.
- `docs/issues/m5/README.md` — tick the `#558` box (line 465); add a box for the `download` follow-up if it is filed.

Not touched: `AttachmentStore.swift`, `VariantBuilder.swift`,
`ChildCommand.swift`, `AssetMiddleware.swift`, `Package.swift`.

## Order of Operations

1. **Rebase and read.** Rebase on `origin/master`. Re-read
   `AttachmentMiddleware.swift` and `FileIO.swift:485-590` in
   `.build/checkouts/vapor`; if Vapor's version is no longer 4.122.1, check
   that the ETag format below is still Vapor's.

2. **Write `OpenedFile.swift`.** `import Vapor` and `import NIOCore` (for
   `ByteBuffer`'s write methods; `ClientIP/TrustedProxies.swift` already
   imports it the same way).

   - `final class OpenedFile: Sendable` with `let descriptor: Int32`,
     `let size: Int`, `let modifiedSeconds: Int`, `let modifiedNanoseconds: Int`.
     All `let`, so it is `Sendable` with no `@unchecked`. `deinit` calls
     `close(descriptor)`. Nothing else ever closes it.
   - `static func open(_ path: String) throws(OpenedFileError) -> OpenedFile?`:
     - `open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)`. `O_CLOEXEC` is
       required: on Linux a child `Process` only closes the descriptors
       that existed when it listed them, so a descriptor opened without it
       while `vips` is being spawned would live in that child (issue #531's
       finding). `O_NONBLOCK` does nothing for a regular file and stops an
       `open` from hanging on a FIFO, which the old `stat`-first check
       refused; say this in a comment.
     - `-1` with `ENOENT` or `ENOTDIR`: return `nil`. Retry on `EINTR`. Any
       other `errno` (`EMFILE`, `EACCES`, …): throw
       `OpenedFileError(path:operation:code:)`; that stays a logged 500, as
       it is today.
     - `fstat(descriptor, &status)`; a failure closes and throws. Not
       `S_IFREG` (a directory opens read-only without error): close, return
       `nil`.
     - Modification time is `status.st_mtimespec` on Darwin and
       `status.st_mtim` on Linux: use `#if canImport(Darwin)`. This is the
       one Linux-only spelling in the change; it must be compiled in the
       container.
   - `func response(mediaType: HTTPMediaType, on request: Request) -> Response`,
     mirroring `FileIO.swift:509-590` without `Range`:
     - headers: `Last-Modified` through
       `headers.lastModified = HTTPHeaders.LastModified(value: date)` with
       `date = Date(timeIntervalSince1970: seconds + nanoseconds / 1e9)`;
       `ETag` exactly `"\"\(modifiedSeconds)-\(size)\""`.
     - if `request.headers.first(name: .ifNoneMatch) == eTag`: add
       `Content-Length: \(size)` and return
       `Response(status: .notModified, version: .http1_1, headersNoUpdate: headers, body: .empty)`.
       `self` is released on return, so the descriptor closes.
     - otherwise `Response(status: .ok, headers: headers)`, set
       `response.headers.contentType = mediaType`, and
       `response.body = Response.Body(managedAsyncStream: { writer in … }, count: size, byteBufferAllocator: request.byteBufferAllocator)`.
       The managed initialiser writes `.end` or `.error` itself
       (`Response+Body.swift:210-221`), so the closure only writes buffers
       and throws.
     - the closure captures `self`, `request.application.threadPool` and the
       allocator (not the request). It loops from offset 0 in chunks of
       `NonBlockingFileIO.defaultChunkSize` (128 KiB, what Vapor uses
       today): each chunk is one `threadPool.runIfActive { … }` that makes a
       buffer of the chunk's capacity and fills it with
       `writeWithUnsafeMutableBytes(minimumWritableBytes:)` around
       `pread(descriptor, pointer, wanted, offset)`, retrying on `EINTR`,
       then `try await writer.writeBuffer(buffer)`. A `pread` that returns
       0 before `size` bytes (the file was truncated in place, which
       nothing in storage does) or `-1` throws `OpenedFileError`; the
       stream then ends with `.error`, as a failed read does under Vapor
       today. It must send exactly `size` bytes: Vapor fails the response
       on a count mismatch (`HTTPServerResponseEncoder.swift:172-190`).
   - `struct OpenedFileError: Error, CustomStringConvertible` with the path,
     the operation (`open`, `fstat`, `pread`) and `strerror` of the code.
     Internal; it is not an `AttachmentError` case, because that enum is
     public.
   - Check first, before writing more: that `open`/`pread`/`fstat` and the
     `st_mtim*` fields spell as above on both platforms, and that
     `runIfActive`'s async overload returns a `ByteBuffer` cleanly under
     Swift 6 with warnings as errors. Build CumulusCore alone.

3. **Change the middleware.**
   - `serve(_:as:cacheControl:on:)` becomes synchronous-throwing and total:
     `guard let opened = try OpenedFile.open(file) else { return Response(status: .notFound) }`,
     then `opened.response(mediaType:on:)`, then the three header lines it
     sets today. The 404 lives *inside* `serve`, so the three callers that
     require the file (the original, the development fallback, the open
     after a build) cannot handle a missing file differently from each
     other. Nothing is logged for it.
   - `.original`: drop the `isRegularFile` guard; `return try serve(…)`.
   - `.variant`: keep the original lookup exactly as it is (the serving
     guarantee; still up to four `stat`s). Replace
     `if AttachmentStore.isRegularFile(file) { return try await serve(…) }`
     with one open:
     `if let opened = try OpenedFile.open(file) { return <the same response and headers> }`
     and fall through to the registered-set check and the build when it is
     `nil`. Factor the header lines so both spots share them.
   - Leave every `catch` arm of the build, the log lines and the fallback
     notice as they are.
   - Update the type's doc comment: one bullet saying a file removed before
     it is opened is a 404 and one removed after is sent whole (ADR 0084,
     amended), and that `Range` is not honoured.
   - `AttachmentStore.isRegularFile` stays: `exists`, `download`, the
     builder and the original lookup still use it.

4. **Tests** (see Test Strategy). Write the race tests first and run them
   against the code before step 3 (stash nothing: write step 4's tests on
   top of step 2 with the middleware untouched, see them fail, then do
   step 3). Record the failing output for the PR body.

5. **Docs.**
   - ADR 0084: directly under the serving guarantee bullet add
     `*Amended <date> (#558): the middleware opens a served file once and streams from that descriptor, so the 500 is gone; see the amendment at the end.*`
     Then a section `## Amendment, <date> (#558): a served file is opened once`
     stating: what Vapor did by path (two windows, the bare 500 `Abort`);
     the choice and the two refusals with their reasons (error mapping
     cannot reach W2; NIO's handles trap when dropped open, and a `HEAD`
     drops one); the two outcomes (404 before the open, the whole file
     after); that ETag, `Last-Modified` and 304 are unchanged; that `Range`
     is no longer honoured on `/uploads/`; that `download` is unchanged and
     which issue tracks it; that no lock or cache was added; and a "not
     measured" line (no timing was taken; the read path is the same chunk
     size on the same thread pool).
   - ADR 0069 decision 7: under the first bullet,
     `*Amended <date> (#558): it no longer calls `asyncStreamFile`; it opens the file once and streams from that descriptor. See ADR 0084's amendment of the same date.*`
   - README index line, SKILL.md sentence, ledger tick.

6. **Gate.** `swift format`, then `bin/check` through the gate runner
   (`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 558 bin/check`).
   Then the targeted suites in `swift:6.2-noble` on the container's own
   filesystem (source from `git archive`), filtered to
   `OpenedFileTests|AttachmentServingTests|AttachmentDownloadTests|AttachmentStoreTests|VariantBuilderTests|AttachmentBootTests`.
   No generator changed, so the generator-build run is not needed. State
   both results in the PR body.

## Test Strategy

Swift Testing, no MongoDB, no real `vips`. No existing test or golden
changes: `servedAttachmentHeaders` already pins the ETag round trip to a
304 and must pass untouched, which is the proof the ETag format survived.

**No production seam is needed.** Two things in the existing design give a
deterministic interleaving from outside:

- Vapor's in-memory tester calls the responder and only then collects the
  body (`VaporTestUtils/TestingApplication.swift:165-169`). A test
  middleware registered with `app.middleware.use(…, at: .beginning)` wraps
  `AttachmentMiddleware` (which `configure` appends), so it can unlink the
  file after the response object exists and before one byte is read.
- The development fallback awaits `builder.isAvailable()`, which runs the
  fake `vips --version`, between the original's check and its open. A fake
  whose `--version` removes the original and exits 1 puts the unlink
  exactly in that gap.

**`OpenedFileTests` (new suite "An opened file"):**

- `missingFileIsNil` — a path that does not exist, and a path under a
  regular file (`ENOTDIR`), both return `nil` without throwing.
- `directoryIsNil` — a directory returns `nil`.
- `opensThroughASymlink` — a symlink to a regular file opens, with the
  target's size (the old check used `stat`, which follows links).
- `unlinkedAfterOpenStillReads` — open, `unlink`, build the response in a
  route, collect it: 200, every byte, `Content-Length` equal to the size.
  Use a file larger than one chunk (300 KiB of a counting pattern) so the
  chunk loop and the offsets are covered.
- `droppingItClosesTheDescriptor` — deterministic, with no descriptor-number
  guessing: open A and take `flock(A.descriptor, LOCK_EX | LOCK_NB)` (0);
  open B on the same path and see `flock(B.descriptor, LOCK_EX | LOCK_NB)`
  fail with `EWOULDBLOCK`; drop A; the same call on B now returns 0. The
  lock belongs to A's open file description and is released only when it
  closes. This pins the `deinit`, which is what makes `HEAD` and a dropped
  response safe.
- `notModifiedCarriesTheLength` — `If-None-Match` equal to the ETag gives
  304 with `ETag`, `Last-Modified` and `Content-Length` of the size, and an
  empty body.

**`AttachmentServingTests` (additions):**

- `originalRemovedDuringTheFallbackCheckIs404` — the criterion-1 test.
  Testing environment, a stored GIF, `fake.write(.versionFailsRemoving(path: <the original's path>))`,
  `app.logger` set to a `CapturingLogHandler` (`LogRecorder`, already in
  `AssetsTests.swift`), then `GET` the `wide` variant URL. Expect 404;
  `logs.errors` and `logs.warnings` empty; the original gone from disk
  (the positive control that the script ran); `fake.lines("count")` empty
  (no thumbnail ran). **Without the fix this is a 500** with an error line:
  Vapor's `info(forFileAt:)` returns `nil`.
- `fileRemovedBeforeTheBodyIsReadIsStillSentWhole` — two rows, the original
  URL and an on-disk variant URL (write the variant file directly at
  `layout.publicVariant(…)`, as `unregisteredVariantIs404` already does). A
  private test middleware at `.beginning` calls `next`, checks the response
  is a stream (`response.body.buffer == nil`), unlinks the served file and
  returns the response. Expect 200, the exact bytes, no error logged.
  **Without the fix the tester throws**: Vapor opens by path inside the
  body closure and writes `.error`. This is W2, and it is also the third
  criterion's proof: a stream whose file goes away completes.
- `everyRequiredFileGoesThroughOneOpen` is not a test; it is the mutant
  argument to put in the PR body. `serve` answers the 404 itself and is the
  only route to a response for the original, the fallback and the post-build
  open, so the first test above covers all three. The post-build open has
  no outside hook (the builder's own look runs after the child exits), and
  a seam was not added for a call site that shares the one tested function.
- `headRequestHasTheStatusAndHeadersOfGet` — `HEAD` on the original:
  200 and the same headers as `GET`. (The in-memory tester does not strip
  `HEAD` bodies; the descriptor claim is carried by the unit test above.)
- `rangeIsNotHonoured` — `Range: bytes=0-9` on an original answers 200 with
  the whole image. Pins the recorded behaviour change so it cannot drift
  back by accident.

**`FakeVips`:** add `case versionFailsRemoving(path: String)`; `--version`
runs `/bin/rm -f "<path>"; exit 1`, the action is the copy the other
`version*` modes use, and `description` gains the name. It is written with
the same writer as every other mode, so whatever #531 does to that writer
covers it.

**Failing-first evidence.** The PR body quotes the two race tests failing
on the middleware as it is on master (step 4) and passing after step 3.

## Non-Goals

- **No change to `AttachmentStore.download`.** Same race, private files,
  and it would reuse `OpenedFile`, but the issue is about the middleware,
  `download` needs `Range` kept for large exports, and its headers and
  tests are separate. File a follow-up ("Gap: a private download racing a
  purge answers 500") and name it in ADR 0084's new section.
- **No change to `AssetMiddleware`.** Assets are not purged.
- **No `Range` support** in `OpenedFile`, and no `Accept-Ranges` header.
- **No lock, no cache, no in-flight table** between serving and purging.
  The issue forbids them and the open makes them unnecessary.
- **No change to `VariantBuilder.build`'s early return**, to `purge`, or to
  the order of the purge's unlinks.
- **No public or `package` API**: `OpenedFile` is not offered to apps, and
  no test hook is added to production code.
- **No swift-nio product in `Package.swift`** and no `_NIOFileSystem` import.
- **Do not touch `ChildCommand.swift` or anything for #562** (the Linux
  SIGSEGV in `Process.run`). See Risks.
- **Do not rewrite the 2026-12-17 amendment's text** in ADR 0084; add the
  dated note and the new section.
- No `sendfile`, no memory mapping, no tuning of the chunk size.

## Risks

- **We now own what Vapor did for us.** ETag, `Last-Modified`, 304, content
  length and the chunked read are ours for `/uploads/`. The ETag format must
  match Vapor's exactly or every cached image revalidates to a full 200
  once; the untouched `servedAttachmentHeaders` test and the 304 unit test
  guard it. A wrong byte count breaks the response (Vapor checks it).
- **`Range` goes away on `/uploads/`.** Legal and recorded, but it is a
  visible change; the owner may want it kept (cost stated in Understanding).
- **Nothing was compiled.** The Darwin/Linux `stat` field split and the
  `runIfActive` closure's sendability are the likeliest first errors. The
  Linux half can only be seen in the container, since CI is off.
- **Blocking calls.** `open` and `fstat` run inline on the request's task,
  as the `stat` calls do today; reads go to the thread pool. Do not move
  `pread` onto the cooperative pool.
- **#562 interplay (out of scope).** #562 suspects descriptors being opened
  and closed by other threads while corelibs `Process.run()` sets up a
  spawn. This fix does not add descriptor traffic: Vapor already opened and
  closed one descriptor per served file, and we now do the same, a little
  earlier in the request. Ours is `O_CLOEXEC`, so a `vips` child never holds
  a purged image open. One new test spawns a child (the fake `--version`),
  as the existing serving and boot tests do; the others spawn nothing. If
  the noble run dies with signal 11 inside `Process.run`, that is #562: say
  so in the PR, rerun, and do not chase it here. The same test writes a
  script and runs it, so it shares #531's `ETXTBSY` exposure on Linux with
  every other `FakeVips` test.
- **The flock test** relies on `flock` being per open file description on
  both platforms (it is, by POSIX practice on macOS and Linux); not run
  during planning. If the container's filesystem refuses `flock`, fall back
  to asserting `fcntl(descriptor, F_GETFD) == -1` in a suite marked
  `.serialized`, and say so.
- **Plan and branch state.** This worktree's branch carries test-only edits
  for #556, #557 and #530 in `AttachmentBootTests`, `VariantBuilderTests`
  and `MultipartRequestTests`, and ticks in `docs/issues/m5/README.md`. Of
  the files listed here only the ledger overlaps, on different lines.

## Complexity Assessment

medium — about 120 lines of new internal code that replace a Vapor call
with our own open, headers and chunked read on two platforms, plus race
tests that need no seam; the risk is in matching Vapor's headers exactly
and in the Linux-only spellings, not in the design.

## Amendment (2026-12-17, after review of PR #581)
1. `OpenedFileTests`: a parity row that serves one file through `OpenedFile.response` and through `request.fileio.asyncStreamFile`, and asserts equal `ETag`, `Last-Modified` and `Content-Length`. This pins Vapor's format so client caches survive.
2. The 404 after a build: add a deterministic `AttachmentServingTests` row if one exists without a production seam (for example, a FakeVips mode whose thumbnail step exits 0 without writing the output file, so the post-build open finds nothing). If none exists, add no seam; say so in the PR body.
3. ADR 0084 amendment: drop "as it was" from "stays a logged 500". Say instead that a `stat` failure used to be a silent 404, and `EMFILE` or `EACCES` used to cut the body; now a non-`ENOENT` open failure is a logged 500. Replace "NIO's response encoder" with Vapor's `HTTPServerResponseEncoder`.
4. Rename `headRequestHasTheStatusAndHeadersOfGet` to describe what it asserts (header parity between HEAD and GET).
5. `OpenedFileError.description`: use `String(validatingCString: strerror_r…)` or Foundation's `POSIXErrorCode` description rather than bare `strerror`, portable on Darwin and Glibc. If no warning-free portable spelling exists, print the errno number and name only.
