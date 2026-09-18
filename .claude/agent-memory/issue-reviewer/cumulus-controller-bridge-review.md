---
name: cumulus-controller-bridge-review
description: What was verified on PR #51 (ADR 0006 Controller / render(_:) / Rendered<Page> bridge) and what to re-check on the follow-on PRs (#12 cumulus new, M1 routes ADR) — the recurring unfiled-follow-up gap, the AC-vs-ADR "returns a Response" reading, and PRD §4.3 drift
metadata:
  type: project
---

PR #51 (issue #50, ADR 0006) was clean: `render(_:status:)` on a
requirement-free `Controller: Sendable` returns `Rendered<Page>:
AsyncResponseEncodable, Sendable`, which renders inside
`encodeResponse(for:)` with `headers.contentType = .html` (serialises as
`text/html; charset=utf-8`). Edge flipped to CumulusCore → CumulusView.
`RenderedTests` are real (real `Request`, real router, real escaper).

**Why:** three things came up that will recur on #12 and the M1 routes ADR:

- The issue AC said "`render(_:)` returns a … `Response`"; the ADR decided
  on a deferred `Rendered` value instead. When an AC names a type the ADR
  later reshapes, grade against the ADR's shape and say so explicitly in
  the verdict table — the issue itself pointed at the ADR as the settling
  place, so this is met, not partial.
- The plan's Non-Goals named a follow-up ("Rendered: render straight into
  the response ByteBuffer", `area:view`/`kind:chore`) and the reworded
  `Template.renderedHTML` doc calls it "a follow-up, not yet built" — it was
  not filed (same pattern as PR #46's `Layouts.<Name>`). Always grep the
  plan for "file a follow-up" and check `gh issue list`.
- `docs/PRD.md` §4.3 still shows `some ResponseEncodable` and
  `try render(...)`; ADR 0006 is `some AsyncResponseEncodable`, non-throwing
  `render`. Expect #12's generated controller to be judged against the ADR,
  not the PRD sketch.

**How to apply:** #12's review (PR #53) confirmed the generated controller
matches the ADR shape *plus* `import Vapor`; that check is done, the
remaining generator lessons live in [[cumulus-generator-probes]]. On the routes ADR,
`Controller` gaining any requirement needs its own ADR line (ADR 0006
"Decided edges"). Related: [[cumulus-review-workflow]],
[[cumulus-build-plugin-probes]].
