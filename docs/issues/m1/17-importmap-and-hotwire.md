---
title: "Importmap pinning, vendored Turbo + Stimulus, Stimulus controller autoload, Tailwind release build"
labels: [complexity:medium, area:assets, area:cli, kind:feature]
depends_on: [15-design-assets, 16-asset-digest-and-path-helper]
---
## Milestone & why now
M1. Prose's public pages need five Stimulus controllers and Turbo Frames
for the home page's infinite scroll (`posts/_post_page.html.erb`,
`infinite_scroll_controller.js`); the theme toggle is Stimulus too. PRD
§4.4 locks "vendored Turbo + Stimulus served through importmap-style
pinning; no Node anywhere". Nothing of this exists; `cumulus new` ships
no JS.

## App-developer API
Per ADR 0011: `app/config/importmap.swift`, `{ context.importmapTags }`
in the layout, `app/javascript/application.js` and
`app/javascript/controllers/*_controller.js` as in Rails.

## Rails analogue / deliberate divergence
importmap-rails + turbo-rails + stimulus-rails. Divergences: no gem
supplies the JS — `cumulus new` vendors pinned files under
`vendor/javascript/`; `.pinAll` resolves against the manifest / load-path scan (ADR 0011 decision 4); the
Stimulus application boot (`stimulus-loading`'s `eagerLoadControllersFrom`)
is kept: `stimulus-loading.js` is vendored (ADR 0011 decision 5), so
Prose's `controllers/index.js` ports verbatim.

## Acceptance Criteria
- [ ] `Importmap` declaration compiles; `context.importmapTags` renders a
      `<script type="importmap">` with every pin resolved to its digested
      path (16), `<link rel="modulepreload">` for preloaded pins, and the
      `application` module entry; the JSON is valid (test parses it).
- [ ] `cumulus new` vendors `turbo.min.js`, `stimulus.min.js` and `stimulus-loading.js` at
      versions recorded in the ADR, plus a `vendor/javascript/README`
      stating the update procedure; generated `application.js` imports
      Turbo and boots Stimulus; the generated home page loads without
      console errors (CLI test uses a headless fetch and asserts the
      importmap and the vendored files are served; no browser in CI).
- [ ] `.pinAll(from: "app/javascript/controllers", under: "controllers")` picks up a new
      `*_controller.js` file per ADR 0011's mechanism; the test adds one
      and sees it in the map.
- [ ] A CDN pin (`https://…`) passes through unchanged and is not
      digested.
- [ ] Tailwind release build: `App assets build` runs `tailwindcss -i
      app/assets/tailwind/application.css -o app/assets/builds/tailwind.css --minify`
      before digesting when the entry file exists; missing binary is a
      clear error naming `bin/tailwindcss` and `PATH` (`Tailwind.locate`,
      moved from `Dev/Tailwind.swift` into `CumulusAssets`).
- [ ] `data-turbo-track="reload"` on the stylesheet link in the generated
      layout and on the importmap `<script>` (ADR 0011 decision 7).

## Tests
Unit: importmap JSON rendering, `PinAll` resolution in a temp dir,
Tailwind command line. CLI/generator build: served files and importmap.

## Out of scope
Turbo Streams (M4). Stimulus controllers themselves (port, 23–24).
ActionCable's JS (M4). Any JS bundling.
