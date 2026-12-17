# Cumulus

A batteries-included, Rails-style full-stack layer on top of [Vapor](https://vapor.codes) —
convention over configuration for Swift: an ODM on MongoDB (MongoKitten), HTML-first templates
compiled to Swift, Hotwire, Mongo-backed jobs and caching, mailers, an asset pipeline, and a CLI.

Personal toolkit, pre-1.0, APIs change without notice. The design center is porting a real
production Rails app (Prose); nothing lands here that the port doesn't need.

- **What and why:** [docs/PRD.md](docs/PRD.md)
- **Decisions:** [docs/adr/](docs/adr/)
- **Get started:** `bin/setup`
- **Dev conventions (humans and agents):** [CLAUDE.md](CLAUDE.md)

## Layout

| Target | Rails analogue |
|---|---|
| CumulusCore | railties + ActionController |
| CumulusData | ActiveRecord (as ActiveDocument on MongoKitten) |
| CumulusView / CumulusTemplates | ActionView + ViewComponent (templates compile to Swift) |
| CumulusQueue | ActiveJob + Solid Queue (on MongoDB) |
| CumulusMail | ActionMailer |
| CumulusAssets | Propshaft + importmap-rails |
| cumulus (CLI) | rails CLI + generators |

## Image variants

Registered attachment variants (ADR 0069, ADR 0084) are built on first request by the `vips`
command-line tool, run as a child process; no library is linked.

- **macOS:** `brew install vips`. Without it, development and tests still run: a variant URL
  serves the original, and the tests that build real variants (`VariantPipelineTests`) skip
  with "vips not found on PATH (brew install vips)". An app started from Xcode may not see
  `/opt/homebrew/bin` on its `PATH`, and serves originals the same way.
- **Deploy image:** add `libvips-tools` to the runtime stage
  (`apt-get install -y --no-install-recommends libvips-tools` on `ubuntu:noble`, about 240 MB).
  Outside development and testing an app with a variant set refuses to boot without it.
