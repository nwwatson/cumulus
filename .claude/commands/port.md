---
description: Port a Ruby file from the Prose Rails app to its Cumulus equivalent
---
Prose file to port: $ARGUMENTS

Context: the Rails app lives at ~/Projects/full-stack-vapor/prose-rails; the
Swift port consumes Cumulus via a path dependency. Porting is how the
framework discovers its real requirements.

1. Read the Ruby source and its tests. Summarize behavior in 3–5 bullets,
   including callbacks, validations, scopes, and anything implicit
   (Current attributes, Turbo responses, jobs enqueued).
2. Map each Rails construct to its Cumulus equivalent (models →
   @Model/CumulusData, controllers → CumulusCore, ERB → compiled templates
   per docs/adr/0002, jobs → CumulusQueue, mailers → CumulusMail).
3. THE GAP RULE: if any behavior has no Cumulus equivalent yet, STOP on that
   piece. List each gap with the milestone it belongs to; for in-milestone
   gaps run /design-api before continuing; out-of-milestone behavior is
   dropped from this port with a TODO(M<n>) marker, not hacked in. App code
   never gets workarounds that belong in the framework, and framework code
   never gets Prose-specific logic.
4. Write the Swift/template port with tests (Swift Testing) mirroring the
   Ruby tests' intent.
5. Run /preflight; end by listing gaps filed.
