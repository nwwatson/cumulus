# M6 — Cumulus Guides — ledger

Added by the owner on 2026-12-17. Epic
[#560](https://github.com/nwwatson/cumulus/issues/560), GitHub milestone 7.
Acceptance (PRD §5): a reader on a clean machine follows Getting Started to
a running blog without help, the site is published, and every guide sample
builds in `bin/check`.

**Status (2026-12-28): all 25 guides are written and the site is built, but
it is not published yet.** The unticked boxes below are what is left, and
all but #703 belong to the launch. The launch steps are in
[ADR 0113](../../adr/0113-guides-on-github-pages.md), and each one needs the
owner's approval.

M6 was built while M5 (#22) was still open, and was never expanded into
issues: each guide was a pull request of its own, ticked off here. Only the
gaps have issues. The epic holds the reasoning: the Rails analogue, the
compiled-samples divergence, and the known gaps.

M6 is the one milestone not pulled by Prose. The guides pull it instead: a
guide that cannot be written honestly files a `kind:gap` issue, the
framework is fixed, and the guide continues (PRD §5).

The site is built by a **static site generator written in Swift** from
Markdown and published as static files (owner, 2026-12-17). The whole
toolchain stays in Swift: no Ruby, Go or Node tool. It is not a running Cumulus
app, and Cumulus gains no static-export feature for it.

## Checklist

**Planning**
- [x] Add M6 to PRD §5, PLAN.md, the GitHub milestones and epic #560

**Design first (`needs-adr`)**
- [x] ADR: guides toolchain: [ADR 0098](../../adr/0098-guides-toolchain.md) (our own generator on swift-markdown; code lives in the guide's Markdown and is compiled; no API reference in M6; the host is chosen before publishing, GitHub Pages recommended)
- [x] ADR: guide anatomy and house style: [ADR 0099](../../adr/0099-guide-anatomy-and-house-style.md) (written for Swift developers; a fixed start and end; one blog; failing code is checked)
- [x] ADR: the site's design: [ADR 0110](../../adr/0110-guides-site-design.md) (the Sky look; six groups, models first; a menu at the top; full-text search)
- [x] Build ADR 0099's checks into `bin/guides check`, before the first guide

**Site**
- [x] Swift static site generator set up, with layout (index, TOC, prev/next, highlighting) ([ADR 0110](../../adr/0110-guides-site-design.md))
- [x] Sample compilation in `bin/check` (`bin/guides check`, ADR 0098)
- [x] Client-side search ([ADR 0110](../../adr/0110-guides-site-design.md))
- [x] Publishing workflow for GitHub Pages, off until launch ([ADR 0113](../../adr/0113-guides-on-github-pages.md))
- [ ] Try the site in Safari and Firefox before launch (so far tried in Chrome)
- [x] Publish the site at launch, at <https://www.nickonsoftware.com/cumulus/>, and link it from README.md (the steps are in [ADR 0113](../../adr/0113-guides-on-github-pages.md))

**Guides**
- [x] Getting Started (blog, `cumulus new` → deploy); `bin/guides follow getting-started` builds the finished blog and runs its tests
- [x] Installing Cumulus
- [x] Models basics
- [x] Queries
- [x] Validations and callbacks
- [x] Writes
- [x] Indexes, migrations and seeds
- [x] The template language
- [x] Layouts, components, slots and imports
- [x] Forms
- [x] Non-HTML templates
- [x] Sanitizing HTML and rich text
- [x] Routing
- [x] Controllers
- [x] Sessions, flash, CSRF and auth
- [x] Turbo
- [x] Assets
- [x] Jobs
- [x] Mail
- [x] Attachments and image variants
- [x] Testing Cumulus apps
- [x] Security
- [x] The command line
- [x] Configuring Cumulus apps
- [x] Deploying

**Gaps from the Getting Started dry run (2026-12-26)**
- [x] [#653](https://github.com/nwwatson/cumulus/issues/653): `g auth` offers no signed-in user on public pages, and reading `Current.user` there stops the whole server
- [x] [#654](https://github.com/nwwatson/cumulus/issues/654): nothing says how to install the `cumulus` command
- [x] [#655](https://github.com/nwwatson/cumulus/issues/655): `docker compose up` fails on a new app while the Cumulus repository is private
- [x] [#656](https://github.com/nwwatson/cumulus/issues/656): clearing a number field in a scaffolded form answers a bare 400, not a 422 with the form
- [x] [#657](https://github.com/nwwatson/cumulus/issues/657): a scaffolded reference field is a text box prefilled with a random id, and saves an id that matches nothing
- [x] [#658](https://github.com/nwwatson/cumulus/issues/658): public reading with signed-in writing splits a resource's routes, and `newPath()` then stops the development server
- [x] [#659](https://github.com/nwwatson/cumulus/issues/659): a scaffold's generated tests fail once its routes require sign-in
- [x] [#660](https://github.com/nwwatson/cumulus/issues/660): a layout that reads a request value crashes the generated form tests, and no test result is printed
- [x] [#661](https://github.com/nwwatson/cumulus/issues/661): deploying an app with an image needs storage, libvips and a secret that the generated Docker files leave out
- [x] [#662](https://github.com/nwwatson/cumulus/issues/662): a small template mistake prints several screens of compiler command, and its location is not a path
- [x] [#663](https://github.com/nwwatson/cumulus/issues/663): nothing warns when `db prepare` has not been run, so unique indexes can be missing
- [x] [#664](https://github.com/nwwatson/cumulus/issues/664): `cumulus dev` picks up Tailwind 3 and fails with "Failed to find 'tailwindcss'"
- [x] [#665](https://github.com/nwwatson/cumulus/issues/665): an error in development shows the public "Something went wrong" page with no cause
- [x] [#666](https://github.com/nwwatson/cumulus/issues/666): deleting a post leaves its comments behind, and nothing tells the developer (the pattern is in the generated README, and Getting Started uses and tests it)
- [x] [#667](https://github.com/nwwatson/cumulus/issues/667): small Getting Started snags — generator names and messages, password rules, `bin/setup`, view helpers

**Gaps from writing the guides**
- [x] [#694](https://github.com/nwwatson/cumulus/issues/694): a query on a field that isn't stored stops the server ([ADR 0111](../../adr/0111-a-query-that-cannot-run-throws.md))
- [x] [#697](https://github.com/nwwatson/cumulus/issues/697): other mistakes in a query or a write still stop the server ([ADR 0112](../../adr/0112-query-and-write-mistakes-throw.md))
- [x] [#701](https://github.com/nwwatson/cumulus/issues/701): inserting many documents, or matching a long `.in` list, slows down with the square of the count
- [x] One slow query holds up every other visitor: an app opens several database connections ([ADR 0114](../../adr/0114-several-database-connections.md))
- [x] [#703](https://github.com/nwwatson/cumulus/issues/703): no data migrations; not needed for launch (owner, 2026-12-27), and built after it ([ADR 0119](../../adr/0119-data-migrations.md))

**Coding agents**
- [x] A new app has an `AGENTS.md` that points to the guides, tried with four agents ([ADR 0117](../../adr/0117-agents-file-in-new-apps.md))
- [x] An `else` without its `@` in a template gets an error that says so, found in the agent trial
- [x] The guides site also has each guide as Markdown, listed in `llms.txt` ([ADR 0118](../../adr/0118-guides-as-markdown-for-agents.md))

**Gaps from the clean machine test (2026-12-28)**
- [x] With Tailwind, a new app's fields, links and buttons looked like plain text: new apps carry base styles
- [x] The admin page had no link back to the site
- [x] The guides did not mention the `docker` group on Ubuntu
- [x] The guides' disk space figure left out Docker
- [x] `cumulus dev` did not say plainly that port 8080 was taken
- [x] Getting Started never had the reader run `git init`
- [x] The generators printed `swift run App db prepare` where the guides say `cumulus db prepare`

**Close-out**
- [x] M6 demo: Getting Started followed on a clean machine, recorded in [`docs/demos/m6/`](../../demos/m6/README.md)
