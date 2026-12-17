# Issue #548: Gap: FormOutcome cannot redirect back to the Referer (redirect_back fallback_location:), found planning #471

## Understanding

Prose's `HandlesController#update` answers, without JavaScript,
`redirect_back fallback_location: root_path, notice: …`
(`prose-rails/app/controllers/handles_controller.rb:8,13`, the only
`redirect_back` in Prose). Cumulus has no spelling for it: `RoutePath.init`
is internal, `FormOutcome.redirect(toExternal:)` carries no flash, and
`Request.acceptsTurboStream` is internal.

The design is settled by **ADR 0089** (`docs/adr/0089-request-back-redirect.md`,
accepted 2026-12-17, already on this branch in commit `777fec8`). This plan
implements exactly its decisions 1–5:

```swift
extension Request {
    public func back(or fallback: RoutePath) -> RoutePath
}
```

It returns the `Referer`'s percent-encoded path (plus `?query`, fragment
dropped) when the `Referer` is an absolute `http`/`https` URL whose host
equals the `Host` header's host (no case, port ignored) and whose path
starts with `/` not followed by `/` or `\`; otherwise `fallback`. No
`FormOutcome` case is added: the result is a `RoutePath`, so it goes into
`.redirect(to:notice:alert:)`, its JSON twin and
`.stream(_:orRedirect:notice:alert:)` unchanged. Status stays 303.

The issue's acceptance criterion 1 ("redirect-back … with a stream twin") is
met by ADR 0089's composition, not by a new outcome. Criteria 2–4 are met by
the new method plus tests.

### Points the ADR leaves open, and the reading this plan uses

None of these contradicts the ADR. Each is the fail-closed reading, and each
is pinned by a test. They are listed so a reviewer can object to one without
re-deriving it.

1. **Which parser.** The ADR says "parses as an absolute URL" and does not
   name a parser. This plan uses
   `URLComponents(string:encodingInvalidCharacters: false)` (strict RFC 3986).
   Reason, probed on Swift 6.4 (macOS) and `swift:6.2-noble` with identical
   results for 56 inputs: the default (lenient) `URLComponents(string:)`
   rewrites `https://h/\evil.example` to path `/%5Cevil.example`, so rule 3's
   `\` test never sees a backslash and the value would be *followed*, against
   the ADR's Consequences line ("fallback for … `/\evil`"). Strict parsing
   returns `nil` for it (and for a raw space, tab, CR/LF, NUL, non-ASCII, a
   bare `%`, `%zz`), which is the ADR's "malformed ⇒ fallback".
   **Cost:** strict parsing also returns `nil` for raw `[`, `]`, `|`, `^`,
   `\` anywhere, including the query, so a Referer such as
   `https://h/a?x[]=1` gets the fallback. Ruby's `URI()` (what Rails uses;
   probed on Ruby 4.0.10) accepts those in a query, so here Cumulus is a
   little stricter than Rails. Browsers percent-encode `[` `]` in form
   submissions, so this only affects hand-written links. It is "safe, only
   less helpful", the trade the ADR already accepts for proxies.
2. **"Exactly one usable `Referer` header"** is read as
   `request.headers[.referer].count == 1` (header lines, not comma-split:
   a URL may contain commas, so never use `headers[canonicalForm:]`). Two
   `Referer` lines give the fallback even when they are equal.
3. **`Host`.** Exactly one `Host` header line; zero or several give the
   fallback. Its host is: for a value starting with `[`, everything through
   the first `]` (no `]` ⇒ fallback); otherwise everything before the first
   `:`. What follows is ignored ("ignoring any port"; it is not validated).
   An empty host gives the fallback (otherwise `Referer: https:///x` with
   `Host:` empty would match).
4. **Host comparison** uses `URLComponents.encodedHost` (not `.host`), both
   sides lowercased. `.host` IDNA-decodes (`xn--bcher-kva.example` →
   `bücher.example`) and would never equal the punycode a browser sends in
   `Host`. IPv6 literals keep their brackets on both sides (`[::1]`).
