---
name: url-parsing-and-referer-facts
description: Probed URLComponents facts (strict vs lenient, encodedHost, IPv6 brackets, identical on 6.4 macOS and 6.2-noble), Ruby URI() comparison, Rails redirect_back host rule, and Vapor in-memory requests having no Host header — for any plan that parses a URL from request input (found planning #548, 2026-12-17)
metadata:
  type: project
---

Probed 2026-12-17 on Swift 6.4 (macOS) and `swift:6.2-noble`; 56 inputs gave
byte-identical results on both, in both modes.

- **Lenient `URLComponents(string:)` rewrites, it does not refuse.** `\` →
  `%5C`, space → `%20`, tab → `%09`, CR/LF → `%0D%0A`, NUL → `%00`, non-ASCII
  → UTF-8 percent bytes, bare `%` → `%25`, `[ ] | ^` → encoded. So a rule
  like "path must not start `/\`" can never fire after a lenient parse.
  `https://a\@evil/x` parses with host `evil`.
- **Strict `URLComponents(string:encodingInvalidCharacters: false)`** returns
  nil for all of those, **including raw `[ ] | \ ^` in the query**. Ruby's
  `URI()` (4.0.10, probed) raises for them in the path but accepts them in
  the query, so strict Swift is stricter than Rails there (corrects the
  blanket "strict = Ruby URI.parse" in
  [[port-request-tracking-facts]]).
- `.host` IDNA-decodes (`xn--bcher-kva.example` → `bücher.example`);
  `.encodedHost` keeps punycode; `.percentEncodedHost` gives
  `b%C3%BCcher.example`. Compare against a `Host` header with `encodedHost`.
- IPv6: `.host` and `.encodedHost` are `[::1]` **with brackets**, both
  platforms. Host case is kept as written (lowercase it yourself).
- `https:///x` has host `""` (not nil); `https:/x` and `https:x` have nil
  host; `//h/x` has nil scheme and host `h`; `https://h` has path `""`;
  `/a?` has query `""`; `.path` decodes `%2F` (use `percentEncodedPath`).
- **Vapor's in-memory tester adds no `Host` header** and `Request(application:…)`
  has none; a test that depends on `Host` sets it. `headers[.referer]` is one
  entry per header line (do not use `canonicalForm`, URLs hold commas).
- Rails 8.1 `_url_host_allowed?` (actionpack `redirecting.rb:305`):
  `URI(url).host == request.host`, a nil host passes when the string starts
  `/` and not `//` (so a relative Referer is followed), `URI::Error` ⇒ false.
  The gem source is readable under
  `~/.local/share/mise/installs/ruby/4.0.10/lib/ruby/gems/4.0.0/gems/`.
- House pattern for outcome tests: private stub controller + `RouteDefinition`
  in the CumulusCoreTests file, `withCookieApp`, `formTokenBrowser`; a plain
  (non-`@testable`) import file in the same target proves `public`.
  A new CumulusFixtures route is not needed and moves fixture pins.

**Why:** ADR 0089 named rules but no parser; the parser decides whether the
rules can fire.
**How to apply:** when an ADR says "parses as a URL" on request input, name
the parser mode in the plan and list what it refuses that browsers send.
