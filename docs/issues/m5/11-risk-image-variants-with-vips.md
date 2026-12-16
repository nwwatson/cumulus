---
title: "Risk: image variants with libvips in the container (Linux, timing, memory, WebP, failure modes)"
labels: [complexity:high, area:view, kind:risk]
depends_on: [01-design-attachments-storage-and-variants, 10-core-attachments-and-storage]
---
## Milestone & why now
M5. PRD §6 and PLAN.md name image processing as a standing risk, and
this is its milestone. Prose serves WebP variants made by libvips
(`Gemfile:49-51` pins image_processing 2.1 and ruby-vips 2.3, and the
`Dockerfile:19` installs `libvips`). The sizes come from
`image_optimization_helper.rb`:
- srcset widths 400, 768 and 1536, as WebP at quality 80 (`:2,4,68-73`);
- the OG image, 1200 wide, as WebP (`:3,33`);
- avatars, `resize_to_fill [size, size]`, as WebP (`:56`), and the
  profile form's 96×96 (`admin/profiles/edit.html.erb:15`);
- related posts, `resize_to_fill [400, 225]`, in the original format
  (`posts/_related_posts.html.erb:9`);
- the gallery fallback, `resize_to_limit [800, 600]` or `[1024, 768]`
  (`:44`);
- the digest mail, 1072 wide, in the original format, because mail
  clients do not render WebP (`digest_mailer.rb:2,32`; prose-swift's
  `app/mailers/DigestMailer.swift:59-62` leaves this as a TODO(M5)).

No Swift package wraps libvips, as far as this survey found. ADR 01 picks
one of two routes (ledger, "Left to an ADR"):
- shell out to the `vips` CLI in the container;
- a C shim linking `libvips` through a system-library target.

This issue proves that route on the deploy images before drafts 22 and
23 build on it. prose-swift builds on `swift:6.2-noble` and runs on
`ubuntu:noble` (prose-swift `Dockerfile`, origin/master). Noble's libvips
version and codec list are **not verified here**; that is the first thing
this probe records.

First port consumer: draft 23 (featured image srcset and OG), then
draft 22 (avatar fill).

## App-developer API
None new. The probe exercises the variant API that the ADR from draft 01
defines, for example `post.featuredImage?.variant(.limit(width: 768), format: .webp(quality: 80))`.

## Rails analogue / deliberate divergence
Active Storage variants through `image_processing` and ruby-vips (FFI
into libvips). Rails builds a variant lazily, on the first request for
its URL. Swift has no FFI binding to libvips, which is the risk itself.
Whether variants are made lazily or eagerly in a job is decided here,
from the numbers.

## Acceptance Criteria
- [ ] The chosen route builds and runs in `swift:6.2-noble` (build) and
      `ubuntu:noble` (runtime). The PR records:
      - the apt packages added (for example `libvips-tools`, or
        `libvips-dev` in build and `libvips42t64` in runtime);
      - `vips --version`;
      - the runtime image's size before and after;
      - the architecture measured.
- [ ] WebP output works. Every WebP variant decodes, `vipsheader`
      reports its size, and its content type is `image/webp`. If noble's
      libvips lacks WebP save, stop, file it, and record the fallback.
- [ ] Every operation listed above is produced from one 4000×3000 JPEG
      fixture and checked for dimensions and format. `limit` never
      upscales: a 300-wide source gives a 300-wide "768" variant. Test
      `proseVariantSizes`.
- [ ] Inputs are checked one by one, and each is supported or refused
      as the PR records:
      - a JPEG with EXIF orientation 6 comes out upright;
      - a PNG with alpha keeps its alpha in WebP;
      - for an animated GIF, the PR records what happens;
      - WebP input works;
      - CMYK JPEG and 16-bit PNG are checked;
      - HEIC (an iPhone upload) is checked.
- [ ] GPS and other EXIF metadata are stripped from variants (privacy).
      Check with `vipsheader -a`. The PR also records whether a Rails
      variant of the same fixture keeps them.
- [ ] **Timing.** For 12 MP and 24 MP JPEGs, record p50 and maximum
      over 20 runs for each width, and the total for one upload's full
      set (three srcset widths plus OG). The numbers decide lazy (on
      request) or eager (a job after upload), and ADR 01 is confirmed
      or amended to match.
- [ ] **Memory.** Record peak RSS per variant: the vips process for
      the CLI, or the app for a shim. Run 4 concurrent variant builds
      inside a container capped at 512 MB with no OOM kill. The
      concurrency and cache limits (`VIPS_CONCURRENCY`, cache size)
      are set and recorded.
- [ ] **Failure modes.** Each one gives a typed error, no partial
      variant stored, and a server that keeps answering:
      - a truncated JPEG;
      - a text file named `.jpg`;
      - a decompression bomb (a small PNG declaring 50000×50000),
        which is refused within a fixed time, not by OOM;
      - SVG and PDF input, which are refused before vips sees them
        (vips may load them through librsvg or poppler);
      - a vips run that hangs, which is killed after a timeout (CLI
        route);
      - vips missing from the image, where the PR records whether boot
        is refused or the original is served.
- [ ] On the CLI route, `Process` works in the `--static-swift-stdlib`
      binary and never blocks an event loop under strict concurrency.
      The PR records how it is run.
- [ ] Tests that need vips skip cleanly when it is absent, as Mongo
      tests do. macOS development (`brew install vips`) is documented
      in the README.
- [ ] Fixtures are generated (by vips or a script), not copied from the
      web. Large fixtures are generated at test time.
- [ ] The transcript (commands, versions, the timing and memory tables)
      is committed under `docs/demos/m5/image-variants/`.
- [ ] Every fault found is filed as a `kind:gap` issue and added to the
      M5 ledger.

## Tests
A container probe with a committed transcript, plus integration tests of
the variant pipeline that skip without vips.

## Out of scope
- Video and PDF previews (`representable?` beyond images). Prose serves
  only image variants.
- A CDN or an image proxy.
- AI image generation (draft 40). It stores a PNG that goes through the
  same pipeline.
