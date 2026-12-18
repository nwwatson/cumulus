---
name: cumulus-paste-embeds-port-probes
description: Review of #452 (prose-swift #74, X/YouTube paste embeds, oEmbed) — no Blocking; URL host-check probe recipe, redirect default, dup-key error type, suite timing baseline
metadata:
  type: project
---

#452 (prose-swift #74 + ledger cumulus #596), reviewed 2026-12-18: no Blocking.

Probes worth repeating on any port that validates a user URL's host with Foundation:

- **`URL(string:)` host vs browser host.** Foundation percent-encodes invalid
  characters before parsing, so `https://evil.example\@x.com/a` has host `x.com`;
  WHATWG (browsers, `node -e 'new URL(...)'`) reads host `evil.example`. A
  "host must be X" check built on `URL(string:)` is bypassed for any link later
  rendered as an `href`. Scratch `swift probe.swift` replica of the function plus
  a Node cross-check takes two minutes. Fix direction:
  `URL(string:encodingInvalidCharacters: false)` or refuse `\`/whitespace.
- **AsyncHTTPClient follows 5 redirects by default** and Vapor's `Client` has no
  per-request switch; a `StubClient` 301 row passes without proving anything
  about production. Grade as doc wording, not SSRF, when the host is a constant
  and input is only a query value.
- **Unique single-field index refusal on `create` is `ValidationFailed<M>` on
  the field**, not `InsertFailed` (`Model+Write.swift` `duplicateKeyFailure`).
  Plans keep citing `InsertFailed` from `insert` call sites.

**Why:** the implementer flagged the error type and a 95–166 s suite time as open
questions; both resolved by reading and one quiet run.

**How to apply:** a serialized Mongo suite built on the `…TestDatabase.withApp`
pattern (per-test in-process `App db prepare`, 23 helpers share it) runs in
about 3 s quiet (first test ~1 s, rest 0.1–0.2 s). Long times under the full
gate are contention; only call it a flake risk if the suite has sleeps, time
limits or real timeouts. A manual check done with synthetic `ClipboardEvent`s
cannot show that a non-matching paste is left alone; ask for one real paste.

Related: [[cumulus-api-token-port-probes]], [[cumulus-review-workflow]].
