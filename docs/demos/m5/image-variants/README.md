# Image variants with libvips in the container (#438)

Draft 11 of M5. The question it answers: does `vips thumbnail`, run as a
child process from a `--static-swift-stdlib` Cumulus binary, build every
variant Prose needs on `ubuntu:noble` with `libvips-tools`? At what cost in
time and memory? How does each failure end? The decisions it led to are
ADR 0084.

| File | What it is |
|---|---|
| `probe` | the script: half R runs raw vips in a probe-only image; half A builds `app/` and drives it over HTTP |
| `app/` | a minimal app on Cumulus's public API: the nine Prose variants (ADR 0069's enum), `GET /ping`, and an `App probe-store <file> --copies N` command. Its `Dockerfile` builds once and has two runtime targets, without and with `libvips-tools` |
| `transcript.txt` | one full run of `probe`, unedited (2026-12-17T00:38Z, 22 passed, 0 failed) |
| `linux-tests.txt` | the framework's attachment and variant tests (`--filter "Variant\|Vips\|Attachment\|ImageSniffer"`) in `swift:6.2-noble` (Swift 6.2.4) with `libvips-tools`, uid 1000, on a named volume: 85 tests in 18 suites passed, the five real-vips tests among them. On a Mac without vips they skip. The two Mongo suites skip because the container has no MongoDB. After this run, swift-format rewrapped one test's lines; no test changed |

**Architecture: arm64 only.** Everything was measured on Docker Desktop on
an Apple-silicon Mac (`linux/arm64` images, 10 CPUs, 8 GB VM). amd64 was
not measured: emulated timings would mean nothing, and the sizes would
differ by a few MB. A production amd64 host will give other numbers. The
2 s threshold has a margin of about 6×.

Run it again with `./probe` (Docker, about 15 minutes, three image builds;
not part of `bin/check`). After the transcript run, one comment line in
`probe` changed (a section reference, R12 to R13). Nothing it runs changed.

## What the run shows

Section names are the transcript's `=== Rn` / `=== An` headers.

### The image (R0, A0)

