# M6 — Cumulus Guides — ledger

Added by the owner on 2026-12-17. Epic
[#560](https://github.com/nwwatson/cumulus/issues/560), GitHub milestone 7.
Acceptance (PRD §5): a reader on a clean machine follows Getting Started to
a running blog without help, the site is published, and every guide sample
builds in `bin/check`.

**Not expanded yet.** M5 (#22) is still open, so per PLAN.md only this
coarse checklist exists. `/expand-milestone 6 draft` writes the issue
drafts here once M5 closes. The epic holds the reasoning: the Rails
analogue, the compiled-samples divergence, and the known gaps.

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
- [ ] Expand the epic into issues (`/expand-milestone 6`, after M5 closes)

**Design first (`needs-adr`)**
- [x] ADR: guides toolchain: [ADR 0098](../../adr/0098-guides-toolchain.md) (our own generator on swift-markdown; code lives in the guide's Markdown and is compiled; no API reference in M6; the host is chosen before publishing, GitHub Pages recommended)
- [ ] ADR: guide anatomy and house style

**Site**
- [ ] Swift static site generator set up, with layout (index, TOC, prev/next, highlighting)
- [x] Sample compilation in `bin/check` (`bin/guides check`, ADR 0098)
- [ ] Client-side search
- [ ] Publish to GitHub Pages (a Pages workflow, or `bin/guides publish` to `gh-pages`), and link the site from README.md

**Guides**
- [ ] Getting Started (blog, `cumulus new` → deploy)
- [ ] Installing Cumulus
- [ ] Models basics
- [ ] Queries
- [ ] Validations and callbacks
- [ ] Writes
- [ ] Indexes, migrations and seeds
- [ ] The template language
- [ ] Layouts, components, slots and imports
- [ ] Forms
- [ ] Non-HTML templates
- [ ] Sanitizing HTML and rich text
- [ ] Routing
- [ ] Controllers
- [ ] Sessions, flash, CSRF and auth
- [ ] Turbo
- [ ] Assets
- [ ] Jobs
- [ ] Mail
- [ ] Attachments and image variants
- [ ] Testing Cumulus apps
- [ ] Security
- [ ] The command line
- [ ] Configuring Cumulus apps
- [ ] Deploying

**Close-out**
- [ ] M6 demo: cold read-through of Getting Started, recorded in `docs/demos/m6/`