5. **An empty query** (`/a?`) is dropped: the result is `/a`. "`?query` when
   there is one."
6. **The path is `percentEncodedPath`, never `.path`.** `.path` decodes
   `/%2Fevil.example` to `//evil.example`. This is the one mistake that
   would turn the method into an open redirect; a test pins it.
7. Rule 3's `\` arm cannot be reached once parsing is strict (a `\` is a
   parse failure). Keep the check anyway, as the ADR writes it; the test
   pins the outcome (`/\evil` ⇒ fallback), not the branch.

Differences from Rails that follow from the ADR (not from this plan), for the
doc comment: Rails follows a *relative* `Referer` (`/x`); ADR 0089 rule 1
requires an absolute URL, so here it is the fallback. Rails compares hosts
with `==`; the ADR compares without case.

## Milestone

**M5** (docs/PRD.md §5, "Rails Prose can be turned off"), track E. The Prose
need: #471 (reader handles) criterion 3, the HTML fallback of
`HandlesController#update`, which "redirects back with a notice or alert".
#548 blocks that half of #471.

## ADR Coverage

**ADR 0089** (accepted) covers the whole new surface: `Request.back(or:)`
and the widened `RoutePath` contract. It extends ADR 0027 (`FormOutcome`)
and ADR 0063 (stream outcome) and narrows ADR 0032's redirect-back rejection
to the form-token failure page. No further `/design-api` run is needed. The
seven open points above are implementation readings inside the ADR's rules;
if the reviewer wants the lenient parser instead (point 1), that is a
one-line ADR 0089 clarification, not a new ADR.

## Files to Touch

