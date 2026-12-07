---
name: cumulus-design-adr-review
description: How to review a design-only PR (ADR + checklist tick, no code) such as PR #223 for #200 (ADR 0027 forms) — what to verify against source, the stub typecheck recipe for ADR Swift samples, and the gaps that recur
metadata:
  type: project
---

PR #223 (#200, ADR 0027: CRUD routes, router `_method`, `req.form`,
`FormOutcome`) reviewed 2026-12-02: nothing blocking, every factual claim
held. A design PR has no tests, so the review is claim-by-claim.

**Verify from source, all cheap greps:**
- Vendored Turbo (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`,
  one minified line): banner for the version; `grep -o '.\{300\}<phrase>.\{200\}'`
  for behaviour. 8.0.23 has zero `_method`; Drive submissions pass
  `mustRedirect` true, frame submissions do not.
- Vapor at the pinned tag is in `.build/checkouts/vapor` (`git describe`):
  `Routes.swift` (16kb), `Redirect.swift` (`.normal` = 303),
  `DefaultResponder.respond` (route chosen before the middleware-wrapped
  responder), `URLEncodedFormDecoder.swift` (`values.last`, `boolFlags`
  makes an absent Bool false, `decodeNil(forKey:)` is key-absence only).
- Prose Rails: `config/routes.rb`, the named controllers,
  `config/application.rb` for `time_zone`.

**ADR Swift samples:** a self-contained stub file (no Vapor) copying the
initializer shapes from `Sources/CumulusCore/Routing`, plus the ADR's
controllers pasted with app types stubbed, then `swiftc -swift-version 6
-warnings-as-errors -typecheck` and a `-D NEG` file for the claimed
compile error. Seconds, no package build. Check mutating-ness of ODM
calls against `Sources/CumulusData/Model+Write.swift` (`delete` is
non-mutating, so chaining it on `find(...)` compiles).

**Gaps that recur in design ADRs (non-blocking, but only fixable before
merge because ADRs are never edited):**
- A forecast in an older accepted ADR is quietly contradicted (0010 §2
  said M2 admin resources take `ObjectId`/`id`; 0027 uses slug). Ask for
  one sentence naming the correction.
- Downstream issue bodies keep the superseded sketch (helper names,
  parameter shapes) in their *acceptance criteria*; ask for the issue
  bodies to be edited when `needs-adr` comes off.
- Work split across two implementing issues leaves a type half in each
  (`FormOutcome` type in #207, its responses in #208).
- "Each with a rejected alternative" is met per decision, but
  sub-decisions (helper spelling, multipart rules) carry none.
- `Closes #N` with an "after merge" label step: see
  [[cumulus-doc-contract-review]].

**Round 2 (head b479e88, same day): still nothing blocking; two new Should
Fix the first pass missed.**
- **Stub the templates honestly.** `@template` props are `let` with no
  defaults (`ParseError.propDefaultValueUnsupported`; only `children` and
  named `Slot?` get one). A stub with defaulted inits hides a sample that
  calls one template with two argument lists (`AdminPostsNew(post:)` and
  `AdminPostsNew(post:errors:)`). Typecheck twice: `-D DEFAULTS` and
  without.
- **A contract added to answer a review item needs its own source check.**
  "Multipart follows the same rules" was added pre-merge; multipart-kit
  4.7.1 (`.build/checkouts/multipart-kit`) disagrees on three: `Bool` is
  `Bool(String)` so only `true`/`false` (URL-encoded takes `1`/`0`/`on`),
  an absent key is `keyNotFound` even for `Bool`, `decodeNil` is always
  false, and `Date` has no part conversion or strategy (decodes a Double
  as seconds since 2001). A duplicate name does keep the last part.
- Status-line precedent for a partial correction: ADR 0023 writes
  "amends 0013 §3 (does not supersede it)".
- awk-slicing ADR code blocks into a file: skip the fence line and prepend
  `import Foundation`; stub route values need `: Sendable` to be `static let`.

**PR #224 (#201, ADR 0028 "forms are plain HTML"), round 3 at ce5d1ee,
2026-12-02: nothing blocking; every factual claim held.** Recipe that
verified the template samples for real instead of by eye (about a minute):
- `sed -n A,Bp` each ADR code block into `v/<dir>/<name>.html`, run
  `.build/debug/cumulus-template-compiler in.html out.swift <view-path>`
  (struct name comes from the view path; `components/` is dropped), build
  the real CumulusView with `-emit-module -emit-library`, add a stubs file
  (Post/Category/ObjectID/Routes/`extension RenderContext { var
  csrfTokenField }`), then `swiftc -warnings-as-errors … -o run` and run
  with `DYLD_LIBRARY_PATH=out`. Rendered output shows the textarea
  newline, `value=""` for a nil date, escaping, ` selected `.
- Cross-module extension-member claims: three-file probe (Core module with
  `extension Date`, a file that imports it, a template that does not) plus
  `-enable-upcoming-feature MemberImportVisibility` for the negative.
- Turbo CSRF: `grep -o "function getCookieValue.\{300\}"` shows
  `startsWith`; the header is set in `FormSubmission.prepareRequest` only.
- PR-body gate claims are checkable: run `bin/check` in the background
  (about 5 min) and `grep -c 'MongoDB unreachable'` the log (85 on this
  date with Mongo down); `nc -z localhost 27017` for Mongo state.
- **A helper target promoted to a product drags its other public names
  along.** ADR 0028 publishes CumulusTesting for `RenderedForm`;
  `TestDatabase.url` defaults to `cumulus_test` and prose-swift already
  has its own `enum TestDatabase` (shadows silently). Ask what the
  already-public names mean to an app, not only whether they clash.
- Check sibling issues the PR body does *not* list (#216, #217 here) and
  the epic's own tick boxes; `docs/issues/m<n>/NN-*.md` drafts are frozen
  at expansion and are not expected to track ADRs.
- `swift format lint --strict` does not flag an over-long `///` line
  (lineLength 110); use `awk 'length>110'` on touched Swift files.

**PR #226 (#202, ADR 0029 sessions/flash/auth), fdeab5f, 2026-12-03:
nothing blocking; samples typecheck against stubs; the author's probe log
(`scratchpad/probe.log`) backs every Evidence line.** What paid off:
- **Grep Prose for the "only X" claim.** "notice and alert, the only two
  Prose uses" is false: `flash[:raw_token]` (api_tokens) and
  `flash[:raw_secret]` (webhooks), both M5. The issue body said it first;
  issue-transcribed facts are the weak sentences (same as #150).
- **Ask what a fresh `cumulus new` app has.** The generator ADR says "edits
  no existing file, prints the lines", while generated controllers name
  `Routes.adminRoot`/`adminSession`; the template's `Routes` has no statics
  at all, so #212's "generate then build" AC cannot hold without an
  `extension Routes` file or a harness that applies the printed lines.
- **App model names vs Vapor in *test* files.** `struct Session` in the app
  shadows `Vapor.Session` inside the app module, but `@testable import App`
  plus VaporTesting (re-exports Vapor) makes bare `Session` ambiguous
  (three-file swiftc probe, 10 s). Generated tests must write `App.Session`.
- **A trap is a process exit.** Any design that leaves a route outside the
  filter that sets a `RequestLocal` (sign-out outside
  `RequireAuthentication`, as in Prose) needs the helper's body in the ADR;
  the Rails port (`Current.session.destroy`) is a `fatalError` any visitor
  can reach.
- **"Every route in the table" vs ADR 0027's override handler**, which is
  "not a row in `routeTable`": per-route rules (CSRF, filters) must name it.
- **Signing specs:** ask for the canonical form (delimiter or per-name
  key) whenever an ADR says "HMAC over name and value".
- Source facts confirmed for reuse: Vapor `@_exported import Crypto` (HMAC,
  HKDF need no new dependency); default middleware is RouteLogging then
  Error, `.beginning` exists; `req.password.async` is thread-pool +
  EventLoopFuture; default bcrypt cost 12; `bcrypt.c` caps at 72;
  HEAD falls through to the GET route; `Environment.detect` defaults to
  development when `--env`/`VAPOR_ENV` are absent (the template Dockerfile
  sets both); ErrorMiddleware bodies are JSON, and Turbo 8.0.23 renders
  nothing for a non-HTML 4xx form response; activemodel 8.1 rejects
  passwords over 72 bytes (`secure_password.rb`, mise ruby gems dir).
- Stale-text greps that hit: `req.identity` in the conventions skill
  (line ~148) and PRD §4.3's sample; downstream issue bodies (#210
  "per-session", `app.cumulus.csrf`; #212 `Authenticate` filter).

Related: [[cumulus-doc-contract-review]], [[cumulus-routes-dsl-probes]].
