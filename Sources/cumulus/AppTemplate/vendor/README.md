# Vendored JavaScript

This file lives in `vendor/`, not `vendor/javascript/`: everything under
`vendor/javascript/` is an asset and ships in `public/assets/`.

Served through the importmap in `app/config/importmap.swift`; no Node, no
bundler. Every file is MIT licensed; the license texts are in
`THIRD_PARTY_NOTICES.md`, beside this file. The `Dockerfile` copies that file
into the image, because the licenses must travel with the code.

| File | Package | Version | Source |
|---|---|---|---|
| `turbo.min.js` | `@hotwired/turbo` | 8.0.23 (the version turbo-rails 2.0.23 bundles) | jsDelivr's minified npm ESM build |
| `stimulus.min.js` | `@hotwired/stimulus` | 3.2.2 | stimulus-rails 1.3.4 |
| `stimulus-loading.js` | stimulus-rails | 1.3.4 | stimulus-rails 1.3.4 |

## What Cumulus relies on in Turbo

Broadcasts (ADR 0071) use Turbo's own `<turbo-stream-source>` over
server-sent events. In Turbo 8.0.23 that element opens an `EventSource` for
any `src` that does not start with `ws:` or `wss:` (`StreamSourceElement`),
and `StreamObserver` renders the string `data` of each `message` event, an
SSE event with no `event:` field. Cumulus writes a relative `src` and
events with no `event:` field, and leaves reconnecting to `EventSource`.
After upgrading Turbo, check that both still hold.

## Updating

From `vendor/javascript/`:

```
curl -fsSL https://cdn.jsdelivr.net/npm/@hotwired/turbo@<version>/dist/turbo.es2017-esm.min.js -o turbo.min.js
curl -fsSL https://cdn.jsdelivr.net/gh/hotwired/stimulus-rails@v<version>/app/assets/javascripts/stimulus.min.js -o stimulus.min.js
curl -fsSL https://cdn.jsdelivr.net/gh/hotwired/stimulus-rails@v<version>/app/assets/javascripts/stimulus-loading.js -o stimulus-loading.js
```

Then strip what the app does not serve:

- `turbo.min.js`: jsDelivr's leading `/** Minified by jsDelivr … */` comment
  and the trailing `//# sourceMappingURL=…` line. Keep the `/*! Turbo … */`
  licence banner.
- `stimulus.min.js`: the three leading `//= link …` (Sprockets) lines and the
  trailing `//# sourceMappingURL=…` line.
- `stimulus-loading.js`: nothing.

Delete those lines whole and change nothing else. Each file then ends with
exactly one newline: the one that ended the line before the removed
`sourceMappingURL` line. Check with `tail -c 1 <file> | xxd -p`, which
prints `0a`. At the versions in the table, this reproduces the committed
files byte for byte.

Finally bump the versions in the table above and in
`THIRD_PARTY_NOTICES.md`, check that the license texts there still match the
packages' own, and run `App assets build`.