- `Sources/CumulusCore/Routing/Request+Back.swift` — **new.** `extension
  Request { public func back(or fallback: RoutePath) -> RoutePath }` and its
  private helpers (the `Host` header's host; the Referer check). Imports
  `Vapor` (and `Foundation` for `URLComponents` if `Vapor`'s re-export does
  not suffice under the repo's import-visibility warnings; `FormOutcome.swift`
  uses `URL` with only `import Vapor`, so start without it).
- `Sources/CumulusCore/Routing/RoutePath.swift` — doc comment only (ADR
  decision 5): a `RoutePath` is built by a route value's helper **or
  returned by `Request.back(or:)`**; either way it is an origin-relative
  path. `init` stays internal. No code change.
- `Sources/CumulusCore/FormOutcome.swift` — doc comments only: one sentence
  on `redirect(to:notice:alert:)` and one on
  `stream(_:orRedirect:notice:alert:)` naming
  `req.back(or: Routes.root.path())` as the way to go back to the page the
  form was on (Rails `redirect_back`). No code change.
- `Tests/CumulusCoreTests/RequestBackTests.swift` — **new.** The suite
  described under Test Strategy (`@testable import CumulusCore`, private
  stub controller and routes, as `OffSiteRedirectTests.swift` does).
- `Tests/CumulusCoreTests/RequestBackPublicTests.swift` — **new**, small.
  Imports `CumulusCore` **without** `@testable` (as
  `RenderedTurboStreamsTests.swift` does) and calls `req.back(or:)` with a
  path from a public route value, proving the method is `public` and that
  the ADR's app spelling compiles.
- `.claude/skills/cumulus-conventions/SKILL.md` — the `FormOutcome` bullet
  (around line 640, "`create`, `update` and `destroy` return `FormOutcome`…")
  gains the redirect-back spelling and its rule in two or three lines. This
  file is the app-developer doc that lists redirect spellings; nothing else
  does (the generated app's README and `Sources/cumulus` templates do not).
- `docs/issues/m5/README.md` — add a ticked box for #548 in "Progress —
  suggested order of work", Wave 2, after the `#537` line, in the house
  form: `- [x] #548 — Gap: \`FormOutcome\` cannot redirect back to the
  \`Referer\` (found planning #471; blocks the "back" half of #471) — ADR
  0089`. Added and ticked in the same PR that builds it (CLAUDE.md
  Workflow).

Not touched: `Sources/CumulusFixtures` (see Test Strategy),
`Sources/CumulusTesting`, `Package.swift`, any golden, `docs/adr/*`.

## Order of Operations

0. `git fetch` and confirm the branch `issue-548-redirect-back` still sits on
   `origin/master` plus `777fec8`; rebase if master moved. Confirm
   `docs/adr/0089-request-back-redirect.md` is present.
1. Write `Tests/CumulusCoreTests/RequestBackTests.swift`'s rule table first
   (the two parameterized tests under Test Strategy §1–2) against a stub
   `back(or:)`; see it fail.
2. Add `Sources/CumulusCore/Routing/Request+Back.swift`. The method, in this
   order, returning `fallback` at the first failure:
   1. `headers[.referer]` has exactly one value; `headers[.host]` has
      exactly one value, and its host (point 3) is non-empty.
   2. `URLComponents(string: referer, encodingInvalidCharacters: false)` is
      non-nil; `scheme?.lowercased()` is `http` or `https`.
   3. `encodedHost?.lowercased()` is non-empty and equals the `Host` host
      lowercased.
   4. `path = percentEncodedPath`, or `/` when empty. Its first byte is `/`
      and its second byte, if any, is neither `/` nor `\`.
   5. Result: `RoutePath(path)` or, when `percentEncodedQuery` is non-nil
      and non-empty, `RoutePath(path + "?" + query)`. The fragment is never
      read.
   Doc comment (`///`) must state: what it returns; the Rails analogue
   (`redirect_back fallback_location:` / `redirect_back_or_to` becomes
   `.redirect(to: req.back(or: fallback), notice: …)`); the three rules; that
   the result is a path only, so even a forged `Host` cannot send the
   browser off-site (the divergence from Rails, ADR 0089 decision 3); that a
   relative, malformed or repeated `Referer` gives the fallback; that behind
   a proxy that rewrites `Host` every reader gets the fallback; that an
   in-memory test request has no `Host` header, so a test must send `Host`
   and `Referer` itself; the ADR's `.stream(…, orRedirect: req.back(or:
   Routes.root.path()), notice: "Handle updated.")` example; and that in a
   GET action it is `req.redirect(to: req.back(or: …).description)` (Vapor's
   `redirect(to:)` takes a `String`).
   Verify: step 1's tests pass; `swift build` has no warning.
3. Add the outcome tests (Test Strategy §3–5) and
   `RequestBackPublicTests.swift`. Verify with
   `swift test --filter RequestBack`.
4. Doc comments in `RoutePath.swift` and `FormOutcome.swift`.
5. `SKILL.md` bullet.
6. `docs/issues/m5/README.md` box.
7. `swift format --in-place` on the new files, then the gate:
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27047/cumulus_test_471 /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 548 bin/check`.
   State the result in the PR body. The CLI generator does not change, so
   the `CUMULUS_GENERATOR_BUILD=1` run is not needed.
8. Linux proof (CI is disabled): in a `swift:6.2-noble` container on its
   native filesystem (copy the tree in with `git archive`, do not bind-mount
   the build), run `swift test --filter RequestBack` through
   `run-gated.sh`. The parser behaviour was already probed identical on both
   platforms; this run proves the suite itself. State the result in the PR
   body.

## Test Strategy

All Swift Testing, in `Tests/CumulusCoreTests`. No MongoDB, no goldens, no
generator. **No fixture route in `CumulusFixtures`:** the house pattern for
outcome behaviour is a private stub controller and `RouteDefinition` inside
the test file, run through `withCookieApp(routes:setup:)`
(`SignedCookiesTests.swift:46`), `addFormTokenPage(to:)` /
`formTokenBrowser(_:)` (`FormTokenTestSupport.swift`) and `TestBrowser`
(`OffSiteRedirectTests.swift` and `TurboStreamOutcomeTests.swift` are the
models to copy). A fixture route would move the fixture app's route-table
and page pins for no extra proof. Rules to keep from those files: concrete
return types only on stub actions (`some` over a test type hangs Swift 6.2.4
on Linux, #194); stub type names no other file in the target uses (prefix
them, e.g. `Back…`).

