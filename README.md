# Cumulus

A batteries-included, Rails-style full-stack layer on top of [Vapor](https://vapor.codes) —
convention over configuration for Swift: an ODM on MongoDB (MongoKitten), HTML-first templates
compiled to Swift, Hotwire, Mongo-backed jobs and caching, mailers, an asset pipeline, and a CLI.

Personal toolkit, pre-1.0, APIs change without notice. The design center is porting a real
production Rails app (Prose); nothing lands here that the port doesn't need.

- **What and why:** [docs/PRD.md](docs/PRD.md)
- **Decisions:** [docs/adr/](docs/adr/)
- **How the work is tracked:** [docs/PLAN.md](docs/PLAN.md)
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
