---
title: "Port: create the prose-swift repo with `cumulus new prose --path ../cumulus`"
labels: [complexity:low, area:port, kind:chore]
depends_on: []
---
## Milestone & why now
M1. PRD §3 and PLAN.md: "The port lives in its own repo, created by
`cumulus new prose`, consuming Cumulus as a local path dependency." No
`prose-swift` directory exists beside `cumulus` and `prose-rails` today.
Every other port issue (21–27) lands in that repo; this is the first
commit. It is filed here because PLAN.md says port tasks live in cumulus
until the repo exists — from 21 onward they may be filed in either, but
the ledger here stays the index.

## App-developer API
```bash
cd /Users/nicholaswatson/Projects/full-stack-vapor
cumulus new prose-swift --path ../cumulus
cd prose-swift && bin/setup && cumulus dev
```

## Rails analogue / deliberate divergence
`rails new prose`. Divergence: the framework is a `.package(path:)`
dependency so both evolve in lockstep (skill: "this is how the Prose port
consumes Cumulus while both evolve"); the generated app inherits
cumulus's warnings-as-errors for cumulus's own targets, not for its own
(`Package.swift` comment in the template).

## Acceptance Criteria
- [ ] `prose-swift` exists at the path above, is a git repo on `master`,
      with the generated tree unmodified in its first commit (so later
      diffs show only port work).
- [ ] `bin/setup` and `bin/check` pass; `cumulus dev` serves the generated
      home page.
- [ ] `CLAUDE.md` in prose-swift points at cumulus's CLAUDE.md, the
      conventions skill, and `/port`; states the rule "framework gaps are
      filed in cumulus, never worked around here"; names `../prose-rails`
      as the source.
- [ ] `docs/PLAN.md`'s "The Prose port" section links the new repo.
- [ ] Any generator defect found while doing this is filed against
      `cumulus new` (area:cli) rather than fixed in the generated tree.

## Tests
None new — `bin/check` in the generated app is the test.

## Out of scope
Any port work. Re-generating later when the routes DSL / database boot
change the template — those issues state that the port repo is updated by
hand to match (a generated app is not regenerated).
