# Issue #482: Core: an off-site 303 from a form action — `FormOutcome.redirect(toExternal:)` for Stripe Checkout

Planned against `origin/master` b3a0b40 (2026-12-16), which includes #439
(`WriteResponse`, `JSONResponse`, ADR 0081).

## Understanding

A form action can only redirect to an app path today: `FormOutcome`'s
redirect holds a `RoutePath` (`Sources/CumulusCore/FormOutcome.swift:37`,
`:65-69`). Prose's checkout is a POST that answers
`redirect_to session.url, allow_other_host: true`
(`prose-rails/app/controllers/memberships_controller.rb:26`), with a URL
taken from Stripe's API response. #459 (public memberships) is blocked
until a form action can say that.

ADR 0077 (accepted 2026-12-15) settles the API. This issue builds it, in
one source file, plus tests:

```swift
extension FormOutcome {
    public static func redirect(toExternal url: URL) throws(OffSiteRedirectRefused) -> FormOutcome
}

public struct OffSiteRedirectRefused: Error, Sendable, Equatable {
    public enum Reason: Sendable, Equatable { case scheme, noHost }
    public let url: URL
    public let reason: Reason
}
```

**How the target URL is constrained** (ADR 0077 decision 1; this is the
open-redirect and header-injection surface, so it is stated in full):

1. **Typed `URL` only.** The parameter is `Foundation.URL`. There is no
   `String` overload and none may be added: a form field or query value
   decodes as a `String`, so an app must write a visible conversion before
   it can redirect to request input. `.redirect(to:)` keeps taking only a
   `RoutePath`.
2. **Scheme is `http` or `https`, compared without case.** Anything else,
   including no scheme (a relative or scheme-relative reference), throws
   `OffSiteRedirectRefused` with `reason: .scheme`. `http` is allowed on
   purpose (a local stand-in for Stripe); an app that wants https only says
   so in its action, as #459 does.
3. **A non-empty host.** `url.host` is `nil` or `""` → `reason: .noHost`.
   The scheme is checked first, so a URL failing both reports `.scheme`.
4. **Refused at construction, by a typed throw.** The factory is
   `throws(OffSiteRedirectRefused)`. Nothing is validated at
   `encodeResponse` time. Uncaught, the error is an ordinary non-`Abort`
   error: a 500.
5. **`Location` is exactly `url.absoluteString`.** Not resolved against
   the request; query and fragment kept.
6. **CR/LF.** ADR 0077 names a check: confirm that a `URL` cannot put a raw
   CR or LF into `absoluteString`, and pin it with a test; only if either
   toolchain lets one through does the factory gain a third `Reason`.
   **Probed for this plan on both toolchains (Swift 6.4.4 macOS and
   6.2.4 `swift:6.2-noble`), with identical output:** no construction
   produced a control character in `absoluteString`. So **no third
   `Reason` is added**; the tests in Test Strategy pin the result. Probe
   results are listed under Risks so the implementer need not re-derive
   them.
7. **What the type does not promise.** `req.form` will decode a `URL`
   field, so a `URL` can still come from input. The doc comment must say
   the URL comes from the app or a server the app called, never from the
   request.

Other settled behaviour: always 303; no `notice:`/`alert:` parameters and
`req.flash` is not touched (decision 3); no `json:` overload, and a
JSON-preferring request gets the same 303 (decision 4); on a request
carrying Turbo's stream `Accept` the answer is still the 303 and one
`warning` is logged naming the `data-turbo="false"` fix, without the URL
(decision 2); the form-token check is unchanged (decision 6).

**Issue text that the ADR overrides.** The issue body's "Questions" and
its acceptance wording predate the ADR. Read them as the issue's own
"Changes from the accepted M5 ADRs" section says: "JSON twin as decided" =
the 303; "with Turbo on, lands off-site" = with `data-turbo="false"` on
the form. The first acceptance box (an accepted ADR) is already met.