The in-memory tester adds **no `Host` header** (checked in Vapor's
`VaporTesting`), so every test sets `Host` and `Referer` explicitly.

Suite `RequestBackTests` (`@Suite("Request.back(or:)")`):

1. **`followsSameOriginReferer`** — parameterized over
   `(referer, host, expected)`; builds
   `Request(application:method:url:headers:on:)` directly (as
   `OffSiteRedirectTests.answer` does) and expects
   `req.back(or: RoutePath("/fallback")).description == expected`. All
   values below were produced by a scratch prototype of the rule on 6.4 and
   the parse on 6.2-noble:

   | Referer | Host | Result |
   |---|---|---|
   | `https://example.test/posts/a?page=2` | `example.test` | `/posts/a?page=2` |
   | `https://example.test/posts/a?page=2#c1` | `example.test` | `/posts/a?page=2` (fragment dropped) |
   | `https://example.test` | `example.test` | `/` |
   | `https://example.test?x=1` | `example.test` | `/?x=1` |
   | `HTTPS://EXAMPLE.Test/x` | `example.test` | `/x` |
   | `http://example.test/x` | `example.test` | `/x` |
   | `https://example.test:8443/x` | `example.test` | `/x` (Referer port ignored) |
   | `https://example.test/x` | `Example.TEST:8080` | `/x` (Host port and case ignored) |
   | `http://127.0.0.1:8080/x` | `127.0.0.1:9090` | `/x` |
   | `http://[::1]:8080/x` | `[::1]:8080` | `/x` |
   | `http://[::1]/x` | `[::1]` | `/x` |
   | `https://xn--bcher-kva.example/x` | `xn--bcher-kva.example` | `/x` (kills `.host` in place of `encodedHost`) |
   | `https://user:pw@example.test/x` | `example.test` | `/x` (userinfo never reaches the result) |
   | `https://example.test/a%20b?q=%2F%3D&r=a+b` | `example.test` | `/a%20b?q=%2F%3D&r=a+b` (verbatim, not re-encoded) |
   | `https://example.test/%2Fevil.example` | `example.test` | `/%2Fevil.example` (kills `.path` in place of `percentEncodedPath`) |
   | `https://example.test/%5Cevil.example` | `example.test` | `/%5Cevil.example` |
   | `https://example.test/./a/../b` | `example.test` | `/./a/../b` (not normalized) |
   | `https://example.test/a?` | `example.test` | `/a` |
   | `https://example.test/a#` | `example.test` | `/a` |

