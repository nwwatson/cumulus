# Issue #438: Risk: image variants with libvips in the container (Linux, timing, memory, WebP, failure modes)

Planned 2026-12-16 against `origin/master` at `977ea6b` (#437 is merged as
`4f4b218`, PR #521). Labels: `area:view`, `kind:risk`, `complexity:high`.
Blocked by #428 (ADR 0069, accepted) and #437 (merged). Both are done.

## Understanding

Two things, in one PR:

1. **Build the variant builder ADR 0069 describes** (decisions 1 and 6). A
   registered `AttachmentVariant` that is not on disk is built on first
   request by running `vips thumbnail` as a child process, into a scratch
   file beside the original, then renamed into place and served. Builds are
   bounded (at most N at once), coalesced (one build per variant however
   many requests ask), timed out (the child is killed), and typed when they
   fail. Outside development and testing, boot is refused when a variant
   set is registered and `vips` does not run.
2. **Prove it on the deploy images and record the numbers**: `swift:6.2-noble`
   to build, `ubuntu:noble` plus `libvips-tools` to run, as uid 1000, on a
   named volume, in a container capped at 512 MB. The probe script, the
   transcript and a README live under `docs/demos/m5/image-variants/`. The
   numbers confirm or amend ADR 0069 decisions 1 and 6.

The issue's "Changes from the accepted M5 ADRs" section and ADR 0069 override
the issue body where they differ:

| Issue body | What is built |
|---|---|
| "ADR 01 picks one of two routes" | Decided: the `vips` CLI as a child process (ADR 0069 decision 1). No C shim, no package. |
| `variant(.limit(width: 768), format: .webp(quality: 80))` | The registered `AttachmentVariant` enum and `image.url(ImageVariant.column)`, already built by #437. |
| "the gallery fallback `[800, 600]` or `[1024, 768]`" | Dropped (ADR 0069's variant mapping: dead for raster-only uploads). `.gallery` (limit 800, WebP) replaces it. |
| "the profile form's 96×96 in the original format" | Merged into `.avatar96` (WebP), owner-confirmed 2026-12-15. |
| "lazy or eager is decided here" | Lazy is the decision. It changes only if the 24 MP first-view set exceeds 2 s p50 (decision 6). |
| "vips missing: boot is refused or the original is served" | Both, by environment: boot refused outside development and testing; the original with `no-cache` in development and testing (decision 6). |

**What #437 already built (verify, do not rebuild).** In
`Sources/CumulusCore/Storage/`: `AttachmentVariant`, `ImageTransform` and its
`Format`, the spec names and their strict parse, `outputType(for:)`
(`AttachmentVariant.swift`); `Attachment.url(_:)` and `srcset(_:)`;
`DiskLayout.publicVariant` and the strict `/uploads/` parse; the 404 for a
spec outside the registered set, serving a variant file already on disk, and
the 40-megapixel header check at `store` (`ImageSniffer.swift`); SVG, PDF and
HEIC refused by the sniffer. `AttachmentMiddleware.swift` has one branch
marked `// #438 replaces this branch with the variant builder.` That branch
is this issue's entry point.

**Facts established while planning** (2026-12-16; "read" means not run):

- The Mac this is planned on has **no `vips`** (`which vips`: not found).
  Homebrew is present. The real-vips tests therefore skip on this Mac
  unless vips is installed; see Test Strategy.
- Ubuntu's package index (read, `packages.ubuntu.com/noble/libvips42t64`)
  lists **libvips 8.15.1-1.1build4** for noble, depending on `libwebp7`,
  `libcgif0`, `libheif1`, `libmagickcore-6.q16-7t64`, `libpoppler-glib8t64`
  and `librsvg2-2` among about forty libraries. So WebP and GIF save are
  probably compiled in, the image will grow a lot, and vips on noble can
  very likely load SVG, PDF and whatever ImageMagick loads. None of that
  is proven until step 1 runs it.
- **Unprobed, from the libvips documentation, and it changes ADR 0069's
  printed command:** `vips thumbnail <in> <out> <w>` fits the image inside a
  `w`×`w` square, because `--height` defaults to the width. A portrait
  3000×4000 original at width 768 would come out 576×768, not 768×1024.
  Rails' `resize_to_limit [w, nil]` passes a very large height. The `limit`
  command needs `--height 10000000`. The issue's one fixture is landscape
  and would hide this; the plan adds a portrait fixture.
- **Unprobed:** libvips is permissive by default. A truncated JPEG usually
  gives a variant with a grey lower part and exit status 0. The issue
  requires a typed error and no variant, so the command needs `--fail-on`.
- **Unprobed, from memory of the gem:** image_processing's vips `thumbnail`
  applies a sharpening convolution by default, and its saver does not strip
  metadata. Step 1 reads the gem (rubygems, 2.1.0, not installed locally)
  and records both; neither is replicated (Non-Goals).

No Prose source file is unread: `image_optimization_helper.rb`,
`digest_mailer.rb:27-34`, `Gemfile:49-51` and `Dockerfile:19` in
`~/Projects/full-stack-vapor/prose-rails` match ADR 0069's survey table.

## Milestone

M5, "Rails Prose can be turned off" (PRD §5; PRD §6 names image processing
as a standing risk for this milestone). Prose needs that pull it: the post
page's `srcset` and the OG image (#450, draft 23), author avatars (#449,
draft 22), related-post cards, and the digest mail's image, which
prose-swift's `app/mailers/DigestMailer.swift` leaves as `TODO(M5)`. #449
and #450 are blocked by this issue.

## ADR Coverage

**Covered.** ADR 0069 decision 1 (the vips CLI, how the child runs, the
caps), decision 6 (lazy build, bounded concurrency, coalescing, timeout and
503, failed build, vips absent, the 2 s threshold), decision 8 (variants
strip metadata), decision 11 (vips optional on the test host) and its
"Tests each draft must add" list for #438. ADR 0082 decision 12 names the
branch this issue replaces. ADR 0042 decision 4 is the boot-refusal pattern.
No Swift package dependency is added and `Package.swift`'s dependency list
does not change: `vips` is a child process.

**ADR 0069 does not fully cover the work.** It hands several things to this
issue ("draft 11 pins the exact spelling", "draft 11 sets it from the memory
numbers", "draft 11 records whether that needs a negative cache") and leaves
others unspelled. Following #437 (ADR 0082), each gap below has one proposed
answer. **The pipeline stops at the plan gate until the owner accepts them.**
Only G1 adds app-developer-facing surface; the rest are internal behaviour
an app developer can observe.

- **G1. The boot refusal's error.** Proposed: one new case on the public
  `AttachmentError`, `vipsUnavailable(reason: String, environment: String)`,
  beside `rootNotWritable` and `uploadRouteWithoutStorage` (ADR 0082
  decision 6). Its description names the fix: install `libvips-tools` in
  the runtime image (`brew install vips` on macOS), or register no variant
  set.
- **G2. No public knob for the limits.** ADR 0069 says "default 2" and
  "default 30 s" without spelling a setting. Proposed: constants, no public
  API (no Prose need for a setting). A `package` seam exists for the
  framework's own tests only.
- **G3. The command, pinned by step 1.** Proposed shape (each flag kept only
  if the probe shows it works on noble's libvips):
  - `limit`: `vips thumbnail <in> <out>[<save options>] <w> --height 10000000 --size down --fail-on <level>`
  - `fill`: `vips thumbnail <in> <out>[<save options>] <w> --height <h> --crop centre --fail-on <level>`
  - save options: `Q=<quality>` for WebP only, plus the metadata option
    (`keep=none` or `strip`, whichever noble's libvips accepts without a
    warning; that is ADR 0069's "first check");
  - `--export-profile srgb`, only if the probe's Display P3 row shows the
    stripped variant keeps its colours with it and loses them without it;
  - an animated GIF gives a single-frame variant (the first frame).
  `--height 10000000` is a correction to the command printed in ADR 0069
  decision 1, not a new behaviour: it is what "no upscaling, matching
  `resize_to_limit`" needs for a portrait image.
- **G4. The child's environment is not inherited.** The child decodes
  hostile input, and the server's environment holds `SECRET_KEY_BASE`,
  `MONGO_URL` and the API keys. Proposed: the child gets exactly
  `VIPS_CONCURRENCY=1`, `VIPS_BLOCK_UNTRUSTED=1`, `TMPDIR=<root>tmp/` and
  `LANG=C`, plus `--vips-cache-max=0` on the command line if step 1 shows
  the flag is accepted.
- **G5. What a request gets.** A timeout is 503 (ADR 0069). Any other build
  failure (non-zero exit, killed by a signal, the binary gone, an empty
  output, a failed rename) is logged at `error` with the key, the spec and
  the capped stderr, and answers the 500 page. An original that is not on
  disk is 404, as today. ADR 0082 decision 12's "503 elsewhere" arm goes
  away with the branch it described.
- **G6. No negative cache,** unless step 7's numbers say a failing build is
  expensive (rule in step 7).
- **G7. Scratch files** sit in the key's own directory as
  `<spec>.<16 hex>.tmp.<ext>` (the output; vips picks the saver from the
  extension) and `<spec>.<16 hex>.tmp.log` (stderr). The strict URL parse
  already refuses both names (three dot-separated pieces), and `purge`
  removes them with the directory.
- **G8. Where vips is found.** The first executable named `vips` on the
  server's `PATH`. No public setting for the path. In development and
  testing it is looked up once per application, at the first variant
  request; elsewhere at boot.
- **G9. The boot check's exemptions.** It runs outside development and
  testing when a variant set is registered, and not for `App assets build`
  (the image's build stage has no vips by design: ADR 0069 decision 1 says
  the build image gains nothing). Every other command needs vips, as every
  other command needs the volume (ADR 0082 decision 11).

<!-- 0083 is taken by #457 (Stripe). Before committing, recheck docs/adr/ on origin/master and open PRs and take the next free number. -->
**How it is recorded.** A new extends-record, **ADR 0084** (the next free
number by `ls docs/adr` on 2026-12-16; no open PR claims one; check again
before writing), "Variant builder spellings and the libvips probe's
results", holds G1-G9 as accepted, the pinned command, the measured values
(vips version, apt packages, image size, N, the timing table against the
2 s threshold) and the verdict on lazy versus eager. ADR 0069 itself gets
only dated pointer notes in the house form (`*Amended 2026-12-NN (#438): …
see ADR 0084.*`, as ADR 0040 carries) at three places: decision 1's
"is **unverified** and is draft 11's first check", decision 1's printed
command (the `--height` correction), and decision 6's "Draft 11's numbers
can amend this". Nothing else in an accepted ADR is edited.

**If the numbers break a decision,** the amendment is the note plus ADR
0084's text, and the work it implies is a new issue, not this PR:

- WebP save missing on noble: stop, file it, record ADR 0069's fallback
  (`.original` for every WebP variant) in ADR 0084.
- 24 MP first-view set over 2 s p50: decision 6 changes to "lazy plus a
  warm-up job enqueued by `store`". That needs CumulusCore to reach
  CumulusQueue, which it does not depend on; it is a `needs-adr` gap issue,
  filed and added to the ledger before #450. This PR still ships lazy.

## Files to Touch

New, `Sources/CumulusCore/Storage/`:

- `VariantBuilder.swift` — the actor: admission (at most N children), single-flight per destination path, scratch file, rename into place, cleanup; the availability lookup for development and testing.
- `VipsCommand.swift` — pure: the argument array and the fixed environment for a transform, an original type and an output type; the `PATH` search for `vips`. No process is run here, so it is unit-tested everywhere.
- `ChildCommand.swift` — runs one executable with an argument array and a replaced environment, stderr to a file, awaited through `terminationHandler` and a checked continuation, killed with `SIGKILL` at the timeout. Also the short blocking form the boot check uses.
- `VariantBuildError.swift` — the internal typed failure: `timedOut`, `exited(status:stderr:)`, `signalled(signal:stderr:)`, `spawnFailed(reason:)`, `emptyOutput`, `storeFailed(path:reason:)`.

Changed, Sources:

- `Sources/CumulusCore/Storage/AttachmentMiddleware.swift` — the marked branch calls the builder, then serves the built file; maps `timedOut` to 503 and every other failure to a thrown error (the 500 page); keeps the original-with-`no-cache` fallback only for development and testing with vips absent; doc comment.
- `Sources/CumulusCore/Storage/AttachmentBootHandler.swift` — the vips check (G9) after the writable check; doc comment.
- `Sources/CumulusCore/Storage/AttachmentError.swift` — the `vipsUnavailable` case and its description (G1).
- `Sources/CumulusCore/Storage/AttachmentStore.swift` — `AttachmentConfiguration` holds the builder; a `package` settings seam (executable, timeout, N, boot-check bound) for tests; `configure`'s doc comment says what vips does and what happens without it.
- `Sources/CumulusCore/Storage/DiskLayout.swift` — the two scratch paths (G7).
- `Sources/CumulusCore/Storage/AttachmentVariant.swift` — doc comments only: `limit` bounds the width whatever the orientation; an animated GIF gives its first frame; variants carry no metadata.
- `Sources/CumulusTesting/TestImages.swift` — `package` builders for a JPEG carrying an EXIF block (orientation, a GPS IFD and a marker string). Built a statement at a time (`bytes += …`): Swift 6.2 does not finish type-checking a long `+` chain of arrays (#437 hit it in this file).
- `Package.swift` — `CumulusCoreTests` gains the existing `CumulusTestSubprocess` target as a dependency (to run `vips` and `vipsheader` from tests without blocking the cooperative pool). No package dependency changes.

New, Tests:

- `Tests/CumulusCoreTests/VipsCommandTests.swift` — the argument arrays and the environment. No vips.
- `Tests/CumulusCoreTests/VariantBuilderTests.swift` — coalescing, the concurrency bound, timeout and kill, failure cleanup, the environment, through a fake `vips` shell script. No vips.
- `Tests/CumulusCoreTests/VariantPipelineTests.swift` — real vips: sizes, formats, EXIF, inputs. Skips without vips.
- `Tests/CumulusCoreTests/VipsTestSupport.swift` — `TestVips.isAvailable()` (cached), fixture generation by vips, the fake-script writer.

Changed, Tests:

- `Tests/CumulusCoreTests/AttachmentServingTests.swift` — `variantFallsBackToOriginalWithoutVipsInDevelopment` forces "vips absent" through the seam; its production half moves to the boot test.
- `Tests/CumulusCoreTests/AttachmentBootTests.swift` — `bootRefusesWithoutVips` and the description pin for the new case.
- `Tests/CumulusCoreTests/AttachmentVariantTests.swift` — the scratch names join `servedPathParse`'s refused list.

Docs:

- `docs/demos/m5/image-variants/probe` (new) — the bash probe.
- `docs/demos/m5/image-variants/app/` (new) — `Package.swift`, `Dockerfile`, `Sources/App/{Entrypoint,configure,ProbeVariant,StoreCommand}.swift`: a small `App serve` on Cumulus's public API only, depending on the checkout by path, as `docs/demos/m3/queue-claiming/app` does.
- `docs/demos/m5/image-variants/transcript.txt`, `linux-tests.txt`, `README.md` (new) — the unedited output, the container test run, and the tables read from them.
- `docs/adr/0084-variant-builder-spellings-and-libvips-probe.md` (new), `docs/adr/README.md` (index line), `docs/adr/0069-attachments-storage-and-image-variants.md` (three dated pointer notes, nothing else).
- `.claude/skills/cumulus-conventions/SKILL.md` — the Attachments section: the "Until #438 …" sentence becomes what the builder does, what a request gets on failure, the boot refusal, and the test rule (variant tests skip without vips).
- `README.md` — a short "Image variants" note: `brew install vips` on macOS, which tests skip without it, and that the runtime image needs `libvips-tools`.
- `docs/issues/m5/README.md` — tick #438; add the prose-swift carry-over line and a line per gap issue filed.

Not touched: `Sources/cumulus/AppTemplate/Dockerfile` (a generated app registers no variants; ADR 0069 calls `libvips-tools` an app image change), any CumulusData file, any golden.

## Order of Operations

Heavy commands (`swift build`, `swift test`, `bin/check`, `docker build`,
`docker run` of a build) go through
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 438 <cmd…>`.
The Docker VM is shared (7.75 GiB; a sibling's Mongo was OOM-killed on
2026-12-16 while another session's container used 4 GiB): check
`docker stats` before a build, name every container, volume and image
`cumulus-438-…`, remove only those by name, and never restart Docker.
Mongo for the gate: `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_438`.

0. **Rebase and read.** Fetch; confirm the branch is on current
   `origin/master`. Read ADR 0069 decisions 1, 6, 8 and 11, ADR 0082
   decisions 9, 11 and 12, and `Sources/CumulusCore/Storage/`. Confirm
   G1-G9 were accepted at the plan gate; if any was changed, follow the
   owner's version.

1. **Raw probe on noble, before any Swift.** Write the first half of
   `docs/demos/m5/image-variants/probe` and run it. It builds one probe-only
   image (`ubuntu:noble` + `ca-certificates tzdata` as prose-swift's runtime
   stage, then `libvips-tools` with `--no-install-recommends`, plus `time`
   and `libimage-exiftool-perl` in a further layer that is not measured)
   and runs every command as `-u 1000:1000` with its work directory on a
   named volume (never a bind mount). It records, in this order:
   - the apt packages added and how many they pull in; `vips --version`;
     `uname -m`; `docker image inspect` size of the base runtime stage and
     of the stage with `libvips-tools`;
   - `vips -l foreign` filtered for webp, gif, jpeg, png, heif, svg, pdf and
     magick: which loaders and savers exist;
   - **WebP save**: a WebP variant is written, `vipsheader` reads its size.
     If it fails, stop here (ADR Coverage, "If the numbers break a
     decision");
   - **`strip` versus `keep=none`**: both spellings, exit status and stderr;
     pin the one that is accepted without a deprecation warning;
   - **`--height`**: a 3000×4000 portrait at width 768 with and without
     `--height 10000000` (expected 576×768 without, 768×1024 with);
   - **`--fail-on`**: a JPEG cut at half its length, at each level (`none`,
     `truncated`, `error`, `warning`); pin the least strict level that
     exits non-zero and leaves no usable output;
   - **`--vips-cache-max=0`** and `VIPS_CONCURRENCY=1`: accepted or not;
   - **`VIPS_BLOCK_UNTRUSTED=1`**: what `vips thumbnail` does with an SVG
     and a PDF, with and without it (informational: the sniffer refuses
     both before vips; this is the second line);
   - **inputs**, each with `vipsheader -a` of the result: EXIF orientation 6
     (upright or not), PNG with alpha to WebP (4 bands kept), animated GIF
     (frames in the output), WebP input, CMYK JPEG, 16-bit PNG, a JPEG with
     an embedded Display P3 profile with and without `--export-profile srgb`
     (made with `vips icc_transform … p3`), GIF to GIF (`.original` on a GIF
     needs `gifsave`), WebP to PNG (`.mailSafe`), and a HEIC made on the host
     with `sips -s format heic` when `sips` exists (what vips itself would
     do; the app refuses it at upload);
   - **metadata**: a fixture with GPS tags (exiftool); `vipsheader -a` of
     the variant with and without the strip option.
   Fixtures are generated by vips in the script (for example
   `gaussnoise` blurred and saved as JPEG; choose a recipe whose 24 MP file
   lands in the 5-10 MB a phone photo has, and print the recipe and sizes).
   Nothing is downloaded. Then read image_processing 2.1.0's
   `lib/image_processing/vips.rb` (fetch the gem from rubygems; read, not
   run) and record whether a Rails variant strips metadata and whether it
   sharpens. If `gifsave` is missing, or any row has no acceptable answer,
   stop and file it before writing the builder.
   *Verify:* the transcript section exists and every row has a recorded
   answer; the command in G3 is now exact.

2. **`VipsCommand`.** From a transform, the original's `ImageType` and the
   output `ImageType`, return the argument array step 1 pinned; return the
   fixed environment (G4); find `vips` on a given `PATH` string (first
   regular, executable file; absolute path returned). Every path argument is
   built by `DiskLayout` from a key. Add `VipsCommandTests`.
   *Verify:* `swift test --filter VipsCommandTests`.

3. **`ChildCommand`.** One async function: executable path, arguments,
   environment (replaces, never merges), a stderr file path, a timeout;
   returns exited(status), signalled(signal), timedOut or spawnFailed.
   Rules, each from a fault this repo already recorded:
   - create and configure the `Process` inside
     `withCheckedThrowingContinuation`, resume from `terminationHandler`,
     as `Tests/CumulusTestSubprocess/TestSubprocess.swift` does. Never
     `waitUntilExit()` first (it hangs on Linux,
     `Sources/cumulus/Subprocess.swift:3-22`) and never a semaphore wait on
     this path (it would hold a cooperative-pool thread for the whole
     build);
   - stdout to `FileHandle.nullDevice`, stderr to a file, not a pipe:
     nothing to drain, so a chatty child cannot deadlock. The caller reads
     at most the first 4 KiB;
   - the timeout is a `DispatchQueue.global().asyncAfter` item scheduled
     after `run()` succeeds. Under a `Mutex` shared with the termination
     handler it checks "still running", records "timed out" and calls
     `kill(pid, SIGKILL)`. The handler takes the same lock, marks exited
     and cancels the item. `Process` is not `Sendable`, so only the pid
     (an `Int32`) crosses into the timer; no `@unchecked Sendable`. Not a
     task group: a continuation resumes once, and a group cannot bound it;
   - `SIGKILL`, not `terminate()`: the child owns nothing but a scratch
     file the builder deletes.
   A second, blocking form for the boot check only: handler plus
   `DispatchSemaphore.wait(timeout:)`, bounded (5 s), as
   `Sources/CumulusAssets/Tailwind.swift:86-95` waits.
   *Verify:* covered by step 5's fake-script tests on macOS; Linux in step 8.

4. **`VariantBuilder` and the middleware.**
   - `build(transform, key, original type, layout)`: if a task for this
     destination path is in flight, await it; otherwise insert a new
     unstructured `Task` into the in-flight dictionary **before the first
     suspension** (actor reentrancy: check and insert in one synchronous
     stretch), and await it. The task waits for one of N slots (a counter
     and a FIFO of continuations on the actor), runs the child, and on exit
     status 0 with a non-empty regular output file renames the scratch file
     to `DiskLayout.publicVariant`. In every other outcome it unlinks the
     scratch output. It always unlinks the scratch log, frees the slot and
     removes itself from the dictionary. The build is an unstructured task
     so a caller that goes away (a closed connection) does not cancel a
     build other requests wait on; the next request finds the file on disk.
   - Constants: N = 2, timeout 30 s (ADR 0069), unless step 7 changes N.
   - The middleware's marked branch becomes: outside development and
     testing, build. In development and testing, ask the builder whether
     vips is available (looked up once per application: `PATH` search, then
     `vips --version` through `ChildCommand` with the short bound); if not,
     serve the original with `no-cache` and log once, as today, with the
     text changed to say vips was not found and how to install it. After a
     successful build, serve `DiskLayout.publicVariant` with the normal
     cache policy. `timedOut` logs and returns 503. Any other
     `VariantBuildError` logs (key, spec, stderr) and is thrown, so
     `ErrorMiddleware` answers the 500 page.
   - The `package` seam on `AttachmentStore`: executable (`search PATH`,
     `a given path`, `absent`), timeout, N, the boot-check bound. Tests set
     it after `configure` and before the first request.
   *Verify:* step 5.

5. **Tests that need no vips** (`VariantBuilderTests`, fake `vips` scripts
   written to a temp directory, mode 0755; see Test Strategy for each
   case). Update `AttachmentServingTests` and `AttachmentVariantTests` as
   listed in Files to Touch.
   *Verify:* `swift test --filter "VariantBuilder|AttachmentServing|AttachmentVariant|VipsCommand"`
   on the Mac, which has no vips: everything here must pass, not skip.

6. **Boot.** `AttachmentError.vipsUnavailable` (G1). In
   `AttachmentBootHandler.didBoot` (sync; `app.testing()` calls only the
   sync path), inside the existing "outside development and testing and not
   the `assets` command" block, after `checkWritable`: when the registered
   set is not empty, find vips and run `vips --version` with the bounded
   blocking wait; not found, a non-zero exit or the bound passing throws
   `vipsUnavailable`. Add `bootRefusesWithoutVips`.
   Then run the **whole** suite on the Mac without vips: any test that
   boots an app outside development and testing with a variant set
   registered now fails at boot and must set the seam. (`CumulusFixtures`
   registers `FixtureVariant`; no fixture test was found booting it in
   production, but grep is not proof.)
   *Verify:* `swift test` passes on a host without vips.

7. **Real-vips tests and the app-level probe.**
   - Write `VariantPipelineTests` (Test Strategy). Run them where vips
     exists: in the container (step 8) in any case; on the Mac only if the
     owner allows `brew install vips` there (open question).
   - Write `docs/demos/m5/image-variants/app` and the second half of
     `probe`. The app's `Dockerfile` copies prose-swift's stages: build on
     `swift:6.2-noble` with
     `swift build -c release --static-swift-stdlib -Xswiftc -no-whole-module-optimization --product App`
     (the #194 workaround), run on `ubuntu:noble` as uid 1000, with two
     runtime targets, one without and one with `libvips-tools`. The app
     registers the nine transforms of ADR 0069's `ImageVariant`, mounts a
     named volume at `/app/storage`, has one plain GET route (`/ping`) and
     one command, `App probe-store <file>`, that stores a file through
     `app.cumulus.attachments.store(_:filename:accepting:)` and prints its
     variant URLs. GET routes only, so it should need neither
     `SECRET_KEY_BASE` nor a database; confirm at first boot and add what
     boot asks for. The repository is `git archive`d from the index into a
     scratch directory and passed as `--build-context cumulus=…`, as the M3
     probes do; nothing builds in the checkout.
   - The probe runs the app with `--memory 512m --memory-swap 512m`, the
     port published on `127.0.0.1` at a random host port, and drives it from
     the host with `python3` (the runtime image has no curl). It records:
     1. **the static binary runs `Process`**: one cold variant request
        answers 200 `image/webp`, and `ls -ln` shows the variant owned by
        uid 1000 with no scratch file left;
     2. **every Prose variant** from one 4000×3000 JPEG: status, content
        type, and `vipsheader` dimensions (`docker exec`);
     3. **timing**, for 12 MP and 24 MP JPEGs, 20 cold runs per width (20
        stored copies, so each request builds): p50 and maximum for 400,
        768, 1536 and 1200; the total for one upload's set (three srcset
        widths plus OG); and the **first-view set** (768 then 1200, in
        sequence) against 2 s p50. The raw `vips thumbnail` time for the
        same rows is taken inside the container with `/usr/bin/time -v`,
        which also gives **peak RSS per variant**;
     4. **memory**: four `vips thumbnail` of the 24 MP fixture at once in
        the capped container (the issue's "4 concurrent variant builds"),
        then eight cold variant requests at once against the app (N at a
        time by design). After each: `/sys/fs/cgroup/memory.peak`, the
        `oom_kill` count in `/sys/fs/cgroup/memory.events`, and
        `docker inspect … .State.OOMKilled`. `/ping` is timed during the
        second run: the server keeps answering;
     5. **failure modes** through the app, each with the response status,
        the log line and `ls` of the key directory: a truncated JPEG
        original; a text file named `.jpg`, an SVG and a PDF and the
        50000×50000 PNG header at `probe-store` (each refused, nothing
        under `public/`); a real 50000×50000 PNG (`vips black`) given
        straight to `vips thumbnail` in the capped container (how the
        child ends, and how long it takes); a hung vips (a fake `vips` put
        first on `PATH` that answers `--version` and then sleeps: 503 at
        30 s, the child gone from `ps`, the next request served); vips
        absent (the runtime target without `libvips-tools`: the boot
        refusal's text and exit status);
     6. a failing build's cost: the time a truncated 24 MP original takes
        to fail.
   - **Decision rules.** N stays 2 if the four raw concurrent builds end
     with `oom_kill 0`; if not, N becomes 1 and ADR 0084 says so. Lazy is
     confirmed if the first-view p50 is at or under 2 s; otherwise ADR
     Coverage's amendment applies. A negative cache is filed as a
     `kind:gap` issue only if a failing 24 MP build takes over 1 s (a
     client could then hold both build slots by repeating one URL);
     otherwise ADR 0084 records "none needed" with the number.
   *Verify:* `transcript.txt` is the probe's unedited output; every line of
   the issue's acceptance list maps to a transcript section in `README.md`.

8. **Linux test run.** In a `swift:6.2-noble` image with `libvips-tools`
   added (a two-line probe-only image), as uid 1000, with the source tree,
   `HOME` and `TMPDIR` on a named volume
   (`FileManager.temporaryDirectory` follows `TMPDIR`, so every test root is
   on the volume). The source goes in as `git archive "$(git write-tree)"`
   after staging (macOS `tar` of the tree adds AppleDouble files). Run
   `vips --version`, then build the whole test tree under `timeout` (the
   Swift 6.2 existential hang, #194), then
   `swift test --filter "Variant|Vips|Attachment|ImageSniffer"`. Save the
   output as `docs/demos/m5/image-variants/linux-tests.txt`. Mongo suites
   skip there. Expect the harmless `Corrupted JSON` line (ADR 0017).
   *Verify:* no real-vips test is reported skipped in that file.

9. **Record.** ADR 0084, the index line, the three pointer notes in ADR
   0069; SKILL.md; README.md; the doc comments. Grep the repository for
   `#438` and "not built yet" and update each mention that describes the
   old branch.

10. **Ledger and gaps.** File every fault found as a `kind:gap` issue and
    add its line to `docs/issues/m5/README.md` (wave 2, under #438). Tick
    `- [ ] #438 (11-risk-image-variants-with-vips)`. Add one unticked line:
    "prose-swift: the runtime image adds `libvips-tools` and the README
    documents `brew install vips` (#438's finding; carried by #450)".

11. **Gate.** `bin/check` through the gate script with the #438 Mongo URL.
    The generator is not changed, so `CUMULUS_GENERATOR_BUILD=1` is not
    needed. The PR body states: the `bin/check` result; the apt packages,
    `vips --version`, image size before and after, and architecture; the
    pinned command; how `Process` is run; the timing and memory tables; the
    failure-mode table; the Rails metadata finding; which tests skipped on
    the Mac and that they ran in `linux-tests.txt`; the gap issues filed.

## Test Strategy

Swift Testing throughout. Storage is a real temporary root
(`configureTemporaryRoot(variants:)`), never a mocked filesystem. Test files
that import `Testing` write `CumulusCore.Attachment` (Swift Testing has its
own `Attachment`).

**The skip rule.** A test that runs the real `vips` carries
`.enabled("vips not found on PATH (brew install vips)") { await TestVips.isAvailable() }`,
the Mongo trait's shape. `TestVips.isAvailable()` runs `vips --version`
once through `TestSubprocess` and caches the answer.

**Which tests need vips on the Mac.** Only the suite
`VariantPipelineTests`: `proseVariantSizes`, `variantStripsExif`,
`orientationIsApplied`, `alphaSurvivesWebP`, `truncatedOriginalLeavesNoVariant`.
On this Mac (no vips today) they skip; their run of record is step 8's
container. Everything else below runs on a Mac without vips and must pass
there, including `concurrentVariantRequestsBuildOnce`, `hungVipsIsKilled`,
`failedBuildLeavesNoVariant` and `bootRefusesWithoutVips`, because they use
a fake executable.

**The fake `vips`.** A `/bin/sh` script written by the test into its temp
root. `thumbnail` receives `<in> <out>[options] <w> …`; the script strips
the bracket suffix from `$3` (`${3%%\[*}`) to get the output path. Variants:
"copy" (appends a line to a counter file, sleeps briefly, copies input to
output), "hang" (writes `$$` to a pid file, then `exec sleep 600`, so the
pid is the one the builder kills), "fail" (writes half a file to the output
path, prints to stderr, exits 1), "die" (`kill -9 $$`), "empty" (exits 0
with a zero-byte output), "env" (writes `env` to a file, then copies).
`--version` exits 0 in all of them unless the test says otherwise.

`VipsCommandTests` (no vips, no process):
- `limitArguments`, `fillArguments`: the exact arrays for one transform of
  each kind and each output type, `--height 10000000` on `limit` included.
- `saveOptionsFollowTheOutputType`: `Q=` only for WebP; the metadata option
  on all four.
- `environmentIsFixed`: exactly the keys of G4.
- `findsVipsOnPath`: first executable match wins; a directory or a
  non-executable file named `vips` is skipped; an empty `PATH` is nil.

`VariantBuilderTests` (fake vips):
- `concurrentVariantRequestsBuildOnce`: eight concurrent GETs of one
  variant URL ("copy" with a 300 ms sleep): all 200, the counter file has
  one line, one variant file on disk, no scratch file.
- `buildsAreBoundedToTheLimit`: six different variants requested at once
  with N = 2; the script records how many copies of itself run (a
  directory of marker files, counted at start); the recorded peak is 2.
  A mutant with the slot wait removed must record more than 2: run it once
  to check the test can fail.
- `hungVipsIsKilled`: "hang" with a 500 ms timeout: the response is 503
  within a few seconds; the pid in the pid file is gone
  (`kill(pid, 0)` is -1 with `ESRCH`, polled briefly); no variant and no
  scratch file; a `/uploads/…/original.…` request made while the child
  hangs answers 200 (the server keeps answering); after swapping the fake
  for "copy", the same URL answers 200 (not cached as a failure).
- `failedBuildLeavesNoVariant`, parameterised over "fail", "die", "empty"
  and an executable path that does not exist: status 500, the key
  directory holds only the original, the next request tries again (the
  counter grows).
- `childEnvironmentCarriesNoSecrets`: with a sentinel variable set in the
  test process (`setenv`, unique name), the "env" dump has the four fixed
  keys and not the sentinel.
- `aCancelledRequestDoesNotCancelTheBuild`: start a build, cancel the
  awaiting task, then a second request gets the built file.

`AttachmentServingTests`:
- `variantFallsBackToOriginalWithoutVipsInDevelopment` keeps its testing
  half with the seam set to "absent". This is a deliberate change, not a
  regression: without the seam the test would build a real variant on a
  host that has vips and fail on its `image/gif` expectation. Its
  production half (503) is deleted: outside development and testing that
  state is now refused at boot, pinned by `bootRefusesWithoutVips`.
- `unregisteredVariantIs404` is unchanged and must still pass: a spec
  outside the set never reaches the builder (assert the fake's counter
  file does not exist).

`AttachmentBootTests`:
- `bootRefusesWithoutVips`: production, a variant set registered, the seam
  "absent": boot throws `AttachmentError.vipsUnavailable`. Then four
  controls that boot: no variant set registered; the `assets` command; the
  testing environment; a fake vips whose `--version` exits 0. And two more
  refusals: `--version` exits 1; `--version` hangs past a 300 ms bound.
- `descriptions` gains the new case: it names `libvips-tools` and
  `brew install vips`.

`VariantPipelineTests` (real vips; fixtures generated by vips at test time
into the temp root, none committed):
- `proseVariantSizes`: a test-local enum with ADR 0069's nine cases. From
  one 4000×3000 JPEG, each variant URL answers 200 with the right
  `Content-Type`, and the Swift header read (`ImageSniffer`) of the bytes
  gives: card 400×300, column 768×576, retina 1536×1152, gallery 800×600,
  og 1200×900 (all WebP); avatar96 96×96 and avatar128 128×128 (WebP);
  related 400×225 (JPEG); digest 1072×804 (JPEG). Further rows: a 300×200
  source gives a 300×200 "768" variant (no upscaling); a **3000×4000
  portrait** gives column 768×1024 (the `--height` trap); `.digest` of a
  WebP original is a PNG; `.related` of a GIF original is a GIF.
- `variantStripsExif`: the `TestImages` EXIF block (GPS IFD and a marker
  string) spliced into a vips-made JPEG. Control: the stored original
  contains `Exif` and the marker. The WebP and the JPEG variants contain
  neither.
- `orientationIsApplied`: a 40×20 JPEG with orientation 6 gives a 20×40
  variant.
- `alphaSurvivesWebP`: a PNG with alpha gives a WebP whose header says
  alpha (`VP8X` alpha flag or `VP8L`); if `ImageSniffer` does not expose
  that, read the flag byte in the test.
- `truncatedOriginalLeavesNoVariant`: an original cut at half length,
  placed by writing the file under the key directory (the header still
  sniffs): 500, nothing but the original on disk.

Existing tests that must stay green untouched: `pixelBombRefusedBeforeVips`,
`svgRefusedAsImage`, the "SVG, PDF, HEIC and an empty file are refused" case
in `ImageSnifferTests` (they are the "refused before vips sees them" proof),
and the CumulusData and CumulusQueue attachment suites.

No golden changes: the template compiler is not touched. No generator
changes. No Mongo is needed by any new test.

**The container proof** is steps 1, 7 and 8, with the transcript committed.
It is not part of `bin/check` (it needs Docker, two image builds and tens
of minutes), as the M2 and M3 probes are not.

## Non-Goals

- **A warm-up job, eager variants, or any CumulusQueue use.** Lazy ships
  here whatever the numbers say; a miss on the 2 s threshold is an
  amendment and a new issue.
- **A negative cache for failed builds,** unless step 7's rule fires, and
  then as a filed gap, not in this PR.
- **A public setting** for the vips path, N, the timeout or the quality
  defaults; a public "is vips available" test helper for apps. If #450's
  tests need one, that is a gap issue then.
- **Linking libvips, a Swift libvips package, ImageMagick, or any new
  package dependency.** `Package.swift` changes one test target's
  dependency list only.
- **Editing ADR 0069 or 0082** beyond the three dated pointer notes.
- **Changing prose-swift** (its Dockerfile, README, `ImageVariant` enum,
  `DigestMailer`). #450 carries it; this PR adds the ledger line.
- **Changing `Sources/cumulus/AppTemplate/Dockerfile`** or any generator.
- **Matching Rails' pixels.** No sharpening pass, no attempt at identical
  bytes or file sizes. The divergence is recorded in ADR 0084.
- **Animated variants,** HEIC or AVIF support, stripping metadata from
  originals (ADR 0069 decision 8's recorded gap), re-checking pixel counts
  in the builder, video or PDF previews, a CDN.
- **Killing in-flight children at application shutdown,** an orphan or
  scratch-file sweeper, single-flight across processes (one server runs;
  a second is fenced out).
- **Moving `runToCompletion`** out of the CLI or `Tailwind.swift` into a
  shared helper. `ChildCommand` is new and internal to CumulusCore.
- **A `Retry-After` header** on the 503, or a bound on how long a request
  waits for a build slot.
- **Measuring amd64.** The probe records the architecture it ran on
  (arm64 on this machine); emulated amd64 timings would mean nothing.

## Risks

- **The image grows a lot.** `libvips42t64` depends on ImageMagick, poppler,
  librsvg, OpenSlide and about forty other libraries (package index, read).
  The size delta may be several hundred megabytes. It is recorded, not
  fixed; a slimmer route (a custom libvips build) would be its own issue.
- **Those same libraries are attack surface.** The defence is layered: the
  sniffer admits four raster types, `VIPS_BLOCK_UNTRUSTED=1`, a child with
  no secrets in its environment, a timeout, and the container's memory cap.
  Step 1 records what the env variable actually blocks on 8.15.1.
- **`Process` under strict concurrency and on Linux.** The repo has three
  recorded Linux faults here (first-wait hang, inherited signal
  dispositions, full-pipe deadlock). The plan uses only the shape
  `TestSubprocess` already proves on both platforms; the static-stdlib
  binary on `ubuntu:noble` is proven only by step 7.
- **pid reuse in the timeout kill.** Between the child being reaped and the
  termination handler taking the lock there is a window of microseconds in
  which `kill(pid, SIGKILL)` could name a recycled pid. Say so in a comment;
  it is the price of not sharing a non-`Sendable` `Process` with the timer.
- **The boot check blocks a thread** for the length of `vips --version`
  (milliseconds, 5 s at worst). `didBoot` is sync by design here. Tests
  that boot outside development and testing pay it only with a fake.
- **A request can wait a long time for a slot** after a bulk upload (N = 2,
  each build up to 30 s). The build continues if the client gives up, so a
  retry is served from disk.
- **A stored original that never builds** (truncated but with a valid
  header) costs one child per request, forever. Step 7 measures it.
- **Colour.** Stripping metadata drops an embedded ICC profile; an iPhone's
  Display P3 photo may look duller. The probe's P3 row decides
  `--export-profile srgb`. CMYK and 16-bit rows may need a gap issue.
- **Swift 6.2 differs from 6.4** (array-literal typing found by #436; the
  long `+` chain in `TestImages.swift`; the existential hang #194). Only
  step 8 catches these: CI is off.
- **The shared machine.** Disk reached 100% and Docker went read-only on
  2026-12-16; the Docker VM has 7.75 GiB for every session. A 24 MP probe
  plus an image build is heavy: use the gate script, check `docker stats`
  first, and clean up by name.
- **Timing through Docker Desktop's port proxy** adds a little to each
  request. The raw in-container rows are the reference; the host-driven
  rows are the end-to-end check.
- **A dev machine with vips but a stale `PATH`** (an app started from
  Xcode does not see `/opt/homebrew/bin`) falls back to originals with one
  log line. Documented, not fixed.

## Complexity Assessment

high — the label is right. It combines an actor with single-flight and
admission, a child process that must be awaited, timed out and killed
without blocking under strict concurrency on two platforms, a decoder of
hostile input, a boot refusal that changes existing tests, and a measured
container probe whose results can amend an accepted ADR. The Swift is
perhaps 400 lines; the proof is most of the work.
