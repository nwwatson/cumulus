---
name: cumulus-activitypub-port-probes
description: Review of #473 (prose-swift ActivityPub port, three phases) — the try?-probing Codable JSON value finding, the standalone parser probe recipe, which inbox tests are vacuous, and the round-2 hand-parser checks (differential fuzz, key-id prefix binding)
metadata:
  type: project
---

#473 (prose-swift `issue-473-activitypub`, PR #61 for phase A, ledger PR
cumulus#553), reviewed 2026-12-17: one Blocking, in the inbox.

**The finding.** An app-level `JSONValue: Codable` that finds a value's kind
with `try? container.decode(Bool/Double/String/[…])` costs time per value in
proportion to nesting depth (each failed try builds a `DecodingError` with
the coding path). `JSONDecoder` allows 512 levels. A 256 KB deep-then-wide
body took 8.6 s on Linux 6.2 and minutes on macOS; 300 to 500 nested arrays
overflow a 512 KB Swift concurrency thread on macOS (SIGBUS), but not on
Linux (8 MB stacks). A "600 nested arrays" test proves nothing: the decoder
refuses over 512 before the recursion starts.

**Why:** the parser runs on an unauthenticated body before the signature
check, and #464 (MCP) plans to reuse the same type.

**How to apply:** for any schema-less JSON type fed untrusted bytes, copy
the one file to the scratchpad with a `main.swift` and time depth 1, 32 and
500 with about 86,000 small values, and 300/500/512 empty nested arrays
inside `Task.detached`. Use `setvbuf(stdout, nil, _IONBF, 0)` or a crash
hides all output. Run the same two files in `swift:6.2-noble` with a
read-only mount. This needs no edit in the repo.

Other things that held up or recur:

- Hand-written JSON goldens matched the Ruby serializers key by key; the
  only divergences were the two the fixture README states.
- Re-verify an OpenSSL signature fixture with the CLI itself (`openssl dgst
  -sha256 -verify`, and `-sigopt rsa_padding_mode:pss` for the PSS file).
- Inbox-level "is 401" rows are often vacuous because the request fails for
  another reason (wrong signer, non-actor document). Ask of each: with the
  named check removed, what would the status be? The unit suite usually
  holds the real pin, by error identity or message.
- A non-unique `keyID` cache lookup (inherited from Prose) lets one actor
  publish another's key id and shadow it: denial of delivery, not
  impersonation, because the verified actor is the row's `uri`.
- `StartFormToken` only issues the cookie; non-GET routes check the token
  themselves, so a wrapper that skips it cannot skip CSRF.

**Round 2 (same day, `b25c24e` over `6cb459b`): clean, no Blocking.** The fix
was a hand-written byte parser with a depth cap of 100. What the re-review
used, worth repeating for any hand parser:

- Differential fuzz against `JSONSerialization` (mutate a few seed
  documents, 1.5 M runs takes seconds). Read only the direction "ours
  accepts, Foundation refuses"; the other direction is Foundation's
  leniency and differs by platform (macOS takes trailing commas and invalid
  UTF-8, Linux takes NUL bytes).
- `[String: JSONValue]` keys compare by canonical equivalence (`"\u212A"`
  equals `"K"`), and so do `==` and `hasPrefix` on ids. Check whether any
  security comparison depends on it; here it did not, because the Mongo
  lookup is by bytes and the host still resolves to the victim's.
- Prefix binding of a key id to its actor id (`id`, `id#…`, `id/…`): list
  the prefixes of the victim's key id that end before `#` or `/` and ask
  which host each resolves to. All were the victim's.
- A time bound placed around a whole request (Mongo, HTTP) instead of the
  parse is a flake risk under a loaded gate; filed as a nit.
- `range-diff old-base..old-tip new-base..new-tip` is the right first read
  for a fix round that was also rebased.

Related: [[cumulus-webhook-signature-probes]], [[cumulus-review-workflow]].