**One thing to flag, not blocking.** `OffSiteRedirectRefused` carries the
refused `URL` publicly, and Vapor's error middleware logs an uncaught
non-`Abort` error with `String(reflecting: error)`
(`vapor/Sources/Vapor/Logging/Logger+Report.swift:33`). So an uncaught
refusal writes the refused URL to the log. That does not contradict
decision 2 (which keeps the *accepted* Stripe URL out of the warning), and
a refused URL is by construction not a usable Checkout link, but the owner
may want it closed. See ADR Coverage, "Possible amendment". The plan
implements the ADR as written.

## Milestone

M5, track D (memberships; "a test-mode Stripe checkout grants a membership
that unlocks a paid post", `docs/issues/m5/README.md`). The Prose need:
`MembershipsController#checkout`
(`prose-rails/app/controllers/memberships_controller.rb:8-27`) posts a form
and redirects to Stripe's hosted Checkout. #459 ports it and depends on
this issue (ledger row 32).

## ADR Coverage

**ADR 0077** (`docs/adr/0077-off-site-redirect-outcome.md`, accepted,
extends 0027 decision 4 as amended by 0063 decision 3) covers every piece
of new app-facing API: `FormOutcome.redirect(toExternal:)`,
`OffSiteRedirectRefused` and its `Reason`. No `/design-api` run is needed.
It is already in `docs/adr/README.md` (line 84).

**Fit with `WriteResponse` / `JSONResponse` (#439, ADR 0070 decision 2,
ADR 0081).** ADR 0077 was written before #439 merged. Checked against the
current tree:

- `FormOutcome` already conforms to `WriteResponse`
  (`Sources/CumulusCore/JSON/JSONResponse.swift:26`,
  `extension FormOutcome: WriteResponse {}`). `redirect(toExternal:)`
  returns a `FormOutcome`, so it is a `WriteResponse` with no new
  conformance and no change to the protocol or to any route builder
  (`Resource`, `Resources`, `Member`, `NestedResource(s)`, `NestedMember`
  all take `any WriteResponse`). No third conforming type is introduced.
- An action declared `-> FormOutcome` writes
  `return try .redirect(toExternal: url)`. An action declared
  `-> any WriteResponse` must write
  `return try FormOutcome.redirect(toExternal: url)`: implicit member
  lookup does not see through the existential. This is the same for every
  existing `FormOutcome` factory and for `JSONResponse.ok`; it is not new.
  A test pins that the second form routes and answers the 303.
- **The JSON-request 303 next to ADR 0081.** ADR 0081 decision 6 is about
  a *thrown* redirect (an `AbortError` below 400) inside
  `Group(errors: .json)`: it is rethrown untouched. The off-site 303 is a
  *returned* `FormOutcome`; `JSONErrors.wrapping`
  (`Sources/CumulusCore/JSON/JSONErrors.swift:77`) only acts on thrown
  errors, so the returned 303 passes through a JSON group unchanged. The
  two agree: a redirect is never turned into a JSON error body. No
  conflict, no amendment.
- A thrown `OffSiteRedirectRefused` inside `Group(errors: .json)` falls to
  the `default` arm of `JSONErrors.answer(for:)`: 500
  `{"error":"Internal server error"}`, which does not contain the URL.
  Outside such a group it is a 500 through Vapor's `ErrorMiddleware` (or
  `ErrorPagesMiddleware` when installed). Nothing to build.
- ADR 0077 decision 4 says a JSON client that later needs the URL gets a
  `redirect(toExternal:json:)` overload. Since #439 such an action could
  also return a `JSONResponse` from an `any WriteResponse` action. That is
  an app decision with no Prose caller; this issue builds neither.

**Stale wording in 0077, harmless.** The ADR's test list says "a
token-checked `Resource` create" and its sample action returns
`FormOutcome`; both are still valid after #439 (a `FormOutcome`-returning
function converts to `any WriteResponse`; pinned by
`Tests/CumulusDataTests/CompileFail/routes-write-action-accepts-json.swift`).
No note needed.

