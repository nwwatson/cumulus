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

## Variant builder planning (#438, 2026-12-16)

Read or reasoned, **not run** unless marked; re-check before citing.

- Noble's libvips is **8.15.1-1.1build4** (packages.ubuntu.com, read). `libvips42t64` depends on
  libwebp7, libcgif0, libheif1, libmagickcore, libpoppler-glib8t64, librsvg2-2 and ~40 more: expect a
  large runtime-image delta and loaders for SVG/PDF inside vips (the sniffer is the first guard).
- `vips thumbnail <in> <out> <w>` boxes to w×w (`--height` defaults to the width, libvips docs): a
  portrait needs `--height 10000000` to match Rails' `resize_to_limit [w, nil]`. A landscape-only
  fixture hides it; always plan a portrait row.
- libvips is permissive: a truncated JPEG normally exits 0 with a grey band; "typed error, no
  variant" needs `--fail-on`.
- A fake `vips` shell script behind a `package` executable seam lets coalescing, concurrency bound,
  timeout-kill, failure cleanup and the boot refusal run on hosts without vips; only pixel tests
  need the real binary. The planning Mac had no vips (brew present).
- A vips boot check must exempt `App assets build`: the image's build stage has no vips by ADR 0069.
  A new boot refusal breaks any test booting a variant-registering app outside dev/testing; running
  the suite on a vips-less host finds them.
- The child should not inherit the server's environment (secrets); `Process.environment` replaces.
- `Tests/CumulusTestSubprocess` is the async child runner for tests; CumulusCoreTests did not depend
  on it before #438. `Sources/CumulusAssets/Tailwind.swift` is the blocking-wait precedent in a
  library target.
- Container probes follow `docs/demos/m3/queue-claiming/{probe,app}`: git-archive from the index,
  `--build-context cumulus=…`, an app on public API only, transcript unedited beside a README.
- ADR gaps of the "draft N pins it" kind are listed as G-items with one proposal each and recorded
  in a new extends-record plus dated `*Amended …*` pointer notes in the parent ADR.
- From memory of image_processing (unverified): its vips `thumbnail` sharpens by default and its
  saver does not strip metadata.

## Variant builder limits (#535, 2026-12-16)

- **Deadline on the queued build, not on each request.** An actor slot queue of identified
  waiters (`id` + `CheckedContinuation<Bool, Never>`), a `Task.sleep` timer per waiter that calls
  an actor-isolated `expire(id)`, remove-before-resume in both grant and expire: probed under
  `-swift-version 6 -warnings-as-errors` on 6.4.4 and 6.2.4 (noble). Per-request timers are what
  create "requester gone, build still counted" states; avoid them.
- A slot-wait failure needs its own error case: reusing `.timedOut` makes the middleware log
  "vips ran past 30 s and was killed" for a build that never started a child.
- Builder tests prove order by state (an internal `load` snapshot, fake-vips `pids`/`count`
  lines), end hung children with `kill(pid, SIGKILL)` and keep the child timeout long; a fake mode
  that hangs by spec avoids rewriting the script mid-test (#531 ETXTBSY).
- `VariantBuilderSettings` is built at three test call sites (AttachmentBootTests,
  AttachmentServingTests, VipsTestSupport): add fields as defaulted init parameters.
- SKILL.md (~line 1204) restates the builder's failure behaviour; ADR 0084 behaviour changes
  make it stale. Next free ADR after this session: 0086.
- #536 owns `runChild` (rename, scratch cleanup, purge race, stale `*.tmp.*`).
- Heavy commands go through `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <issue> <cmd>`.

## Purge/build races (#536, 2026-12-17)

Reasoned from POSIX and the code, not run; re-check before citing.

- **Write-then-look closes a purge/build race without a lock, across processes:** purge unlinks
  the original and only then lists the directory; the builder renames and only then looks for
  the original, undoing the rename if it is gone. A check before the rename is only an
  optimisation. The middleware requiring the original is the serving guarantee; the protocol is
  the disk guarantee. Purges can come from a job process, so an actor hop would not cover them.
- `<root>tmp/` is on the root's filesystem by ADR 0069 decision 2, so builder scratch can live in
  a flat `tmp/` subdirectory: a `serve`-boot sweep of it is bounded by crashed builds, where a
  sweep of key directories is one `readdir` per attachment.
- An age test on stale files defeats a "next build" sweep: a file from a killed build is seconds
  old when the restarted server gets the same request.
- `FileManager.removeItem`'s behaviour when an entry vanishes mid-walk was not probed; plans
  avoided depending on it (hand-rolled flat unlink + `rmdir`).
- `app.testing()` boots (and so runs `serve`-gated boot sweeps) once per application; test
  `Application.make` arguments default to no command, which counts as `serve`.
- The fake vips child has no `PATH` until the script sets it; early script lines use builtins or
  absolute paths.

## Stale-copy saves vs `attach` (found 2026-12-17, #450 amendment, prose-swift#59)
- `attach` purges the replaced file only after its own save, so it cannot stop a *different* request's
  stale copy (restore, scheduled publish, second tab) from writing a purged image back via whole-document `save`.
- The app fix that needs no framework change: put the attachment field in `readonlyFields` (ADR 0061) and write
  it with `updateAll(.set(\.field, to:))` inside `attach`'s save closure, only when a file was sent. `create`
  (insert) writes readonly fields, so it needs nothing more.
- A field-scoped `updateAll` in place of `save` cannot keep validations: `validationErrors` is internal and
  `ModelNotFound.init` is `package`. Do not plan "hand-run the rules".
- ADR 0069's `attach` sample (`$0.save`) carries the race into every app. #447/#448/#449 (SiteSetting/Identity
  attachments) have the same hazard; a cumulus doc/issue follow-up is an owner call.
