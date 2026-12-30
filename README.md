# Cumulus

A batteries-included, Rails-style full-stack layer on top of [Vapor](https://vapor.codes) —
convention over configuration for Swift: an ODM on MongoDB (MongoKitten), HTML-first templates
compiled to Swift, Hotwire, Mongo-backed jobs and caching, mailers, an asset pipeline, and a CLI.

Personal toolkit, pre-1.0, APIs change without notice. The design center is porting a real
production Rails app (Prose); nothing lands here that the port doesn't need.

- **Learn it:** [Cumulus Guides](https://www.nickonsoftware.com/cumulus/), starting with
  [Getting Started](https://www.nickonsoftware.com/cumulus/getting-started.html)
- **What and why:** [docs/PRD.md](docs/PRD.md)
- **Decisions:** [docs/adr/](docs/adr/)
- **Work on Cumulus itself:** `bin/setup`
- **Dev conventions (humans and agents):** [CLAUDE.md](CLAUDE.md)

## Install

You need Swift 6.2 or later ([swift.org/install](https://www.swift.org/install), or Xcode 26 on
macOS) and MongoDB running on your machine. On macOS or Ubuntu 24.04:

```
git clone https://github.com/nwwatson/cumulus.git
cumulus/bin/install
```

That builds the `cumulus` command and links it into `~/.local/bin`; if that directory is not on
your `PATH`, it prints the line to add. Then make an app and run it:

```
cumulus new blog
cd blog
bin/setup
cumulus dev
```

Keep the checkout, since the command is a link into it. To update, `git pull` there and run
`bin/install` again.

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

## License

Cumulus is released under the [MIT License](LICENSE). The repository also holds other people's
work under its own licenses, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