**Possible amendment (owner's call; not part of this plan's steps).** If
the owner wants an uncaught refusal to keep the refused URL out of the
log, the change is a `CustomStringConvertible` (and
`CustomDebugStringConvertible`, since Vapor uses `String(reflecting:)`)
conformance on `OffSiteRedirectRefused` whose text names the reason and
the scheme only. That adds a conformance the ADR does not list, so it
would land as a dated note appended to ADR 0077, for example:
`*Amended 2026-12-NN (#482): OffSiteRedirectRefused is also
CustomStringConvertible and CustomDebugStringConvertible; its description
names the reason and the scheme, not the URL, so an uncaught refusal does
not log it.*` Accepted ADRs are not edited otherwise. Without the owner's
yes, do not add the conformance.

## Files to Touch

- `Sources/CumulusCore/FormOutcome.swift` — the only source change.
  `Kind.external(URL)`; `public static func redirect(toExternal:)`;
  `public struct OffSiteRedirectRefused`; the `.external` answer in
  `encodeResponse` (303, `Location`, the Turbo warning); the type doc
  comment's outcome table gains the row and a JSON column note.
- `Tests/CumulusCoreTests/OffSiteRedirectTests.swift` — new. Request tests
  and factory tests (Test Strategy).
- `Tests/CumulusDataTests/CompileFail/outcome-external-redirect-takes-url.swift`
  — new compile-fail fixture: passing a `String` to `toExternal:` does not
  compile; the same file without the marked line typechecks warning-free.
  (The directory is already excluded from the target, `Package.swift:239`.)
- `Tests/CumulusDataTests/CompileFailTests.swift` — one `@Test` that runs
  the fixture.
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence after the
  `FormOutcome` bullet (about line 636): an off-site redirect from a form
  action is `try .redirect(toExternal: url)`, the form carries
  `data-turbo="false"` and `{ context.csrfTokenField }`, the URL never
  comes from the request (ADR 0077). #459's port reads this file. If the
  permission system declines an edit under `.claude/`, skip it and say so
  in the PR body.
- `docs/issues/m5/README.md` — tick #482's box (line 431). One line.

Not touched: `Sources/CumulusCore/TurboStreamNegotiation.swift`
(`Request.acceptsTurboStream` is used as it is), `JSONResponse.swift`,
every route builder, CumulusTesting, the vendored Turbo, the CLI
templates, any ADR.

## Order of Operations

Heavy commands go through the throttle:
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd...>`
(for example `run-gated.sh t482 swift test --filter OffSiteRedirectTests`).
Tests that reach Mongo use
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_482`; the
new suite needs no Mongo.

1. **Rebase check.** Confirm the branch is on current `origin/master` and
   that `Sources/CumulusCore/FormOutcome.swift` still has `private enum
   Kind` with three cases and `encodeResponse` starting with the `json`
   check. If it has moved, re-read before editing.

2. **The error type** (bottom of `FormOutcome.swift`, top level):

   ```swift
   public struct OffSiteRedirectRefused: Error, Sendable, Equatable {
       public enum Reason: Sendable, Equatable { case scheme, noHost }
       public let url: URL
       public let reason: Reason
   }
   ```

   The memberwise init stays internal (apps catch it, they do not build
   it; tests use `@testable import`). `///` on the type ("Why
   `FormOutcome.redirect(toExternal:)` refused a URL"; Rails analogue:
   `ActionController::Redirecting::UnsafeRedirectError`, raised by
   `redirect_to` for another host without `allow_other_host: true`), on
   `Reason` and each case (`scheme`: not `http` or `https`, or no scheme;
   `noHost`: no host), and on both properties. `URL` comes through
   Vapor's re-exported Foundation, as in `BaseURL.swift`; add
   `import Foundation` only if the compiler asks.

