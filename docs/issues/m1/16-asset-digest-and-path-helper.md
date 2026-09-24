---
title: "Asset digesting: `cumulus assets build`, manifest, far-future cache headers, `context.asset(_:)` in RenderContext"
labels: [complexity:high, area:assets, area:view, area:core, kind:feature, needs-adr]
depends_on: [15-design-assets]
---
## Milestone & why now
M1. Per ADR 0011 (15). The production-shaped deploy (19) must serve
`tailwind.css` and the vendored JS with a content hash in the name and an
immutable cache header, or every deploy invalidates nothing and every
request re-fetches; Rails does this with Propshaft, and `RenderContext`
is where the M1 asset-path member was reserved.

## App-developer API
Per ADR 0011: `context.asset("tailwind.css")` in templates; `cumulus
assets build` in the Dockerfile.

## Rails analogue / deliberate divergence
Propshaft's `asset_path` and `assets:precompile`. See 15.

## Acceptance Criteria
- [ ] `AssetDigest` uses the ADR's algorithm (SHA-256 via swift-crypto, if
      chosen); `fingerprintedName` output is stable across platforms
      (test vector pinned).
- [ ] `cumulus assets build [dir]` walks `app/assets/**` (excluding the
      Tailwind *source* directory) and `public/**` (excluding
      `public/assets`), writes `public/assets/<stem>-<digest>.<ext>`, and
      a `public/assets/manifest.json` mapping logical → digested paths;
      a second run with unchanged inputs writes nothing and says so.
- [ ] `context.asset("x.css")` returns the manifest path in `.production`
      and `/x.css` in `.development`; an unknown logical path behaves as
      ADR 0011 decided (test pins the behaviour and the message).
- [ ] `Rendered.encodeResponse` builds the `RenderContext` with the
      manifest loaded once at boot (not per request — assert with a
      loading counter).
- [ ] Responses under `/assets/` carry `Cache-Control: public,
      max-age=31536000, immutable`; other `public/` files carry the
      short max-age the ADR chose; both asserted with `VaporTesting`.
- [ ] `RenderContext` gains exactly the members ADR 0011 named, as `let`s
      with doc comments naming M1 and the ADR; `CumulusView` still
      imports nothing.
- [ ] `cumulus new`'s layout uses `context.asset("tailwind.css")`; the
      generator build test passes; `cumulus dev` keeps working with the
      un-digested development path.
- [ ] `CumulusFixtures`' layout uses the helper (integration test renders
      it with a fixture manifest).

## Tests
Unit (`CumulusAssetsTests`, new target): digest vectors, manifest
build/idempotency in a temp dir. Integration (`CumulusCoreTests`):
context values per environment, cache headers. Generator build.

## Out of scope
Importmap and JS (17). Tailwind invocation itself (17 wires release;
`cumulus dev` already watches). CDN/asset-host prefixes. Gzip/brotli
pre-compression.
