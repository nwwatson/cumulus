---
title: "M0 demo script: clone → bin/setup → cumulus new → cumulus dev → edit → rebuild"
labels: [complexity:low, area:docs, kind:chore]
depends_on: [01-ci-default-branch, "#12", "#13"]
---
## Milestone & why now
M0. PRD §5: "every milestone ends with a running, deployable artifact and
a demo script." WORKFLOW.md step 5 closes a milestone by running that
script. #13's Tests section defers the end-to-end check to "the M0 demo
script" — but no issue creates it. Without it the epic's acceptance line is
a sentence, not a procedure, and #12/#13 cannot be graded end to end.

## App-developer API
The script *is* the developer's first experience of Cumulus, so it is
written from their side:

```
$ git clone git@github.com:nwwatson/cumulus.git && cd cumulus
$ bin/setup
$ swift run cumulus new hello --path .
$ cd hello && bin/setup && cumulus dev
# open http://localhost:8080 — a page rendered through a layout and one component
# edit app/views/home/index.html, save
# dev prints "rebuilt in 2.9s"; reload shows the change
```

## Rails analogue / deliberate divergence
The Rails "Getting Started" walkthrough, compressed to the M0 slice.
Divergence: the edit-reload step is a real compile, so the script asserts
on the printed rebuild duration as well as the rendered change.

## Acceptance Criteria
- [ ] `docs/demos/m0.md` walks exactly the epic's acceptance line, step by
      step: each step names the command, the expected output (verbatim
      where stable), and what failure looks like.
- [ ] The rendered page in the walkthrough uses a layout and one component
      — the same fixture shapes #6, #7 and #11 establish — and the
      walkthrough points at the three files involved.
- [ ] `bin/demo-m0` automates the non-interactive part in a temp dir:
      `cumulus new hello --path <this repo>`, `swift build`, start
      `cumulus dev`, `curl` the page and assert the component's markup is
      present, edit the template, wait for the rebuild, `curl` again and
      assert the change, then shut `dev` down. Exits non-zero on the first
      failed assertion and always kills the child processes.
- [ ] Run by hand once on macOS and once on Linux; the output (including
      the rebuild duration) is pasted on the epic before it closes.
- [ ] `docs/WORKFLOW.md` step 5 and the epic's "Exit ritual" link the
      script.

## Tests
`bin/demo-m0` is the test. Not part of the default CI matrix (it starts
servers and takes minutes); available as a `workflow_dispatch` job so it
can be run on Linux without a local container.

## Out of scope
Any Prose content or page. Deployment / Dockerfile verification (M1).
Tailwind in the demo beyond "the config file exists" — the asset pipeline
is M1 (PRD §5).