3. **The factory**, after `redirect(to:notice:alert:json:)`:

   ```swift
   public static func redirect(toExternal url: URL) throws(OffSiteRedirectRefused) -> FormOutcome {
       guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
           throw OffSiteRedirectRefused(url: url, reason: .scheme)
       }
       guard let host = url.host, !host.isEmpty else {
           throw OffSiteRedirectRefused(url: url, reason: .noHost)
       }
       return FormOutcome(kind: .external(url), notice: nil, alert: nil)
   }
   ```

   Use the `url.host` property (probed warning-free on both toolchains).
   Add `case external(URL)` to `Kind`. Do not add a `String` overload, a
   `json:` overload, flash parameters or a scheme parameter.

   The `///` must contain, in this order: what it does ("Sends the browser
   to `url`, on another site, with a 303"); the Rails analogue
   **`redirect_to url, allow_other_host: true`** (with
   `status: :see_other`); what it throws and when; that `Location` is
   `url.absoluteString`; **the open-redirect rule** (the URL is one the
   app built or a server it called returned, such as Stripe's session URL;
   never a value from the request, and a `URL` decoded by `req.form` is
   request input); **the two template rules** (the form carries
   `data-turbo="false"`, because Turbo 8 cannot follow a form's 303 to
   another origin: the button does nothing and the console shows
   `TypeError: Failed to fetch`; and the form writes
   `{ context.csrfTokenField }`, because without Turbo there is no
   `X-CSRF-Token` header); that the server logs a warning when a Turbo
   submission reaches it; no flash and no JSON twin, a JSON request gets
   the 303; that a GET action uses `req.redirect(to:)` instead; "ADR
   0077"; and a short example (the checkout action's last line and the
   form with `data-turbo="false"`).

4. **The answer.** In `encodeResponse`, before the `json` check (the case
   has no twin):

   ```swift
   if case .external(let url) = kind {
       if request.acceptsTurboStream {
           request.logger.warning(
               "off-site redirect answered a Turbo form submission (\(request.method.rawValue) \(request.url.path)); Turbo cannot follow it, add data-turbo=\"false\" to the form")
       }
       return Response(status: .seeOther, headers: ["Location": url.absoluteString])
   }
   ```

   The message is ADR 0077 decision 2's text, word for word. It
   interpolates the method and `request.url.path` only: **never the
   destination URL** (Stripe's Checkout URL is a bearer link to the
   session) and never the request's query string. `req.flash` is not read
   or written. The `switch kind` below needs an arm for `.external` to
   stay exhaustive; make the early return the arm itself if that reads
   better (for example a `switch` arm placed first and the `json` check
   moved inside the other arms' path), as long as `.external` never
   consults `json`. Format with `swift format`; do not hand-wrap.

5. **The type doc comment.** Replace the table in `FormOutcome`'s `///`
   with ADR 0077 decision 5's table (four columns: Outcome, Turbo Stream
   request, Other requests, JSON-preferring request), adding the row
   ``redirect(toExternal:)`` | 303, plus a `warning` log | 303 | 303, and
   cite "ADR 0077 decision 5" beside the existing ADR 0063 citation. Add
   `redirect_to url, allow_other_host: true` to the "Rails analogue"
   sentence. Leave the rest of the comment alone.

6. **Tests** (Test Strategy). Write `OffSiteRedirectTests.swift`, the
   compile-fail fixture and its `@Test`. Verify:
   `run-gated.sh t482 swift test --filter OffSiteRedirectTests` and
   `run-gated.sh t482cf swift test --filter CompileFailTests`.

7. **Convention skill.** The one-sentence edit to
   `.claude/skills/cumulus-conventions/SKILL.md`.

8. **Manual browser check**, recorded in the PR body (Test Strategy,
   "Manual check").

9. **Ledger.** In `docs/issues/m5/README.md` change line 431 to
   `- [x] #482 (56-core-off-site-redirect-outcome) — ADR 0077 accepted; built`.
   Touch no other line; the file is edited by many parallel PRs, so expect
   a rebase.

10. **Gate.** `swift format` the changed files, then
    `run-gated.sh check482 bin/check` with
    `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_482`.
    State the result in the PR body. The CLI generator is not changed, so
    the `CUMULUS_GENERATOR_BUILD=1` run is not required. Commit subject
    imperative; body says "Serves M5 (track D, #459's checkout)".