| | Value |
|---|---|
| `vips --version` | `vips-8.15.1` (noble's archive) |
| apt packages added by `libvips-tools --no-install-recommends` | 107 (the list is in R0) |
| `ubuntu:noble` + `ca-certificates tzdata` (prose-swift's runtime base) | 147,652,068 B; with `libvips-tools` 387,826,181 B (+240 MB) |
| the probe app's runtime image | 415,547,947 B without; 655,725,754 B with (+240 MB) |
| the app binary | 202,934,112 B, `ldd`: libm, libstdc++, libz, libgcc_s, libc only (static Swift stdlib) |
| runs as | `uid=1000(app)` |

### Correctness

| Acceptance line | Where | Result |
|---|---|---|
| WebP output works | R1, R2, A2 | `webpsave` present; every WebP variant decodes (`webpload`) and is served as `image/webp` |
| every Prose operation, dimensions and format | A2 (and `proseVariantSizes` in `linux-tests.txt`) | card 400×300, column 768×576, retina 1536×1152, gallery 800×600, og 1200×900, avatar96 96×96, avatar128 128×128 (WebP); related 400×225, digest 1072×804 (JPEG) |
| `limit` never upscales | A2, R4 | a 300×225 original's "768" is 300×225. A 3000×4000 portrait's is 768×1024 with `--height 10000000`, and 576×768 without it |
| inputs one by one | R8 | orientation 6 → upright; alpha PNG → 4-band WebP (`VP8X` alpha flag); animated GIF → first frame (WebP and GIF); WebP in; CMYK → sRGB; 16-bit → 8-bit; Display P3 → sRGB (needs `--export-profile srgb`); HEIC: vips cannot decode it on noble ("Unsupported codec"), and the app refuses HEIC at upload |
| GPS/EXIF stripped, `strip` vs `keep=none` | R3, R9 | with no option, GPS (5 lines), EXIF and a marker survive in WebP, JPEG and PNG. `keep=none` and `strip` both remove them all on 8.15.1; `keep=none` is pinned |
| does Rails keep metadata? | R13 | **yes.** image_processing 2.1.0 passes only `Q` to the saver, so a Rails variant keeps EXIF and GPS (read from the gems prose-rails pins, not run). No sharpening by default in 2.x |
| truncated JPEG | R5 | without `--fail-on` vips exits 0 with a grey half; `--fail-on truncated` is the least strict level that fails |
| untrusted loaders | R1, R7 | SVG, PDF and ImageMagick are marked untrusted; with `VIPS_BLOCK_UNTRUSTED=1` SVG and PDF are "not a known file format" |
| works in the `--static-swift-stdlib` binary | A0, A1 | `Process` spawns vips; a cold `column` request answers 200 `image/webp` in 0.14 s; the variant is owned by uid 1000; no scratch files are left |

### Timing (R10 raw; A3 through the app over HTTP; 20 cold builds per row)

p50 / max, seconds. "12 MP" is 4000×3000, "24 MP" is 6000×4000, both
generated JPEGs.

| Row | 12 MP raw | 12 MP app | 24 MP raw | 24 MP app |
|---|---|---|---|---|
| 400 | 0.050 / 0.050 | 0.060 / 0.078 | 0.080 / 0.090 | 0.086 / 0.110 |
| 768 | 0.100 / 0.110 | 0.108 / 0.244 | 0.120 / 0.130 | 0.130 / 0.135 |
| 1536 | 0.300 / 0.300 | 0.306 / 0.791 | 0.320 / 0.320 | 0.328 / 0.334 |
| 1200 (OG) | 0.210 / 0.220 | 0.223 / 0.285 | 0.200 / 0.210 | 0.209 / 0.223 |
| one upload's set (400+768+1536+1200) | 0.660 / 0.670 | 0.698 / 1.263 | 0.720 / 0.740 | 0.756 / 0.779 |
| **first-view set (768 then 1200)** | 0.310 / 0.320 | 0.325 / 0.375 | 0.320 / 0.340 | **0.341 / 0.376** |

Against ADR 0069 decision 6's threshold (24 MP first-view set over 2 s p50
→ add a warm-up job): 0.341 s. **Lazy is confirmed**; decision 6 stands.

### Memory (R10, R11, A4; `VIPS_CONCURRENCY=1`, `--vips-cache-max=0`)

| Measure | Value |
|---|---|
| peak RSS per variant, 12 MP (p50) | 37 MB (400), 43 MB (768), 55 MB (1200), 58 MB (1536) |
| peak RSS per variant, 24 MP (p50) | 42 MB, 52 MB, 53 MB, 72 MB (max 74 MB) |
| four concurrent raw 24 MP builds, fresh 512 MB container (R11) | `memory.peak` 108 MB, `oom_kill 0` |
| eight concurrent cold 1536 requests to the app, fresh 512 MB container (A4) | all 200, built two at a time (answers at 0.36 / 0.69 / 1.03 / 1.36 s), `memory.peak` 127 MB, `oom_kill 0`; `/ping` 13 of 13 within 19 ms |

N = 2 concurrent builds stays.

### Failure modes (A5, A6, R12)

| Failure | Result |
|---|---|
| truncated original (24 MP, cut in half on disk after store) | three requests → three 500s; one log line with vips' stderr joined into one line; key directory holds only `original.jpg` |
| text named `.jpg`, SVG, PDF, 50000×50000 PNG at store | all refused by the sniffer before vips; no key directory made |
| the 50000×50000 PNG given straight to vips (R12) | built 768×768 in 2.0 s at 126 MB RSS, no OOM; never reached in the app |
| hung vips (fake that sleeps) | 503 after 30.02 s; log line "ran past 30.0 seconds and was killed"; the sleeping child was present 5 s in and gone after; nothing partial left; `/ping` 273 of 273 within 11 ms; with vips restored the next request is 200 |
| vips absent (`runtime-novips`, production) | `serve` refuses to boot, exit 1, with the `vipsUnavailable` text naming `libvips-tools`. The text appears twice; see #529 |
| cost of a failing 24 MP build (A6) | 0.063 s p50, under the 1 s rule, so **no negative cache** |

## Faults found

- #529: a generated app logs every boot refusal twice (Vapor's `execute()`
  reports it, and so does the template `Entrypoint`). Seen in A5d.
- Not a Cumulus fault: prose-swift's runtime image needs `libvips-tools`
  (+240 MB), and its README needs `brew install vips`. Ledgered for #450.
