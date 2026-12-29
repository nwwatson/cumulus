# 0084 — Variant builder spellings and the libvips probe's results: the pinned `vips thumbnail` command, the child's environment, `vipsUnavailable`, and lazy confirmed

**Status:** accepted · 2026-12-16 · extends 0069 decisions 1, 6, 8 and 11,
and 0082 decision 12

Issue #438 (draft 11). ADR 0069 decides that variants are built lazily by
the `vips` command-line tool run as a child process, and hands several
spellings and numbers to this draft ("draft 11 pins the exact spelling",
"draft 11 sets it from the memory numbers", "draft 11 records whether that
needs a negative cache", "Draft 11's numbers can amend this"). The plan
(`docs/plans/issue-438.md`, "ADR Coverage", gaps G1-G9) proposed one answer
for each; the owner accepted all nine at the plan gate on 2026-12-16. The
probe that pinned the command and measured the numbers is
`docs/demos/m5/image-variants/` (`probe`, its unedited output
`transcript.txt`, the container test run `linux-tests.txt`, and
`README.md`, which reads them). **Everything was measured on arm64**
(Docker Desktop on an Apple-silicon Mac, `linux/arm64` images); amd64 was
not measured, since emulated timings would mean nothing.

None of this changes 0069's design. Only G1 adds app-developer-facing
surface. Every other answer is internal behaviour an app developer can
observe.

## Decisions

### G1. The boot refusal's error

One new case on the public `AttachmentError`, beside `rootNotWritable` and
`uploadRouteWithoutStorage` (0082 decision 6):

```swift
case vipsUnavailable(reason: String, environment: String)
```

Thrown at boot, outside development and testing, when a variant set is
registered and `vips --version` does not run: none on `PATH`, a non-zero
exit, or no answer within 5 s. Its description names the fix: install
`libvips-tools` in the runtime image (`brew install vips` on macOS), or
register no variant set.

### G2. No public knob for the limits

Constants, no public API (no Prose need): at most **2** children at once
(confirmed by the memory numbers below), a **30 s** timeout per child, 5 s
for `vips --version`. A `package` seam,
`app.cumulus.attachments.useVariantBuilder(_:)` taking
`VariantBuilderSettings` (executable, timeout, concurrency, version
timeout), exists for the framework's own tests only.

### G3. The command, pinned by the probe on libvips 8.15.1

```
vips thumbnail <in> <out>[<save>] <w> --height 10000000 --size down --fail-on truncated --export-profile srgb --vips-cache-max=0   # limit
vips thumbnail <in> <out>[<save>] <w> --height <h> --crop centre    --fail-on truncated --export-profile srgb --vips-cache-max=0   # fill
```

`<save>` is `Q=<quality>,keep=none` for `.webp(quality:)` and `keep=none`
otherwise; the output's extension picks the saver. Each flag is kept
because a probe row showed it does what it says (transcript sections R2-R9):

| Flag | Without it (measured) | With it |
|---|---|---|
| `--height 10000000` | a 3000×4000 portrait at width 768 is 576×768 (`--height` defaults to the width) | 768×1024. Rails' `resize_to_limit [w, nil]` passes `Vips::MAX_COORD`, the same 10,000,000 |
| `--size down` | `limit` would upscale a 300-wide original | a 300×225 original's "768" variant is 300×225 |
| `--fail-on truncated` | a JPEG cut in half exits **0** with a variant (grey lower half) | exit 1; the least strict level that fails (`none` passes; `truncated`, `error` and `warning` all fail). vips still leaves a zero-byte output, which the builder removes |
| `keep=none` | GPS and EXIF are copied into WebP, JPEG and PNG variants (5 GPS lines, the marker string) | none in any of the four outputs. `strip` does the same on 8.15.1 but is the deprecated, undocumented alias; `keep` is the spelling 8.15's `webpsave` help lists |
| `--export-profile srgb` | a Display P3 red (232,51,34 with its profile) comes out as 233,51,35 with the profile dropped by `keep=none`, so it is shown duller | converted to sRGB first: 251,3,2 |
| `--vips-cache-max=0` | — | accepted (and accepted at the end of the line, after the operation's arguments) |

`fill` passes no `--size`: like Rails' `resize_to_fill`, it scales a
smaller original up. An animated GIF gives a single-frame variant, its
first frame, in WebP and in GIF (`gifsave` exists), as Active Storage's
`loader(page: 0)` does. `--height 10000000` corrects the command printed in
0069 decision 1. It is not a new behaviour: it is what "no upscaling,
matching `resize_to_limit`" needs for a portrait.

### G4. The child's environment is not inherited

The child decodes hostile input, and the server's environment holds
`SECRET_KEY_BASE`, `MONGO_URL` and API keys. The child gets exactly
`VIPS_CONCURRENCY=1`, `VIPS_BLOCK_UNTRUSTED=1`, `TMPDIR=<root>tmp/` and
`LANG=C`, plus `--vips-cache-max=0` on the command line. With
`VIPS_BLOCK_UNTRUSTED=1`, vips refuses SVG and PDF ("not a known file
format") that it renders without it (R7); ImageMagick, PDF, SVG, JPEG 2000
and JPEG XL are the loaders 8.15.1 marks untrusted. The sniffer refuses all
of them before vips, so this is the second line of defence.

### G5. What a request gets

| Outcome | Response | Log |
|---|---|---|
| built | 200, the variant, the normal cache policy | — |
| the child ran past 30 s (killed with `SIGKILL`) | 503 | `error`: key, spec, "ran past 30 seconds and was killed" |
| non-zero exit, killed by a signal, vips gone, empty output, a failed rename | the 500 page (the typed `VariantBuildError` is thrown) | `error`: key, spec, the first 4 KiB of stderr |
| the original not on disk | 404, as before | — |

Nothing is left at the variant's path in any failure case, and the next
request tries again. 0082 decision 12's "503 elsewhere" arm is gone with
the branch it described.

*Amended 2026-12-16 (#535): two more 503 rows, and a timed-out variant is
not tried again at once; see the amendment at the end.*

*Amended 2026-12-17 (#536): a variant is served only with its original, and
a build whose original was removed is a 404; see the amendment at the end.*

### G6. No negative cache

The rule was to file a gap if a failing 24 MP build takes over 1 s (a
client repeating one URL could otherwise hold both build slots). A
truncated 24 MP original fails in 0.063 s p50 (0.078 s max) through the
app (A6), so **none is needed**.

*Amended 2026-12-16 (#535): a child that runs to the 30 s kill is the failure
this section did not measure; it is remembered for 10 minutes. See the
amendment at the end.*

### G7. Scratch files

`<spec>.<16 hex>.tmp.<ext>` (the output, the extension picking vips' saver)
and `<spec>.<16 hex>.tmp.log` (stderr) in the key's own directory. The
strict URL parse refuses both names (four dot-separated pieces), and
`purge` removes them with the directory.

*Amended 2026-12-17 (#536): scratch files are under `tmp/variants/`, swept at
`serve` boot; see the amendment at the end.*

### G8. Where vips is found

The first regular, executable file named `vips` in the absolute directories
of the server's `PATH`. There is no public setting for the path. In
development and testing it is looked up once per application, at the first
variant request; elsewhere boot checks it. An app started from Xcode may
not see `/opt/homebrew/bin` and serves originals, with one log line.

### G9. The boot check's exemptions

It runs outside development and testing when a variant set is registered,
and not for `App assets build` (the image's build stage has no vips by
design). Every other command needs vips, as every other command needs the
volume (0082 decision 11).

## How the child runs

*Replaced for the spawn and the wait by the 2026-12-24 amendment (#562):
`posix_spawn` and `waitid`, not Foundation's `Process`.*

Foundation's `Process`, created inside a checked continuation that its
`terminationHandler` resumes (the shape `TestSubprocess` proves on both
platforms), never `waitUntilExit()`. stdout goes to `/dev/null`, stderr to
the scratch log file, not a pipe. The timeout is a
`DispatchQueue.global().asyncAfter` item holding only the child's pid. A
`Mutex` shared with the handler makes "exited" and "timed out" exclusive,
and the timer sends `SIGKILL`. The builder is an actor: an in-flight table
keyed by the destination path (inserted before the first suspension, so a
second request joins instead of starting a second build) and a FIFO of slot
waiters. Each build is an unstructured task, so a request that goes away
does not cancel a build others wait on. The boot check alone blocks its
thread, on a semaphore bounded at 5 s. A1 shows the `--static-swift-stdlib`
binary on `ubuntu:noble` running it as uid 1000. A4 and A5c show `/ping`
answering while builds run and while a child hangs.

## The probe's results (arm64)

**The image** (R0, A0). `libvips-tools` from noble's archive,
`--no-install-recommends`: **vips-8.15.1**, **107 packages** added
(ImageMagick 6's core, poppler, librsvg, libheif, OpenEXR, OpenSlide,
python3 and others: the list is in the transcript). Measured image sizes:

| Image | Without `libvips-tools` | With it | Delta |
|---|---|---|---|
| prose-swift's runtime base (`ubuntu:noble` + `ca-certificates tzdata`) | 147.7 MB | 387.8 MB | +240.2 MB |
| the probe app (that base + the 203 MB static binary) | 415.5 MB | 655.7 MB | +240.2 MB |

The size is recorded and not reduced. A slimmer route (a custom libvips
build) would be its own issue.

**WebP** (R1, R2, A2). `webpsave` and `gifsave` exist. Every WebP variant
decodes, `vipsheader` reads its size, and it is served as `image/webp`.
0069's fallback (`.original` for every WebP variant) is not needed.

**Every Prose transform** from one 4000×3000 JPEG (A2, and
`proseVariantSizes` in `linux-tests.txt`): card 400×300, column 768×576,
retina 1536×1152, gallery 800×600 and og 1200×900 (WebP), avatar96 96×96
and avatar128 128×128 (WebP), related 400×225 and digest 1072×804 (JPEG).
`limit` never upscales: a 300×225 original's "768" is 300×225. A portrait
is bounded by its width: 768×1024.

**Inputs** (R8, and the real-vips tests):

| Input | Result |
|---|---|
| EXIF orientation 6 (40×20) | upright, 20×40 |
| PNG with alpha → WebP | 4 bands, the `VP8X` alpha flag set |
| animated GIF (3 frames) | one frame, to WebP and to GIF |
| WebP | to WebP; to PNG for `.mailSafe` |
| CMYK JPEG | converted to sRGB, 3 bands, WebP and JPEG |
| 16-bit PNG | 8-bit WebP and PNG |
| Display P3 JPEG | converted to sRGB by `--export-profile srgb` (G3) |
| HEIC (made by macOS `sips`) | vips reads the header, then fails: "Unsupported codec" (noble's libheif has no HEVC decoder without recommends). The app refuses HEIC at upload, so nothing changes |

**Metadata** (R9, `variantStripsExif`). With `keep=none` no GPS, EXIF or
marker survives in WebP, JPEG, PNG or GIF variants. **A Rails variant keeps
them.** Rails was not run; this is read from the gems prose-rails'
`Gemfile.lock` pins (R13): image_processing 2.1.0's `save_image` passes only
`Q` from `saver: { quality: 80 }` and nothing that strips, and Active
Storage 8.1.3.1's transformer adds nothing. R9's no-option rows show that
vips then copies the GPS block into the variant. This is a deliberate
divergence (0069 decision 8). Rails' image_processing 2.x does not sharpen
by default (`sharpen: nil`), and neither does Cumulus.

**Timing** (R10 raw, inside the container with the app's environment and
flags; A3 end to end over HTTP from the host through Docker Desktop's port
proxy; 20 cold builds per row; seconds):

| Row | 12 MP p50 / max | 24 MP p50 / max |
|---|---|---|
| raw 400 | 0.050 / 0.050 | 0.080 / 0.090 |
| raw 768 | 0.100 / 0.110 | 0.120 / 0.130 |
| raw 1536 | 0.300 / 0.300 | 0.320 / 0.320 |
| raw 1200 (OG) | 0.210 / 0.220 | 0.200 / 0.210 |
| raw upload set (400+768+1536+1200) | 0.660 / 0.670 | 0.720 / 0.740 |
| raw first-view set (768 then 1200) | 0.310 / 0.320 | 0.320 / 0.340 |
| app 400 | 0.060 / 0.078 | 0.086 / 0.110 |
| app 768 | 0.108 / 0.244 | 0.130 / 0.135 |
| app 1536 | 0.306 / 0.791 | 0.328 / 0.334 |
| app 1200 (OG) | 0.223 / 0.285 | 0.209 / 0.223 |
| app upload set, in sequence | 0.698 / 1.263 | 0.756 / 0.779 |
| **app first-view set** | 0.325 / 0.375 | **0.341 / 0.376** |

"12 MP" is a 4000×3000 JPEG and "24 MP" a 6000×4000 one, both made by the
probe (noise, quality 90). The 12 MP app maxima (0.79 s, 1.26 s) are single
outliers on a shared host. No 24 MP row has one, and every app p50 is within
0.04 s of the raw figure.

**Memory** (R10, R11, A4). Peak RSS of one `vips thumbnail` (p50 over 20
runs, KB ÷ 1000): 12 MP 37 MB (400), 43 MB (768), 55 MB (1200), 58 MB
(1536); 24 MP 42 MB, 52 MB, 53 MB and 72 MB (max 74 MB). Four concurrent
raw 24 MP builds in a fresh 512 MB container (R11): `memory.peak` 108 MB,
`oom_kill 0`. Eight concurrent cold 1536 requests (eight copies of the 24 MP
original) against the app in a fresh 512 MB container (A4): all eight
answered 200. The builder ran them two at a time (answers at 0.36, 0.69,
1.03 and 1.36 s). `memory.peak` was 127 MB for the server and its children
together, page cache of the originals included, with `oom_kill 0`. `/ping`
answered all 13 probes within 19 ms. `VIPS_CONCURRENCY=1` and
`--vips-cache-max=0` were set for every number here.

**Failure modes** (A5, and the fake-vips tests on both platforms):

| Failure | What happened |
|---|---|
| truncated JPEG original (a stored 24 MP file cut in half on disk) | three requests, three 500s (0.06-0.08 s each); an `error` line with vips' stderr joined into one line; the key directory holds only `original.jpg` |
| a text file named `.jpg`, an SVG, a PDF, a real 50000×50000 PNG at store | all four refused by the sniffer before vips ("must be a JPEG, PNG, GIF or WebP image"; "too many pixels (the limit is 40 megapixels)"); no key directory made |
| 50000×50000 PNG given straight to `vips thumbnail` (R12) | vips **built it**: 768×768 in 2.0 s, peak RSS 126 MB, no OOM. libvips streams a PNG, so the "bomb" is not a memory bomb for it; the sniffer's 40 MP refusal is still what keeps it from the builder |
| hung vips (a fake first on `PATH` that answers `--version`, then sleeps) | 503 after 30.02 s; an `error` line ("ran past 30.0 seconds and was killed"). The sleeping child was there 5 s in and gone afterwards (killed, not orphaned). Only `original.jpg` was left. `/ping` answered all 273 probes within 11 ms meanwhile. With vips restored, the next request built the variant (200) |
| vips absent (`runtime-novips`, production) | `serve` refused to boot: exit 1 with the `vipsUnavailable` text ("no executable named vips was found on PATH … Install libvips-tools …"). The text is logged twice, because Vapor's `execute()` reports it and the generated `Entrypoint` reports it again (filed as #529) |

## Verdicts

- **Lazy is confirmed** (0069 decision 6 unchanged). The 24 MP first-view
  set (768 then 1200) is 0.32 s p50 raw and 0.341 s p50 (0.376 s max)
  through the app, against the 2 s threshold. No warm-up job is needed.
- **N stays 2.** Four concurrent raw 24 MP builds end with `oom_kill 0`
  in 512 MB, and eight queued requests through the app peak at 127 MB.
- **WebP stays.** No fallback.
- **No negative cache** (G6).

## Rails analogue and the divergence

Active Storage's lazy `variant(...).processed` with image_processing's vips
backend: the same libvips operation (`thumbnail`), the same `resize_to_limit`
and `resize_to_fill` geometry, the same first page of an animated GIF, no
sharpening. It diverges in four ways: the child is a separate process with
its own environment, timeout and kill, not ruby-vips in the server; variants
drop metadata and convert to sRGB; a truncated original fails instead of
giving a grey variant; and the sizes are one registered enum.

## Consequences

- An app that registers a variant set needs `libvips-tools` in its runtime
  image (+240 MB on `ubuntu:noble`) or it does not boot outside development
  and testing. prose-swift's Dockerfile and README change with #450
  (ledgered).
- `cumulus new`'s Dockerfile is unchanged: a generated app registers no
  variants.
- 0069 carries two dated pointer notes to this record: one on decision 1's
  command bullet (its "unverified" metadata option and the printed command,
  which share the bullet) and one on decision 6's "Draft 11's numbers can
  amend this". Nothing else in 0069 or 0082 is edited.

## Amendment, 2026-12-16 (#535): the slot wait has a deadline, and a timeout is remembered

Found reviewing #532. G6 measured the failure that is cheap (a truncated
original fails in 0.063 s) and not the one that is not: a child that runs to
the 30 s kill holds a build slot for 30 s, and the next request for the same
variant started it again, so two such variants held both slots for as long
as anyone asked. And the slot queue had no deadline: a request behind hung
builds waited about 15 s per build ahead of it, without bound. The design of
0069 (lazy, a CLI child, bounded, coalesced, 503 on timeout) is unchanged.

- **Slot-wait deadline: 10 s**, counted from the moment a build joins the
  queue. Past it the build leaves the queue, holds no slot, and every
  request waiting on it gets a 503 (`VariantBuildError.slotWaitTimedOut`).
  The deadline is on the queued build, not on each request, so no build is
  ever left in the queue or holding a slot after its requests have given up.
  A request's total wait is at most 10 s + 30 s = 40 s, under the 60 s many
  proxies allow. 10 s because the slowest measured healthy build is 0.33 s
  p50 (24 MP at 1536), so about 60 healthy builds drain two at a time in 10
  s. A slot-wait failure says nothing about the variant and is not
  remembered.
- **Timeout memory: 10 minutes per variant** (original key + spec + output
  type), from the moment the child was killed. Until then a request for it
  gets a 503 at once and no child is started
  (`VariantBuildError.timedOutRecently`). A file on disk always wins. In
  memory, per process, lost at restart (which is also how an operator clears
  it). At most **64** entries: expired entries are dropped whenever one is
  recorded, and if 64 live entries remain the one that expires soonest is
  dropped. With the standard numbers at most 2 x (600 / 30) = 40 entries can
  be live, so the cap is a backstop. 10 minutes because a variant that
  always times out then costs one slot 30 s in every 630 s (under 5 %), and
  a transient overload clears itself without a restart.
- **Only child timeouts are remembered.** Not the other failures: the
  measured one takes 0.063 s, and `spawnFailed` and `storeFailed` are host
  faults that must clear the moment the host is fixed. Not covered, and not
  measured: a failure that takes seconds but not 30 (a corrupt large PNG
  that fails late). G6's own rule, a failing build over 1 s, is the trigger
  for a follow-up that stores the error with the entry.
- **G5's table gains two rows:** "waited 10 s for a build slot" is a 503 with
  a `warning` log; "timed out within the last 10 minutes" is a 503 with no
  child started and a `debug` log (the `error` line was written when it
  timed out).
- **G2 addendum:** the three numbers are constants, with no public setting;
  the `package` settings seam the tests use gains `slotWait`,
  `retryAfterTimeout` and `rememberedTimeouts`.
- **Residual:** the memory is per variant. An original whose every variant
  times out can still cost 9 x 30 s = 270 slot-seconds per 10 minutes if all
  nine of Prose's variants are requested, and can hold both slots for up to
  135 s at a stretch; builds queued then get a 503 after 10 s and succeed on
  a later request. Bounded, not zero. If it is ever seen, remember the
  original after two of its variants time out.
- **Not measured:** nothing was run against real vips for this amendment.
  The behaviour is the builder's own and is proven with the fake vips, on
  macOS and in `swift:6.2-noble`.

## Amendment, 2026-12-17 (#536): a variant needs its original, and scratch files leave the key directory

Found reviewing #532. A `purge` and the first build of a variant could
interleave so that the key's directory held a variant and no original, and
the middleware served it: a deleted image stayed public. Three things let it
happen: the middleware served a variant without asking for its original; the
builder made its scratch and log files in the directory the purge was
emptying, so the purge's `rmdir` could fail and leave the directory for the
rename to land in; and neither side looked again after it wrote. The design
of 0069 (lazy, a CLI child, bounded, coalesced) is unchanged.

- **The serving guarantee: a variant is served only with its original.**
  The middleware finds the key's original (any of the four types) before it
  serves a variant on disk, registered or not; none is a 404. `purge`
  unlinks the original first. So from the moment a purge has unlinked the
  original, no request that starts afterwards gets the original or any
  variant, whatever is still on disk, whichever process built or purged, and
  whatever a crash left. A variant hit costs up to four more `stat` calls
  (not measured; they precede a file stream). A request already past its
  `stat` when the purge lands can still be answered with the file, or fail
  with a 500 when Vapor's own `stat` or open finds the file gone; that is
  true of the original too, and #558 tracks it.

  *Amended 2026-12-17 (#558): the middleware opens a served file once and
  streams from that descriptor, so the 500 is gone; see the amendment at the
  end.*
- **The disk guarantee: write, then look.** The purge unlinks every type's
  original (not only the stored `contentType`'s: a rebuilt `Attachment` may
  carry a wrong one), then lists the directory and unlinks what it lists
  (`ENOENT` is nothing), then `rmdir`s it, with one more pass on
  `ENOTEMPTY`. The builder renames the variant in, then looks for the
  original, and if it is gone unlinks the variant and `rmdir`s the
  directory. Each side writes before it reads, so one sees the other: if the
  purge's unlink came before the builder's look, the builder takes the
  variant out; otherwise the unlink came after the look, so after the rename,
  and the purge's listing, later still, holds the variant and removes it. A
  check before the rename alone would leave a window between check and
  rename; here the look that decides is after the rename. There is no lock,
  and it holds across processes (a job purging while the server builds),
  because it relies only on the order of system calls within each side. The
  builder also looks before it starts a child (a key purged while its build
  waited for a slot starts none), but that is only an optimisation.
- **G5 gains a row:** "the original was removed before or during the build"
  is a 404 with a `debug` log (`VariantBuildError.originalRemoved`). It
  replaces whatever the child's outcome was, a timeout included, so a purged
  key is never remembered in the timeout memory.
- **G7: scratch and log are `tmp/variants/<key>.<spec>.<16 hex>.<ext>` and
  `….log`.** `tmp/` is on the root's filesystem by 0069 decision 2 (a stored
  upload is a `rename` from `tmp/uploads/`), and it is already the child's
  `TMPDIR`. Nothing appears in a key's directory during a build but the
  finished variant, by one `rename`; a purged key's directory is gone, and
  `rename(2)` never makes a parent, so that rename fails with `ENOENT`. The
  builder makes `tmp/variants/` itself on every build (development and
  testing run no boot check). **Swept at `serve` boot**, beside the upload
  spool and under the same rule (0082 decision 11: Vapor boots before it
  dispatches a command, so only `serve` sweeps). It cannot meet a build of
  its own process: `didBoot` runs before the first request, and builds start
  only from requests. Not the key directory: a build would keep creating
  files where a purge empties. Not a sweep at the next build: a file from a
  killed build is seconds old when the restarted server is asked again, so an
  age test keeps it, and without one a build must track live tokens and can
  still delete another process's file; and a variant nobody asks for again
  would keep its scratch for the life of the attachment. Not a walk of the
  key directories at boot: one `readdir` per attachment, every boot. The
  sweep walks one flat directory as big as the number of builds a crash cut
  short.
- **Residuals.** A child for a purged key is not killed: it runs to its end
  or its 30 s kill and holds one slot meanwhile (bounded). Two `serve`
  processes on one root: a second server's boot sweep can delete the first
  one's live scratch file; that build fails once (`emptyOutput`, the 500
  page) and the next request rebuilds, as the spool sweep already behaves.
  *(Closed 2026-12-28: the sweep now leaves files younger than an hour, see
  0082 decision 11.)*
  The serving guarantee is not affected. `*.tmp.*` files that a build killed
  under the code before this amendment left in a key directory are not
  swept: that code merged on 2026-12-16 with no app deployed on it, such a
  file is never served (the URL parse refuses it), and `purge` removes it
  with the directory. `<root>tmp/` on a separate mount fails the variant's
  rename with `EXDEV` (`storeFailed` in the log), but 0069 decision 2
  already requires one filesystem for uploads, so every `store` would fail
  first.
- **Not measured:** nothing was run against real vips for this amendment.
  The behaviour is the builder's own and is proven with the fake vips, on
  macOS and in `swift:6.2-noble`.

## Amendment, 2026-12-17 (#558): a served file is opened once

Found reviewing #536. The serving guarantee above left one residual: a
request already past the middleware's `stat` when a purge lands. The
middleware handed the *path* to Vapor's `request.fileio.asyncStreamFile(at:)`
(Vapor 4.122.1, `Utilities/FileIO.swift:485-590`), which did two more things
by path. It `stat`ed the file again and, finding nothing, threw a bare
`Abort(.internalServerError)`: the 500 page and a log line (window W1). Then,
inside the body closure, which runs only once the 200 head with its
`Content-Length` has gone out, it opened the file by name; a failure there
cut the body partway (window W2, the longer one). A purge from any process
could land in either.

- **The fix: open once, stream from that descriptor.** `OpenedFile`
  (internal to CumulusCore) `open(2)`s the file with `O_RDONLY | O_CLOEXEC |
  O_NONBLOCK`, `fstat(2)`s the descriptor, builds the headers from that
  `fstat`, and streams the body with `pread(2)` in 128 KiB chunks on the
  application's blocking thread pool (`threadPool.runIfActive`), as Vapor
  read before. Its `deinit` closes the descriptor and nothing else does, so
  a response dropped in any way (a `HEAD`, a response an outer middleware
  replaces, a client gone before the write) closes it. `O_CLOEXEC` keeps it
  out of a `vips` child spawned meanwhile (#531); `O_NONBLOCK` does nothing
  for a regular file and keeps the open from hanging on a FIFO, which the
  old `stat`-first check refused.
- **Two outcomes, no third.** A file removed before the open is a 404 with
  nothing logged (`ENOENT` or `ENOTDIR`; a directory or other non-regular
  file is a 404 too). A file removed after the open is sent whole with a
  200: the descriptor still names the inode. Every path that requires its
  file (an original, the development fallback's original, a variant just
  built) answers through one function that returns the 404 itself; a
  variant already on disk is opened once in place of its old `stat`. The
  serving guarantee is unchanged: the original is still looked for before
  any variant, and a purge between that look and the variant's open gives a
  404 or the whole variant, never a 500. Any other open failure (`EMFILE`,
  `EACCES`, …) is now a logged 500. Before, a `stat` failure was a silent
  404, and `EMFILE` or `EACCES` at Vapor's open cut a body already
  started.
- **Refused: mapping Vapor's error to a 404.** It could cover W1 (catch,
  look again, answer 404) but never W2, where the status line is already
  sent, and it would rest on a bare 500 `Abort` that Vapor throws for a
  missing file and documents nowhere. Vapor offers no way to stream a
  descriptor the caller holds (`FileIO.init` is internal; every streaming
  call takes a path), so CumulusCore builds the response itself.
- **Refused: NIO's file handles.** `_NIOFileSystem`'s handle (what Vapor
  uses) traps with `fatalError` in `deinit` when dropped unclosed, which
  every `HEAD` would do (Vapor's `HTTPServerResponseEncoder` skips the
  body), and it is an underscored module of a package we do not declare.
  `NIOFileHandle`
  traps the same way and its descriptor initialisers are deprecated
  (warnings are errors here). Plain POSIX cannot trap.
- **Unchanged:** the ETag (`"<mtime seconds>-<size>"`, Vapor's format byte
  for byte, so caches from before the deploy still revalidate),
  `Last-Modified`, the `If-None-Match` 304 with its `Content-Length`, and
  the headers of 0069 decision 7.
- **Changed: `Range` is not honoured on `/uploads/`.** A ranged request gets
  the whole image with a 200 (RFC 9110 lets a server ignore `Range`); Vapor
  answered one byte range with 206 and a malformed one with 400, but never
  advertised ranges there (no `Accept-Ranges`), and no ADR or test asked for
  them. A test pins the 200.
- **Not changed: `req.attachments.download(_:)`.** Private files have the
  same check-then-stream shape and the same race with `purge`, and they keep
  Vapor's `asyncStreamFile` (and its `Range`, which a large export needs).
  Follow-up: #580, "Gap: a private download racing a purge answers
  500".

  *Amended 2026-12-24 (#580): `download` streams from an opened file too,
  with the byte ranges ADR 0092 decision 4 gave `OpenedFile`.*
- **No lock, no cache, no in-flight table** between serving and purging.
  The open is the existence check.
- **Not measured:** no timing was taken. The read path is the same chunk
  size on the same thread pool as Vapor's. The race is proven
  deterministically with no production seam: a test middleware unlinks the
  file after the response exists and before its body is read (W2), and a
  fake `vips --version` unlinks the original inside the development
  fallback's availability check (between a look and an open). Both failed
  before the fix (a broken body; a 500 with an `Abort.500` log line).

## Amendment, 2026-12-24 (#562): the builder spawns with `posix_spawn`, not `Process`

- **The fault is Foundation's.** On Linux `Process.run()` lists
  `/proc/self/fd` to close every descriptor in the child
  (`findMaximumOpenFromProcSelfFD`) and copies all 256 declared bytes of each
  entry's `d_name`. The entries are shorter than that, so near the end of
  `readdir`'s 32 KiB buffer the copy reads past it. 32 KiB holds about 1,365
  entries of 24 bytes: a process with about 1,350 open descriptors reaches the
  end, and it dies with `SIGSEGV` when the next page is not mapped.
- **It is a production fault, not a test one.** Every open connection is a
  descriptor. A busy server that builds a variant could lose the whole
  process, not one request.
- **Upstream.** Fixed by
  [swift-corelibs-foundation#5472](https://github.com/swiftlang/swift-corelibs-foundation/pull/5472)
  (merged 2026-05-19). On 2026-12-24 the fix is on `main` and
  `release/6.5.x`, and not on `release/6.4.x`; 6.3.3 and 6.4.4 do not have it.
- **Reproduced** in `swift:6.4-noble` (6.4.4) and `swift:6.2-noble` with a
  small program: 1,400 open descriptors and 16 threads spawning `/bin/true`
  through `Process`. With glibc's `M_MMAP_THRESHOLD` at 32768, which only
  makes the page after the buffer likelier to be unmapped, it crashed in
  every run, at the frame of the original report. With 200 descriptors and
  the same setting it did not crash.
- **Decision.** `ChildCommand` calls `posix_spawn` itself. The C library
  closes the descriptors in the child (`posix_spawn_file_actions_addclosefrom_np`,
  glibc 2.34 or later; `POSIX_SPAWN_CLOEXEC_DEFAULT` on macOS), so nothing
  lists them. The child still gets a process group of its own. One thread per
  child waits for it with `waitid(WNOWAIT)`, marks it exited, and only then
  reaps it, so the timeout can no longer signal a reused pid.
- **Cost.** glibc before 2.34 (Amazon Linux 2, Debian 11) cannot build
  CumulusCore. The generated image is `noble`, glibc 2.39. musl has no such
  action, so there a child keeps any descriptor opened without `O_CLOEXEC`.
- **Not changed.** The CLI and the Tailwind build keep `Process`: they are
  short-lived commands with few descriptors. The tests keep it too. SwiftPM
  6.4 runs each test target in a process of its own, and on
  `swift:6.4-noble` only `CumulusDataTests` gets high enough for the fault,
  at a peak of 1,415 descriptors; the next is `CumulusQueueTests` at 1,032.
  `CompileFailTests` spawns `swiftc` there, so that one target can still
  crash on Linux before 6.5. It did not in any full run made for #562. The
  crashes reported there came from the single 6.2 test process (1,380).
- **Removal.** Once every supported toolchain is 6.5 or later, `ChildCommand`
  may go back to `Process`; the 1,400-descriptor test says whether it can.