- Distinguish a file refusal from other 422s via `failed.errors[\.field]` (public subscript; only `attach` adds
  errors there). Do not prefix-match "Featured image".
- prose-swift has no JS test harness (no package.json or *.test.js): autosave script changes are covered by a
  manual browser check in the PR plus request tests of the JSON contract.
- prose-swift `Package.swift` uses `path: "../cumulus"` (the main checkout). "Gate against cumulus master" means
  ff-pull that checkout first, and only if it is clean.

## FakeVips record ordering (#556, 2026-12-17)

- The `hangOn` fake writes `pids` in its prologue, then forks `env > env.last`, then writes
  `count`. A pid in `pids` does not imply a `count` line, and a killed child may never write one.
  Plan tests to assert "no `count` line for the specs that must not run" (filter by spec), never an
  exact total that includes a hung or killed child. `hold` and `copy` reads after the child exited
  are safe. `VariantBuilderTests` uses no Mongo.
- Forced-race proof for this class of flake: a temporary `/bin/sleep 2` before the fake's `count`
  write makes the old assertion fail every time; pair it with loop runs, do not rely on loops alone.

## Flaky-test planning (#557, 2026-12-17)

- **Classify each row's timeout before touching it:** a row that asserts an exit status uses the
  timeout as a liveness guard only (long is the honest value); a row whose child never answers is
  deterministic at any short value. A wall-clock `<` bound on a whole boot is the fault, not a pin.
- Rows with `.absent` never spawn a child, so their `versionTimeout` is inert.
- A timed-out reason string is built from the setting, not from elapsed time; interpolate the
  `Duration` in the expectation (`0.3 seconds`, `30.0 seconds` on 6.4, probed) instead of a literal.
- **"Two runs side by side" in one worktree is not concurrent:** `swift test` holds `.build/.lock`.
  Plan a second build directory (`cp -cR .build` + `--scratch-path`, untried) and a pre-edit control
  run under the same load, or the green loops prove little.

## Serving a file by descriptor (#558, 2026-12-17)

Read from `.build/checkouts` (Vapor 4.122.1, swift-nio 2.102.0), not run; re-check before citing.

- **`asyncStreamFile` touches the path twice after the caller's own check:** `FileSystem.info` (nil
  for a missing file ⇒ a bare `Abort(.internalServerError)`, there is no "no such file" error to
  match), then the open, which runs lazily inside the body closure after the 200 head is sent.
  An error mapping can only cover the first window. `FileIO.init` is internal and nothing in Vapor
  streams a descriptor the caller holds.
- **NIO handles trap when dropped open:** `_NIOFileSystem`'s `SystemFileHandle.deinit` is a
  `fatalError`, and `NIOFileHandle` likewise; its descriptor initialisers are deprecated. A `HEAD`
  response never runs its body closure (`HTTPServerResponseEncoder`), so a handle captured by the
  closure is dropped unclosed. Plan a raw descriptor in a `final class` with a closing `deinit`.
- **Deterministic race tests without a production seam:** the in-memory tester calls the responder
  and then collects the body, so a test middleware at `.beginning` can unlink between "response
  made" and "body read"; a fake `vips --version` that removes a file sits in the dev-fallback's
  `await`. `flock` on two opens of one path proves a `deinit` closed a descriptor without guessing
  descriptor numbers (untried).
- `LogRecorder`/`CapturingLogHandler` in `Tests/CumulusCoreTests/AssetsTests.swift` are
  non-private; set `app.logger` to capture request logs in any CumulusCore suite.
- `purge(_: PrivateAttachment?)` exists, so `download` shares any check-then-stream race.
- ADR 0069 decision 7 names `asyncStreamFile`: a mechanism change there needs a dated note too.
