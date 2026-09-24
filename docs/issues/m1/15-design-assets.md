---
title: "Design: CumulusAssets — digested asset paths via RenderContext, importmap pinning, vendored Turbo/Stimulus, Tailwind release build (ADR 0011)"
labels: [complexity:high, area:assets, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M1. The Prose layout (`app/views/layouts/application.html.erb:38–39`)
ends its `<head>` with `stylesheet_link_tag :app, "data-turbo-track":
"reload"` and `javascript_importmap_tags`; public pages run five Stimulus
controllers (theme toggle, infinite scroll via Turbo Frames, TOC, code
highlight, X-post widget) and `config/importmap.rb` pins turbo-rails,
stimulus, `pin_all_from "app/javascript/controllers"`, and highlight.js
from a CDN. Today Cumulus serves `/tailwind.css` un-digested with no cache
header, has an FNV seed in `AssetDigest.swift` that says "swaps to SHA-256
when the full pipeline lands (M1)", no importmap, and no vendored JS
(`cumulus new` ships Tailwind config only — M0 ledger note on #12).
`RenderContext`'s doc comment names asset paths as the M1 member and
requires an ADR for it. The epic seed is one line; it is three subsystems
and one `RenderContext` decision, so one record settles them before 16–17
build.

## App-developer API
```html
<!-- app/views/layouts/public.html -->
<link rel="stylesheet" href={ context.asset("tailwind.css") } data-turbo-track="reload">
{ context.importmapTags }        <!-- SafeHTML: <script type="importmap">…</script> + module entry -->
```

```swift
// app/config/importmap.swift
let importmap = Importmap {
  Pin("application")                                        // app/javascript/application.js
  Pin("@hotwired/turbo", vendored: "turbo.min.js")          // vendor/javascript/, shipped by cumulus new
  Pin("@hotwired/stimulus", vendored: "stimulus.min.js")
  PinAll(from: "app/javascript/controllers", under: "controllers")
  Pin("highlight.js", to: "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/highlight.min.js", preload: false)
}
```

```bash
cumulus assets build   # digests app/assets + public/, writes public/assets/ + manifest.json; runs Tailwind once (release)
```

Decisions the ADR must make:

1. **`RenderContext` members**: `asset(_:) -> String` (digested path, or
   the plain path in development) and `importmapTags: SafeHTML`, both
   `let`-ish values set in `Rendered.encodeResponse` from the app's
   manifest — the growth-policy criteria are all met (current-milestone
   pull, set once, ADR, plain value). Name them and their failure mode for
   an unknown asset (throw at render? log + plain path?).
2. **Digest**: SHA-256 (swift-crypto is already in Vapor's graph — no new
   dependency) vs keeping FNV; where the manifest lives; whether digesting
   is a build step (`cumulus assets build`, Dockerfile) or lazy at boot in
   development.
3. **Serving**: `public/assets/<name>-<digest>.<ext>` with
   `Cache-Control: public, max-age=31536000, immutable`; un-digested
   `public/` files with a short max-age; `FileMiddleware` config or a
   Cumulus middleware.
4. **Importmap**: the Swift declaration above vs a JSON file; how
   `PinAll` enumerates at build time (a plugin-generated table, or a
   directory scan at boot); CDN pins allowed (Prose has one); `preload`.
5. **Vendored Turbo/Stimulus**: pinned versions checked into `cumulus
   new`'s template under `vendor/javascript/` (PRD §1: no Node); how they
   are updated (a documented manual step, or `cumulus assets vendor`).
6. **Tailwind release build**: `cumulus dev` already watches; release
   needs one `tailwindcss -i … -o … --minify` run before digesting, in
   the Dockerfile's build stage, with the binary obtained how (download
   step in Dockerfile, pinned version).
7. **What Turbo Drive does to `data-turbo-track="reload"`** — the
   digested stylesheet path changes on deploy; the tag must carry the
   attribute for Turbo to full-reload.

## Rails analogue / deliberate divergence
Propshaft + importmap-rails + tailwindcss-rails. Divergences: the
importmap is Swift, so a typo in a pin name is a compile error and
`PinAll` can be resolved at build time; the manifest is read through
`RenderContext`, so a template cannot reach the filesystem; there is no
`app/assets/config/manifest.js` allow-list — everything under
`app/assets` is digested.

## Acceptance Criteria
- [ ] `docs/adr/0011-….md` is accepted and settles decisions 1–7 with
      rejected alternatives.
- [ ] The ADR contains the `RenderContext` additions verbatim and updates
      `RenderContext.swift`'s doc comment fence in the same PR (the
      "known future candidates" line loses "asset paths (M1)").
- [ ] The ADR states the development vs production behaviour table
      (digest or not, cache headers, Tailwind watch vs build).
- [ ] Drafts 16 and 17 have `needs-adr` removed and cite the ADR.
- [ ] The conventions skill gains an "Assets" section.

## Tests
None — design issue; 16–17 carry them.

## Out of scope
Implementation. Image variants (M5). Active-Storage-equivalent uploads
(M5). A CSS bundler, Sass, esbuild (never — PRD §1). Font hosting (Prose
uses Google Fonts links; keep them).
