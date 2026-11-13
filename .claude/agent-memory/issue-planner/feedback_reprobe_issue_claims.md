---
name: reprobe-issue-claims
description: An issue's "verified in a scratch copy" claim about toolchain/SwiftPM behaviour (prebuilt resolved, warning gone, test passed) is re-probed by the planner with a decisive marker before it becomes an acceptance criterion in the plan — #149's "prebuilt 603.0.1 on both toolchains" was an empty directory
metadata:
  type: feedback
---

Re-probe any issue claim about what the toolchain or SwiftPM *did* ("the
prebuilt resolved", "the build is clean", "tests pass unchanged") with a
marker that cannot be produced by the failure mode, before planning
against it. Orchestrator "extra context" hints that propose a verification
heuristic get the same treatment.

**Why:** #149 (2026-10-05) was filed as `complexity:low` on the strength of
"SwiftPM serves a prebuilt 603.0.1 on macOS 6.4 and Linux 6.2.4", with the
hint to confirm it by the presence of `.build/prebuilts/swift-syntax/603.0.1`.
SwiftPM creates that directory even when the CDN 404s (empty on 6.4; a
`{"libraries":[]}` placeholder on 6.2.4), and swift-syntax compiled from
source on both platforms. One acceptance criterion was unsatisfiable and the
ADR 0013 §1 rationale for the pin would have been silently reversed. The
plan became a stop-and-decide instead of a one-line bump.

**How to apply:** For dependency bumps, probe the CDN URL *and* run
`resolve` + `build -v` in a `git archive` scratch copy (and the container
for Linux), then look for the from-source marker (`.o`/`.build` dirs,
`checkouts/<pkg>/Sources` compile jobs) — see
[[cumulus-macro-and-bson-facts]]. For "warning gone"/"tests pass" claims,
run the exact command on the exact toolchain and quote the count. When the
re-probe contradicts the issue, write the Understanding as a stop with the
options and their measured costs; do not plan around the false criterion.
Related: [[probe-language-claims]], [[cumulus-issue-overlap]].

**Second instance (2026-11-12, #179):** the issue said "Rails' Builder
replaces them with `*`" and made `*` an acceptance criterion alongside
"compare with real Builder output". The installed gem substitutes U+FFFD
(`*` is a Ruby 1.8 branch). The rule extends to claims about what *Rails or
a gem* does: read the gem source and run it through the app's bundle before
the claim becomes a criterion. When the caller explicitly wants a full plan,
write it against the measured behaviour with a blocking step-0 gate naming
the contradicting criteria and the one-constant cost of the other choice —
never pick silently.
