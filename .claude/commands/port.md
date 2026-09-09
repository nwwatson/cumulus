---
description: Port a Prose Rails file to Cumulus — survey first, file the gaps, execute only when nothing blocks
argument-hint: [prose-file-path] [survey|execute]
allowed-tools: Read, Write, Edit, Grep, Glob, Bash(gh:*), Bash(git:*), Bash(swift:*), Bash(ls:*), Agent
---

Prose file to port: $1 · Phase: `$2` (if `$2` is blank, the phase is `survey`)

Context: the Rails app lives at `~/Projects/full-stack-vapor/prose-rails`
(a sibling of this repo; if it is not readable from this session, stop and
say so rather than guessing at its contents). The Swift port consumes
Cumulus via a path dependency; until the prose-swift repo exists, port
work is tracked here with `area:port` (docs/PLAN.md). Porting is how the
framework discovers its real requirements — this command is the
pipeline's demand generator, upstream of /design-api and
/expand-milestone.

## Phase: survey

Discovery only — no Swift is written in this phase.

1. Read the Ruby source and its tests. Summarize behavior in 3–5 bullets,
   including callbacks, validations, scopes, and anything implicit
   (Current attributes, Turbo responses, jobs enqueued, strong params).
2. Map each Rails construct to its Cumulus equivalent (models →
   @Model/CumulusData, controllers → CumulusCore, ERB → compiled
   templates per docs/adr/0002, jobs → CumulusQueue, mailers →
   CumulusMail) and note, per construct, whether that equivalent exists
   today in Sources/ or is a gap.
3. **The gap census.** For each gap: name the milestone that owns it
   (docs/PRD.md §5) and whether it is new app-developer-facing API
   (`needs-adr`). Check open issues first — never file a duplicate. Then
   file each unfiled gap:
   `gh issue create --title "<gap>" --label kind:gap,area:<area>[,needs-adr]`
   with a body that names THIS Prose file as the pulling need and quotes
   the Ruby behavior that requires it — that body is what /design-api
   uses as its DX sample and what issue-planner plans against.
4. Report the verdict, one of:
   - **BLOCKED** — in-milestone gaps exist. List them with issue numbers;
     the path forward is /design-api (for `needs-adr` gaps) and
     /implement-issue on each, then re-run `/port $1 execute`. Stop here.
   - **CLEAR** — no in-milestone gaps. Out-of-milestone behavior is
     listed as deliberate omissions (TODO(M<n>) in the eventual port),
     and `/port $1 execute` may run now.

## Phase: execute

1. Refuse to run if the survey verdict for this file was BLOCKED and the
   blocking issues are still open — the gate is the point. If no survey
   has been run in this session, run it first.
2. Write the Swift/template port with tests (Swift Testing) mirroring the
   Ruby tests' intent. Out-of-milestone behavior is dropped with a
   TODO(M<n>) marker, not hacked in. App code never gets workarounds that
   belong in the framework, and framework code never gets Prose-specific
   logic — if you feel either urge mid-port, that is an unfiled gap:
   stop and return to survey.
3. Run /preflight; end by listing what was ported, what was omitted with
   its TODO(M<n>), and any gaps filed along the way.