## Test Strategy

Swift Testing only (`@Suite`, `@Test`, `#expect`, `#require`); no XCTest.
No Mongo. Warnings are errors in the test target too.

### `Tests/CumulusCoreTests/OffSiteRedirectTests.swift`

`@Suite("FormOutcome.redirect(toExternal:)") struct OffSiteRedirectTests`.
Imports as `TurboStreamOutcomeTests.swift` (`CumulusTesting`, `Testing`,
`Vapor`, `VaporTesting`, `@testable import CumulusCore`).

Support, all `private` with names no other file in the target uses
(`CumulusCoreTests` has module-level controllers; `some` over a test type
hangs Swift 6.2.4 on Linux, so use concrete return types):

- `CheckoutsController: Controller` with
  `create(_:) async throws -> FormOutcome`: calls `req.adminLog("create")`
  (the `RouteLog` idiom from `CRUDRoutesTests.swift`), then picks by
  `?kind=`: default → `try .redirect(toExternal:)` of
  `https://checkout.stripe.test/c/pay/cs_test_1?a=1&b=2#frag`; `flash` →
  `.redirect(to: RoutePath("/page"), notice: "Saved.")`; `refused` →
  `try .redirect(toExternal: URL(string: "javascript:alert(1)")!)`
  uncaught; `crlf` → the URL built from `"https://h/a\r\nSet-Cookie:x"`.
  A `page` action rendering `notice=…` like `ShoutPage`.
- `PortalSessionsController.create(_:) async throws -> any WriteResponse`
  returning `try FormOutcome.redirect(toExternal: …)`.
- A `RouteDefinition` with `Resources(create: CheckoutsController.create)`,
  `Resources(create: PortalSessionsController.create)` and
  `Get("page", …)`.
- `withCheckoutApp(logs:_:)` wrapping `withCookieApp(routes:logs:setup:)`
  (`SignedCookiesTests.swift:46`) with `app.storage[AdminLogKey.self]`,
  `app.assets.configure()` and `addFormTokenPage(to:)`, as `withShoutApp`
  does. Browsers come from `formTokenBrowser(app.testing())`.
- Log capture: the existing `LogRecorder` / `CapturingLogHandler`
  (`AssetsTests.swift:14-48`), passed as `logs:`. Do not change them.

Cases:

1. **303 with the exact URL.** POST `/checkouts` with `browser.headers`:
   status `.seeOther`; `Location` equals
   `https://checkout.stripe.test/c/pay/cs_test_1?a=1&b=2#frag` (query and
   fragment kept); empty body; `log.all == ["create"]`; no `flash=`
   `Set-Cookie`.
2. **Accepted URLs** (parameterized, factory only, no app):
   `http://127.0.0.1:8472/landing`; `HTTPS://Example.COM/x` (mixed case
   accepted, and a request test or direct check that `Location` is written
   as given, not lowercased); `https://[::1]/x`; a relative reference
   resolved against an https base
   (`URL(string: "x?y#z", relativeTo: URL(string: "https://h/dir/"))`,
   accepted, and `Location` is the resolved `https://h/dir/x?y#z`).
3. **Refusals** (parameterized over `(String, Reason)`; each URL built
   with `try #require(URL(string:))`; assert
   `#expect(throws: OffSiteRedirectRefused(url: url, reason: reason))`,
   which pins the typed error, the reason and the carried URL):
   - `.scheme`: `javascript:alert(1)`, `JavaScript:alert(1)`,
     `data:text/html,x`, `ftp://h/x`, `mailto:a@b`, `file:///etc/passwd`,
     `ws://h/x`, `blob:https://h/x`, the relative `/x` and `x`, and the
     scheme-relative `//evil.test/x` (it has a host and no scheme, the
     classic open-redirect shape).
   - `.noHost`: `https:///path`, `https:/path`, `https:evil.test`,
     `https:`, `http://@/x` and `https://:443/x` (both parse with
     `host == ""`, which is why the check is "non-empty", not "non-nil").
   - A relative reference against a `javascript:` base → `.scheme`.
