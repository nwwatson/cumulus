---
title: "Asset digesting: `App assets build`, manifest, far-future cache headers, `context.assetPath(_:)` in RenderContext"
labels: [complexity:high, area:assets, area:view, area:core, kind:feature]
depends_on: [15-design-assets]
---
## Milestone & why now
M1. Per ADR 0011 (15). The production-shaped deploy (19) must serve
`tailwind.css` and the vendored JS with a content hash in the name and an
immutable cache header, or every deploy invalidates nothing and every
request re-fetches; Rails does this with Propshaft, and `RenderContext`
is where the M1 asset-path member was reserved.

## App-developer API
Per ADR 0011: `context.assetPath("tailwind.css")` in templates; `App
assets build` (a Vapor command in the app binary) in the Dockerfile.

## Rails analogue / deliberate divergence
Propshaft's `asset_path` and `assets:precompile`. See ADR 0011.

## Acceptance Criteria
- [ ] `AssetDigest` keeps FNV-1a 64 (ADR 0011 decision 2), its SHA-256
      note replaced by a pointer to the ADR; `fingerprintedName` output is
      stable across platforms (test vector pinned).
- [ ] `App assets build` walks the ADR 0011 load paths (each
      `app/assets/*` except `tailwind/`, `app/javascript`,
      `vendor/javascript`; not `public/`), errors on a logical-path
      collision, writes `public/assets/<stem>-<digest>.<ext>` and
      `public/assets/.manifest.json`, prunes digested files the manifest
      no longer names; a second run with unchanged inputs writes nothing
      and says so.
- [ ] `context.assetPath("x.css")` returns the manifest path in
      `.production` and `/assets/x.css` otherwise; an unknown logical path
      returns `/assets/<path>` and the asset middleware's 404 logs it
      (test pins the behaviour and both messages).
- [ ] `CumulusCore` depends on `CumulusAssets` (which depends only on
      `CumulusView`); `Rendered.encodeResponse` builds the `RenderContext`
      with the manifest loaded once at `serve` start (not per request — assert with a
      loading counter).
- [ ] Responses under `/assets/` carry `Cache-Control: public,
      max-age=31536000, immutable`; other `public/` files carry the
      short max-age the ADR chose; both asserted with `VaporTesting`.
- [ ] `RenderContext` gains exactly the members ADR 0011 named, as `let`s
      with doc comments naming M1 and the ADR; `CumulusView` still
      imports nothing.
- [ ] `cumulus new`'s layout uses `context.assetPath("tailwind.css")`; the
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