2. **`fallsBack`** — parameterized over `(referers: [String], hosts: [String])`,
   each expecting exactly `/fallback`:
   - no `Referer`; empty `Referer`; relative `/x`; `x`;
   - scheme-relative `//evil.example/x` and `//example.test/x`;
   - other host `https://evil.example/x`; suffix and prefix look-alikes
     `https://example.test.evil.example/x`, `https://evilexample.test/x`;
     trailing dot `https://example.test./x`;
   - userinfo tricks `https://victim@evil.example/`,
     `https://example.test@evil.example/x`,
     `https://example.test\@evil.example/x`;
   - path rule: `https://example.test//evil.example/x`,
     `https://example.test/\evil.example`;
   - schemes: `javascript:alert(1)`, `JavaScript://example.test/%0aalert(1)`
     (right host, wrong scheme), `data:text/html,x`, `ftp://example.test/x`;
   - no authority: `https:/x`, `https:x`, `https:///x`; and `https:///x`
     with `Host` empty (the empty-host guard);
   - malformed under strict parsing: `https://example.test/a b`,
     `https://example.test/\t/evil.example` (a browser strips tabs, so this
     must never be echoed raw), `https://example.test/a\r\nSet-Cookie:x`,
     `https://example.test/café`, `https://example.test/%zz`,
     `https://example.test/a?x[]=1`, a leading space,
     `https://example.test:notaport/x`;
   - two `Referer` lines, different and identical;
   - `Host`: absent; two lines; `internal:8080` against a Referer for
     `example.test` (the proxy case; `withCookieApp` sets
     `app.cumulus.baseURL` to `https://example.test`, so this also pins that
     the base URL's host is **not** consulted); `:8080`; `[::1` (unclosed).

   Every row required by ADR 0089's Consequences and by the issue's
   criterion 2 is in these two tables (`//evil.example`, absolute other
   host, `/\evil`, `javascript:`, absent, malformed).

3. **`flashSurvivesTheRedirectBack`** (criterion 3) — stub `create` returns
   `.redirect(to: req.back(or: RoutePath("/fallback")), notice: "Handle updated.")`.
   POST with `formTokenBrowser` headers plus `Host: example.test` and
   `Referer: https://example.test/page?tab=2`: status 303, `Location`
   exactly `/page?tab=2`, one `flash=` `Set-Cookie`. Absorb, then
   `GET /page` renders `notice=Handle updated. alert=-` (a landing template
   like `CheckoutLandingPage`). A second case with `alert:` and an off-site
   `Referer`: `Location` is `/fallback` and the alert still arrives.

4. **`turboRequestGetsTheStream`** (criterion 4) — stub returns
   `.stream(.replace("handle_form", <row>), orRedirect: req.back(or: RoutePath("/fallback")), notice: "Handle updated.")`.
   With `browser.turboStreamHeaders` plus `Host`/`Referer`: 200,
   `contentType == .turboStream`, the stream markup in the body, no
   `Location`, no `flash=` cookie. The same request with `browser.headers`:
   303 to the Referer's path with the flash cookie. One more with an
   off-site `Referer` and `browser.headers`: 303 to `/fallback`.

5. **`forgedHostCannotLeaveTheSite`** — `Host: evil.example`,
   `Referer: https://evil.example/x`: the answer is 303 with `Location`
   exactly `/x`; assert it starts with `/`, its second character is not `/`
   or `\`, and it contains no `evil.example`. This is ADR decision 3's
   claim as a test.

Suite `RequestBackPublicTests` (plain `import CumulusCore`): one test that
declares a small public-API route value (`Root(...)` or `Get(...)` in a
`RouteDefinition`), builds a `Request` with a same-host `Referer`, and
expects `req.back(or: <route>.path())` to return the Referer's path. It
fails to compile if `back(or:)` is not `public`.

**Existing tests and goldens:** none change. No golden is involved (no
template-compiler behaviour). `RoutePath`'s code is untouched, so
`RoutePathTests` stays as is. If any CumulusCore public-surface pin exists
that lists `Request` extension members, add `back(or:)` to it; a grep on
this branch found none.

Mutants the tables must kill (check each by hand once, then restore):
`.path` for `percentEncodedPath`; `.host` for `encodedHost`; lenient
`URLComponents(string:)`; dropping the scheme check; dropping the `//`
check; `hasSuffix`/`contains` for host equality; `first` for "exactly one"
on `Referer` and on `Host`; dropping the empty-host guard; keeping the
fragment.

## Non-Goals

- **No new `FormOutcome` case** (`redirectBack`, `orRedirectBack`) and no
  change to `FormOutcome.encodeResponse`. ADR 0089 rejected them.
- **No public `RoutePath.init`** and no `RoutePath(referer:)`.
- **Not making `Request.acceptsTurboStream` public.**
- **Not consulting `app.cumulus.baseURL`** (or `X-Forwarded-Host`, or
  `TrustedProxies`) for the host match. ADR 0089 defers it until a
  deployment needs it.
- **No `Origin` header check, no scheme match** between the Referer and the
  request, **no path normalization** (dot segments stay), **no check that
  the path is a route** the app serves.
- **No `Request.redirect(to: RoutePath)` overload.** A GET action writes
  `.description`. File a follow-up if a Prose page needs it.
- **No `TestBrowser` change** (a `referer:`/`host:` helper). Tests add the
  two headers by hand; propose a follow-up only if #471's port tests repeat
  it often.
- **No live-server (`.running(port: 0)`) test.** The explicit `Host` rows
  cover the port case, and the live tester's HTTP client may follow the 303.
- **No edit to ADR 0032, 0027, 0063 or 0089**, and no "pointer note" in
  them; ADR 0089's status line already records the relationship.
- **No prose-swift change.** #471 adopts the method in its own PR.
- **No fixture route** in `CumulusFixtures`.

## Risks

- **Parser choice (Understanding, point 1).** If review prefers following
  Referers with raw `[]|^\` in the query, the change is: lenient
  `URLComponents(string:)` plus a raw-string guard that refuses a `\` before
  the first `?` or `#`; the `fallsBack` rows for `?x[]=1`, a space, a tab,
  CR/LF and `café` then move to the "followed, percent-encoded" table
  (`/a?x%5B%5D=1`, `/a%20b`, `/%09/evil.example`, `/a%0D%0ASet-Cookie:x`,
  `/caf%C3%A9`, all probed). Do not make that change without the reviewer
  asking: strict is the fail-closed reading.
- **Foundation drift.** The plan relies on
  `URLComponents(string:encodingInvalidCharacters: false)` and
  `encodedHost` behaving the same on macOS 15+ and swift-corelibs on Linux.
  They do on 6.4 and 6.2-noble (probed); the two tables are the tripwire for
  a future toolchain. `Package.swift` declares `.macOS(.v15)`, so both APIs
  (macOS 14 / 13) need no availability guard.
- **Warnings are errors.** A new `import Foundation` beside `import Vapor`
  can trip the import-visibility warnings this repo has met before (#362,
  #537). Build first with `import Vapor` only.
- **Tests without `Host`.** Any existing or future in-memory request test
  (prose-swift's included) has no `Host` header and therefore always gets
  the fallback. That is correct behaviour but will surprise #471's port
  tests; the doc comment and the SKILL.md line say so.
- **The Referer may not be a GET page.** After a native (no-Turbo) 422, the
  browser's URL is the form's POST target; a later submit sends that as
  `Referer`, and the 303 lands on a path that may answer 404 for GET. Rails
  behaves the same. Out of scope; note it in the PR body.
- **`/.//x`-style paths** are followed verbatim. A browser resolves
  `Location: /.//evil.example` to `//evil.example` *as a path on the same
  origin* (the authority is already fixed), so it is not an off-site
  redirect; it is simply a 404.
- **Parallel sessions.** `docs/issues/m5/README.md` and `SKILL.md` are
  edited by other M5 sessions; expect a merge conflict on those lines and
  resolve by keeping both.

## Complexity Assessment

**low** — one new 40-line file with a pure function over two headers, doc
comments, and one test file; the design is fixed by ADR 0089 and the parser
behaviour is already probed on both platforms. The label `complexity:high`
reflected the undesigned API; with the ADR accepted, only the security test
table needs care.

## Amendment 2026-12-17: review fixes (owner-approved)

From the review on PR #555. These are comment and doc-comment changes only; behaviour and tests do not change.

1. In `Request+Back.swift`, the `///` rule 1 says that a `Referer` with a raw `[`, `]`, `|`, `^` or `\` in the path or query is not followed: strict parsing refuses it. Example: a hand-written link such as `?tag[]=a`. Links built with `RoutePath.query(_:)`, and GET forms, are percent-encoded and unaffected.
2. A `//` comment on the first-byte guard and the `\` arm of the path check marks them as deliberate defence in depth. Strict parsing already refuses a raw `\`, but they stay in case the parser changes.