4. **The typed throw is statically typed.** One test with
   `do { _ = try FormOutcome.redirect(toExternal: bad) } catch { #expect(error.reason == .scheme) }`
   with no cast: it compiles only while the function is
   `throws(OffSiteRedirectRefused)`.
5. **Uncaught refusal.** POST `/checkouts?kind=refused`: status 500, no
   `Location`, `log.all == ["create"]` (the action ran; the refusal came
   from the factory, not from the token check).
6. **CR/LF cannot reach the header** (the ADR's named check). For each of
   these, if a `URL` is constructible, the answer's `Location` contains no
   scalar below U+0020 and no U+007F, equals the percent-encoded form, and
   the response has no `Set-Cookie` naming `x`:
   - `URL(string: "https://h/a%0D%0ASet-Cookie:x")` → `Location` is that
     string unchanged;
   - `URL(string: "https://h/a\r\nSet-Cookie:x")` → non-nil on both
     toolchains, `absoluteString` `https://h/a%0D%0ASet-Cookie:x`;
   - `URLComponents` with scheme `https`, host `h`, `path`
     `"/a\r\nSet-Cookie:x"`, `query` `"q=\r\n1"`, `fragment` `"f\r\n"` →
     `https://h/a%0D%0ASet-Cookie:x?q=%0D%0A1#f%0D%0A`;
   - `#expect(URL(string: "https://h\r\n.x/a") == nil)` and
     `URLComponents` with `host = "h\r\nx"` has `url == nil` (a CR/LF in
     the host is not constructible).
   At least one of these goes through a real request (`?kind=crlf`) so the
   assertion is on the response header, not only on `absoluteString`. If
   any of these fails on either toolchain, stop: the ADR then requires a
   third `Reason`, which is an amendment note, not a silent addition.
7. **Form token still checked.** POST `/checkouts` with
   `TestBrowser().headers` (no token): 422, no `Location`,
   `log.all.isEmpty`. Repeat with `turboStreamHeaders` on a token-less
   browser: 422, and no off-site warning in `logs.warnings`.
8. **Turbo's behaviour on the 303** (parameterized over `Accept`):
   - `browser.turboStreamHeaders` (Turbo 8.0.23's
     `text/vnd.turbo-stream.html, text/html, application/xhtml+xml`):
     still `.seeOther` with the same `Location`, content type is not
     `text/vnd.turbo-stream.html`, body empty; and `logs.warnings`
     contains **exactly once** the string
     `off-site redirect answered a Turbo form submission (POST /checkouts); Turbo cannot follow it, add data-turbo="false" to the form`.
   - The request is sent as `/checkouts?ref=s3cr3t`: the warning has no
     `?` and no `s3cr3t`.
   - **No recorded message at warning or error level** contains
     `checkout.stripe.test`, `cs_test_1` or `https://` (the URL is not
     logged).
   - `browser.headers`, no `Accept`, `*/*`, and
     `text/html, text/vnd.turbo-stream.html;q=0`: 303 and **no** such
     warning.
9. **JSON request.** `browser.jsonHeaders` (`Accept: application/json`):
   `.seeOther`, same `Location`, no JSON body, content type not
   `application/json`, no warning.
10. **Flash untouched.** POST `?kind=flash` and `absorb` the `flash`
    cookie; POST `/checkouts` (off-site) with it: no `flash=` `Set-Cookie`
    on the 303; then GET `/page` shows `notice=Saved.` and expires the
    cookie (the pattern of `streamLeavesTheIncomingFlash`,
    `TurboStreamOutcomeTests.swift:246`).
11. **`any WriteResponse` action.** POST the `PortalSessionsController`
    route with the token: `.seeOther` and the `Location`.

### `CompileFailTests` (the "no `String` overload" pin)

Fixture
`Tests/CumulusDataTests/CompileFail/outcome-external-redirect-takes-url.swift`,
in the shape of `routes-stream-outcome-takes-no-page.swift`: imports
`CumulusCore` and `Vapor`; one controller whose `create` reads a `String`
(as a form field would be) and has, on one line marked `// COMPILE-FAIL`,
`_ = try FormOutcome.redirect(toExternal: typed)` with `typed: String`;
the rest of the file returns `try .redirect(toExternal: url)` for a real
`URL` from an `async throws -> FormOutcome` action registered in a
`Resources(create:)`. `@Test("an off-site redirect does not take a String")`
calls `expectCompileFailure(fixture:naming:)` with the diagnostic swiftc
prints, expected to contain `to expected argument type 'URL'`; pin what
both toolchains actually say (never a column). The harness also
typechecks the file without the marked line under `-warnings-as-errors`,
which proves the positive spelling compiles warning-free.

### Existing tests

None change. `FormOutcomeTests`, `JSONOutcomeTests`,
`TurboStreamOutcomeTests`, `FormTokenTests` and `FlashTests` must pass
untouched; if one needs an edit, the `.external` arm has changed another
outcome's path and that is a bug. `PublicTypeNameTests` scans
`Sources/CumulusCore` with no literal list for Core, so
`OffSiteRedirectRefused` needs no pin there; it must still pass (the name
does not exist in Foundation or Vapor).

### Manual check (acceptance box "With Turbo on, the browser lands on the off-site page")

Recorded in the PR body with the browser and the date. The fixture app is
a library and cannot be served, so use a scratch app (`cumulus new` with
`--path` pointing at this checkout, outside the repo) or prose-swift, with
the vendored Turbo 8.0.23 loaded:

- a POST route whose action returns
  `try .redirect(toExternal: URL(string: "http://127.0.0.1:8472/landing")!)`;
- a page with two forms posting to it, both writing
  `{ context.csrfTokenField }`: one with `data-turbo="false"`, one
  without;
- a stand-in "Stripe" on another origin (`python3 -m http.server 8472
  --bind 127.0.0.1` with a `landing` file; `localhost:8080` and
  `127.0.0.1:8472` are different origins).

Record four observations: (a) the `data-turbo="false"` form lands on
`127.0.0.1:8472/landing`; (b) the Turbo-driven form stays on the page and
the console shows the CORS/`TypeError: Failed to fetch` failure; (c) for
(b) the server log has the warning line; (d) for (a) it has none. This
re-runs ADR 0077's probe against a real route. The real
`checkout.stripe.com` check belongs to #459's PR (ADR 0077). **If the
implementer has no browser to drive, the PR body says the check was not
run and by whom it must be run before merge; the acceptance box stays
unticked. Do not write "verified" from the request tests.**

## Non-Goals

- **No `String` overload**, no `ExpressibleByStringLiteral` convenience,
  no `URL`-taking overload of `.redirect(to:)`, no `ExternalURL` wrapper
  (all rejected in ADR 0077 decision 1).
- **No host allow-list** and no scheme parameter (https-only stays app
  code in #459).
- **No extra refusals** beyond scheme and host: not userinfo
  (`https://user:pw@h/x` is accepted), not ports, not IP literals, not
  private addresses. The ADR decides two reasons.
- **No `notice:`/`alert:`**, no `json:` overload, no automatic
  `{ "url": … }` answer.
- **No Turbo-specific answer**: no stream with a `<script>`, no custom
  `visit` stream action, no framework JavaScript, no change to the
  vendored Turbo, no refusing a Turbo request with an error.
- **No template or compiler work**: nothing adds `data-turbo="false"` to a
  form automatically and there is no lint for it.
- **No change to `WriteResponse`, `JSONResponse`, `Group(errors: .json)`
  or any route builder.**
- **No change to `CumulusTesting`** (`TestBrowser.headers`,
  `turboStreamHeaders` and `jsonHeaders` already cover the requests).
- **No GET support and no `return_to` guard** (the issue's own out of
  scope; a GET uses `req.redirect(to:)`).
- **No edit to `Sources/cumulus/AppTemplate/README.md`**: it is a
  generator change and nothing in a generated app redirects off-site.
- **No `CustomStringConvertible` on `OffSiteRedirectRefused`** unless the
  owner accepts the amendment in ADR Coverage.
- **No rewrite of `FormOutcome`'s doc comment** beyond the table row and
  the analogue; its "Write actions must return this type" sentence
  predates `WriteResponse` and is a separate tidy-up (suggest a follow-up
  if the reviewer wants it).
- **No edit to ADR 0077, 0027, 0063, 0070 or 0081.**
- Nothing of #459: no Stripe client, no memberships controller, no
  pricing page.

## Risks

- **Foundation's URL parser is the security boundary.** The checks trust
  `url.scheme`, `url.host` and `url.absoluteString`. Probed for this plan
  with one script on Swift 6.4.4 (macOS) and 6.2.4 (`swift:6.2-noble`);
  the outputs were identical:
  - `javascript:alert(1)`, `data:…`, `mailto:a@b`, `blob:https://h/x`,
    `file:///etc/passwd`: scheme set, host `nil`. `ftp://h/x`, `ws://h/x`:
    scheme set, host `h`. `/x`, `x`: no scheme, no host. `//evil.test/x`:
    **no scheme, host `evil.test`** (so the scheme check must come first
    and must treat `nil` as a refusal).
  - `https:///path`, `https://`, `https:`, `https:/path`,
    `https:evil.test`: host `nil`. `http://@/x`, `https://:443/x`: host
    `""`.
  - `HTTPS://Example.COM/x`: scheme `HTTPS`, `absoluteString` unchanged
    (hence the case-insensitive compare).
  - `https://h\@evil.test/x` parses with host `evil.test` and
    `absoluteString` `https://h%5C@evil.test/x`: the browser and
    Foundation agree on the host because the backslash is percent-encoded.
    Accepted, as any URL with userinfo is.
  - CR, LF, TAB, NUL and space in a path, query, fragment or userinfo are
    percent-encoded by `URL(string:)`, `URLComponents`,
    `appendingPathComponent`, `appending(path:)`, `appending(queryItems:)`
    and `JSONDecoder`; in a host they make `URL(string:)` and
    `URLComponents.url` return `nil`. No construction gave a control
    character in `absoluteString`.
  A future Foundation could differ. Test 6 is the tripwire; if it ever
  fails, the answer is the ADR's third `Reason` via an amendment note.
  swift-nio's response header validator is a second line of defence, not
  something to rely on or test here.
- **Typed throws.** `throws(…)` is used today only in CumulusTemplates'
  lexer. `try` inside an `async throws` action widens it without
  ceremony, and `#expect(throws:)` with an `Equatable` error value works,
  but if `.redirect(toExternal:)` as an implicit member behaves
  differently on 6.2 than on 6.4, the compile-fail fixture's positive
  half will show it on the toolchain that runs it. Linux is not built by
  `bin/check`; if anything about the typed throw looks toolchain-specific,
  probe it in a `swift:6.2-noble` container on its native filesystem
  (through `run-gated.sh`).
- **The compile-fail diagnostic text is not probed.** The expected
  substring `to expected argument type 'URL'` is an inference from the
  sibling fixture; pin what swiftc prints.
- **Log assertions see only warning and error levels** (`LogRecorder`
  exposes `warnings` and `errors`). Vapor's own info-level request line
  contains the request path, not the destination, so this is enough;
  do not widen `LogRecorder` for it.
- **An uncaught refusal logs the refused URL** through Vapor's
  `Logger.report` (see Understanding). Not fixed here.
- **Ledger and skill-file conflicts.** `docs/issues/m5/README.md` is
  edited by parallel PRs; keep the edit to one line.
- **The manual check needs a browser and a scratch app build**, which is
  the slowest step and the one most likely to be skipped. The PR must say
  plainly whether it was run.

## Complexity Assessment

low — one source file gains a case, a validating factory, an error type
and a log line, with every design question settled by ADR 0077 and the
CR/LF question already probed on both toolchains; the label says
`complexity:medium`, which is fair only for the security-sensitive test
list and the manual browser check.
