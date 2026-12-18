---
description: Design the app-developer API for a feature before any implementation, and record it as an ADR
---
Feature to design: $ARGUMENTS

Follow CLAUDE.md's prime directive — DX before plumbing:

1. Restate the feature as the Prose-port need that pulls it in (name the
   milestone M0–M6 from docs/PRD.md §5; for M6 the need is a guide that
   cannot be written honestly without it). If no such need exists, stop and
   say so — the feature shouldn't be built.
2. Write the code an app developer would write: controller/model/template/CLI
   usage, exactly as it would appear in the prose app. Make it compile-worthy
   Swift (or template syntax per docs/adr/0002), not pseudocode. When a
   /port survey pulled this feature (a kind:gap issue naming a Prose
   file), start from life, not invention: read that Ruby file at
   ~/Projects/full-stack-vapor/prose-rails and write the DX sample as the
   port of its actual code — the stalled port is this feature's
   requirements document.
3. Name the Rails analogue, then state precisely where the Cumulus design
   diverges and why (macros/KeyPaths/result builders vs runtime
   metaprogramming), per CLAUDE.md.
4. List what the implementation touches (targets, new types, migrations) and
   any new dependency (which requires its own ADR justification).
5. Present 2–3 alternatives you rejected with one honest sentence each —
   including "this is more magic than it's worth" where true.
6. After discussion converges, write docs/adr/NNNN-<slug>.md (next number,
   status accepted, dated) capturing the decision, and only then propose an
   implementation plan.

Do not write implementation code in this session phase.
