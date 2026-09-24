---
name: cumulus-adr-transcription-chores
description: How to plan a docs-only "write the ADR for rules the compiler already enforces" chore — grep-verified citations pasted in the PR body, unpinned claims become follow-up issues, and the record states only what a test pins
metadata:
  type: project
---

A `kind:chore`/`area:docs` issue that asks for an `extends` ADR
transcribing already-enforced compiler rules (#71 is the template) is
planned as: draft the record body verbatim in the plan; map every rule to
the exact error case and the exact `@Suite`/`@Test` function or golden
directory; make step 1 of the Order of Operations a grep/ls script that
resolves every cited name exactly once, with the output pasted in the PR
body; no `Sources/`, `Tests/` or `Goldens/` change of any kind.

**Why:** These issues carry an acceptance box "every rule it states is
checked against the current compiler and tests, and the record cites the
test or golden that pins each one", and the plans they draw on
(`docs/plans/issue-N.md`) go stale — #71's own title guessed a taken ADR
number. A record whose citations are recalled rather than opened repeats
the problem it was filed to fix.

**How to apply:** (1) Check `ls docs/adr/` for the next free number — issue
titles guess. (2) When a claim the issue wants recorded is enforced but
pinned only by a plan probe (e.g. "swiftc refuses `self` on the header
line", #43 probe) or by the compiler alone (e.g. `@switch` arms joining
like `@if` for `@children`), the record states it in the pinned terms and
names the evidence honestly ("pinned by the #N probe, not yet by a test");
the missing pin is filed as its own follow-up (box added to the milestone
checklist), never added in the docs PR. (3) swiftc wording quoted in a
record names the toolchain it was re-probed on, per
[[probe-language-claims]]. (4) Skill bullets that are looser than the
compiler but not wrong (a "comment" that also covers DOCTYPE/CDATA) get
spelled out in the ADR, not filed. Related: [[cumulus-adr-nits-declined]],
[[cumulus-project-shape]].

**Correction from the #92 round-2 review (2026-09-24):** "state only what
a test pins" does NOT mean leaving an enforced rule out of the record and
deferring it to the follow-up. Accepted ADRs are never edited, so a rule
the compiler enforces today (e.g. `@switch` arms join like `@if` for
`@children`) goes in *now*, in the ADR's own "probe only … not yet pinned
by a test; #N asks for the pin" form, with the probe transcript in the
plan amendment. Only the test/skill work stays in the follow-up. Omitting
the rule was a review finding, not a safe default.

**Closing the pin later (learned planning #91, 2026-09-24):** when the
follow-up that adds the promised test is planned, the ADR's "not yet
pinned … #N asks for the pin" clause stays exactly as written (accepted
records are not edited); the closing PR body names the pinning
`@Suite.test`, and the plan's Non-Goals say so explicitly so the
implementer does not "tidy" the ADR. The receiving issue usually carries
a scope-note comment from the ADR PR's review (`gh issue view N --json
comments`) that fixes the test shape (e.g. "copy `switchArmsAreJoined`'s
refuse/accept pair") and lists what is out of scope (error-message
wording that names only `@if`) — plan against that comment, not the body.
The codegen placement suites (`CodegenChildrenTests`,
`CodegenComponentTests`, `CodegenAttributeContextTests`) all live inside
one file, `Tests/CumulusTemplatesTests/CodegenTests.swift` — grep the
suite name, do not guess a per-suite file.

**Compiler-CLI probe recipe:** `.build/debug/cumulus-template-compiler
<in.html> <out.swift> <view-path>` — refusal prints the `Diagnostic`
render to stderr, exits 1, writes no output; success exits 0 silently
and writes the file. Check freshness first (`find Sources/CumulusTemplates
-newer .build/debug/cumulus-template-compiler -name '*.swift'` empty).
Codegen diagnostics are string literals, so a Linux re-run is not needed
for them (unlike swiftc wording). When an amendment promises a grep hit
count for the implementer, dry-run the replacement in the scratchpad and
`diff`/`grep` it — my first hand-count was off by one.
