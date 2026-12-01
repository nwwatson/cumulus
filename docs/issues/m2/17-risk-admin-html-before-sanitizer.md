---
title: "Risk: storing admin-authored post HTML before the sanitizer (#16) exists"
labels: [complexity:high, area:view, kind:risk]
depends_on: []
---
## Milestone & why now
M2. Writing a post means storing an HTML body that public pages render
as `SafeHTML` (`Sources/CumulusView/SafeHTML.swift` re-trusts on decode).
In M1 every body came from the seeds, or from Rails' already-sanitized
Action Text through the importer, so nothing new crossed the boundary.

In M2 the admin types it. PLAN.md's standing risk #16 (an allowlist
sanitizer, "the entire XSS boundary", `needs-adr`) is scheduled
"before M5 stores user rich text". M2 doesn't store *untrusted* rich
text, but it does store rich text from a browser form under a cookie
session. Prose sanitizes Action Text on render regardless of who wrote
it.

## App-developer API
None. This issue decides one of the following, and records the
decision in #16 and in draft 20:
- **(a) Trust admin HTML in M2.** Admins are trusted authors, every
  admin write is behind auth and CSRF (12), and #16 stays M5. The risk
  accepted: a compromised admin session or a pasted payload becomes
  stored XSS on public pages.
- **(b) Pull #16 into M2** and sanitize on save.
- **(c) Store a non-HTML source in M2** (markdown or a plain
  textarea), rendered by app code into escaped HTML. This defers the
  rich-text question, but there is no Swift markdown package in the
  dependency graph (prime directive 3), so it is hand-rolled or a new
  dependency with an ADR.

## Rails analogue / deliberate divergence
Action Text's `sanitize` on render, with Rails::HTML5::SafeListSanitizer.

## Acceptance Criteria
- [ ] The decision is recorded as a comment on #16 and in draft 20's
      issue body, with the risk accepted spelled out and an owner
      milestone for revisiting it.
- [ ] If (b), #16 moves to the M2 ledger and draft 20 depends on it.
- [ ] If (a), a test in prose-swift pins that admin-authored bodies
      are only reachable through the authenticated, CSRF-protected
      update path. No other write path for post bodies exists.
- [ ] If (c), the dependency or hand-rolled renderer gets its own
      issue, and its own ADR if a dependency is involved.

## Tests
Depends on the decision.

## Out of scope
Implementing the sanitizer (that is #16 itself).
