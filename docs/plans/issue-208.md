# Issue #208: Controllers: decode forms into Draft structs; render-or-redirect outcomes with 303/422

Planned against `origin/master` fc1cb5e (Vapor 4.122.1, BSON 8.2.2, Swift
6.4.2 macOS). Everything marked **probed** below was run on that tree on
2026-12-04 with a throwaway test file that has since been deleted. Nothing
here was run on Linux.

## Understanding

The title is older than the design. ADR 0027's Consequences split the work:
#207 (merged) shipped all of `FormOutcome` (303 and 422). What is left for
#208 is four things, all in CumulusCore:

1. **`req.form(T.self)`** — decode a URL-encoded body into a flat
   `Decodable` "Draft" struct, with the rules in ADR 0027 decision 3 and
   ADR 0028 decisions 5 and 7.
2. **`Abort.redirect(to: RoutePath)`** — an overload so a `BeforeFilter`
   can send the browser to a typed route with a 303 (ADR 0027 decision 5).
3. **A body limit above Vapor's 16 KB** on the routes Cumulus registers,
   with a test that submits a long post.
4. **#168** — `Root` and `Get` take `any AsyncResponseEncodable`, as
   `Resources` already does. This PR closes #168.

The issue's code sample and "303/422 outcomes" wording describe #207's work
and need nothing here.

Four choices are not fixed by the ADRs. They are listed under **Decisions
for the user**, each with a recommendation. The rest of the plan is written
against those recommendations; if the user picks differently, only the
named steps change.

## Milestone

M2 (PRD §5: "write and publish a post through the Swift admin"). The Prose
need: `admin/posts_controller.rb`'s `post_params` (strong params),
`admin/sessions_controller.rb`'s `params[:email]`/`params[:password]`, and
its `redirect_to … if …` before-actions. #218 (admin posts port) and the
sign-in port cannot be written without `req.form` and the filter redirect.

## ADR Coverage

Complete. No `/design-api` run is needed.

- `req.form`: ADR 0027 decision 3; ADR 0028 decision 5 (dates with and
  without seconds, UTC) and decision 7 (`\r\n` → `\n`).
- `Abort.redirect(to: RoutePath)`: ADR 0027 decision 5, ADR 0010 §4.
- `Root`/`Get` taking `any`: ADR 0027 decision 4's "#168" paragraph.
- Body limit: ADR 0027 decision 3 ("Size").
- The typed 400 error: ADR 0027 decision 3 says "a 400, with a typed
  error" but does not name or shape it. That is decision 3 below. The name
  must pass ADR 0023/0024's rule (no Foundation or Vapor top-level name).

## Decisions for the user

### 1. The undecodable body in `MethodOverride` (carry-forward from #207)

Today `MethodOverride.choice(for:)` (`Sources/CumulusCore/Routing/MethodOverride.swift:28`)
maps a URL-encoded body that Vapor cannot decode at all — `%zz=`, a bare
`_method`, `_method[]=delete` — to `.unknown`, and the handler throws a bare
`Abort(.badRequest)`. That happens even when the form has no `_method`, and
before any filter runs.

**Recommendation: the override throws the same typed error `req.form`
throws (`FormError.unreadable`), still a 400, still before the filters.**

- Add `Choice.unreadable` for "the body could not be decoded"; keep
  `.unknown` for "decoded, but `_method` is not a value we know" (still a
  bare `Abort(.badRequest)`, as ADR 0027 decision 2 says).
- One fault then has one type and one message, whether the request hits an
  override handler (member paths, singular `Resource`) or goes straight to
  `create` (plural collection path) and fails in `req.form`.
- No status changes, so every existing `MethodOverrideTests` case
  ("unreadable: bare", "unreadable: array", "unreadable: bad escape") still
  passes untouched.

*Rejected: fall through to `create`.* When the body cannot be read, the
router cannot know whether the form meant `patch` or `delete`. Falling
through would run `create`'s filters and action on a garbage body, answer
404 on a member path (no `create` there), and let a `create` that never
calls `req.form` succeed. A 400 is the honest answer.

### 2. The body limit

**Recommendation: 1 MB, set per route where Cumulus registers it, on POST,
PATCH and PUT only.**

- In `Application.Cumulus.routes(_:)` (`Routing/Cumulus+Routes.swift`), the
  one `application.on(…)` call passes
  `body: .collect(maxSize: …)` for those three methods. GET and DELETE keep
  Vapor's default.
- The size is `max(1 MB, app.routes.defaultMaxBodySize)` read at
  registration. An app that has already raised Vapor's own setting is not
  silently cut back to 1 MB. This adds no Cumulus setting.
- 1 MB is nginx's default `client_max_body_size`, the limit most Rails
  apps actually run behind (Rails and Rack set none). URL-encoding roughly
  doubles or triples HTML, so 1 MB carries a 300 KB+ article.
- Over the limit is Vapor's own 413.

*Rejected:*
- *Setting `app.routes.defaultMaxBodySize` from `routes(_:)`.* It changes
  every hand-written Vapor route in the app as a side effect.
- *A line in the generated `configure.swift`.* The framework would not
  guarantee the criterion, and prose-swift (never regenerated) would need a
  manual edit.
- *A new `app.cumulus` setting.* No Prose need names one.

**Probed, and it shapes the test:** the in-memory tester
(`app.testing()`) hands the handler an already-collected body, so the
limit is never checked — a 1.1 MB POST to a default route answered 200.
`app.testing(method: .running(port: 0))` enforces it: a 100 KB body to a
default route answered 413, to a `.collect(maxSize: "1mb")` route 200, and
a 1.1 MB body to that route 413. The long-post test must use the running
server or it proves nothing.

### 3. The typed 400

**Recommendation:**

```swift
/// Why `req.form` refused a request.
public enum FormError: AbortError, Equatable, Sendable {
    case unsupportedContentType          // 415
    case unreadable                      // 400 — the body is not a URL-encoded form
    case missing(field: String)          // 400
    case invalid(field: String)          // 400
}
```

- `status` is 415 for the first case and 400 for the rest. `reason` is a
  fixed sentence per case: "Form requests must be
  application/x-www-form-urlencoded.", "The form body could not be read.",
  "The form field 'title' is missing.", "The form field 'publishedAt' has
  a value that could not be read."
- **The message never contains submitted data.** `field` is the first
  element of the `DecodingError`'s `codingPath`, which is the Draft's own
  property name, written by the developer. The underlying errors do echo
  input (**probed:** `URLEncodedFormError.malformedKey(key: "%zz")`,
  "Cannot initialize Status from invalid String value bogus",
  `InvalidObjectIdString(hex:)`), so none of their text is passed on.
- Being an `AbortError`, Vapor's error middleware answers with the status
  and `reason`, in every environment. Nothing new is registered.
- `req.form` is declared `throws(FormError)`, so "never a 500" is checked
  by the compiler. If typed throws fights the implementation, fall back to
  plain `throws` and say so in the PR body; the tests pin the behaviour
  either way.
- Name check (**probed by grep** over every checkout's `Sources`): no
  `FormError`, `FormDecodingError` or `FormDecoder` type exists in Vapor,
  MultipartKit, BSON or MongoKitten. The implementer repeats ADR 0024's
  "cannot find type" check before committing to the name.

*Rejected:* reusing `Abort(.badRequest)` (not typed, the criterion asks for
a type); exposing the `DecodingError` (leaks input into the response).

### 4. `ObjectID`

**Recommendation: no special case and no new dependency edge.** CumulusCore
never names the type.

BSON's `ObjectId.init(from:)` (`BSON/Sources/BSON/Types/Primitives.swift:175`,
8.2.2) falls back, for any decoder that is not BSON's own, to
`singleValueContainer().decode(String.self)` and `ObjectId.make(from:)`.
The form decoder is such a decoder. **Probed** with `CumulusData.ObjectID`
fields in a Draft:

| Input | Result |
|---|---|
| `categoryID=507f1f77bcf86cd799439011` (`ObjectID?`) | decodes |
| `categoryID=` (`ObjectID?`) | nil (the blank rule) |
| `categoryID=nothex` | 400, `invalid(field: "categoryID")` |
| required `ownerID=` | 400, `invalid(field: "ownerID")` |
| required `ownerID` absent | 400, `missing(field: "ownerID")` |

`make(from:)` throws `InvalidObjectIdString`, which is not a
`DecodingError`. The keyed container therefore catches any non-`DecodingError`
and rethrows it as `dataCorrupted` at its key (step 2), so the field is
still named.

The test needs a target that links both CumulusCore and CumulusData.
`CumulusFixturesTests` already does, so the ObjectID test goes there and
`Package.swift` does not change.

### 5. Scratch build of prose-swift

**Recommendation: yes, one scratch build, as a verification step (step 9),
not a gate on review.** prose-swift calls `Root` once and `Get` eight times
(`app/config/routes.swift`). Every call passes a method reference, the
shape `Resources` already accepts with `any`, and no call site in cumulus
or prose-swift passes a closure, so the risk is low. The build costs about
three minutes and is the only thing that proves it. It runs on a copy in
the scratchpad; prose-swift itself is not touched.

## Files to Touch

New:

- `Sources/CumulusCore/Forms/FormError.swift` — the typed error (decision 3).
- `Sources/CumulusCore/Forms/FormDecoder.swift` — the internal decoder: the
  wrapper around Vapor's `URLEncodedFormDecoder`, the `datetime-local`
  parser, the error mapping. One `package static` entry that takes the
  URL-encoded string, so #211's `RenderedForm.decode` can call the same
  code (ADR 0028 decision 2).
- `Sources/CumulusCore/Forms/Request+Form.swift` — `Request.form(_:)`: the
  content-type check, then the decoder.
- `Sources/CumulusCore/Routing/Abort+RoutePath.swift` —
  `Abort.redirect(to: RoutePath)`.
- `Tests/CumulusCoreTests/FormDecodingTests.swift` — decoding rules and
  error mapping.
- `Tests/CumulusCoreTests/FormRequestTests.swift` — request tests: 415,
  400, the `role=admin` test, the long post, the override's typed error.
- `Tests/CumulusCoreTests/FilterRedirectTests.swift` — the filter redirect.
- `Tests/CumulusFixturesTests/FormObjectIDTests.swift` — `ObjectID` fields.

Changed:

- `Sources/CumulusCore/Routing/MethodOverride.swift` — `Choice.unreadable`,
  thrown as `FormError.unreadable` (decision 1); share the content-type
  check with `req.form`.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — the per-route body
  limit (decision 2), and a `///` line on `routes(_:)` saying so.
- `Sources/CumulusCore/Routing/Root.swift` — the action parameter returns
  `any AsyncResponseEncodable` (#168).
- `Sources/CumulusCore/Routing/Get.swift` — the same, in both initializers.
- `Sources/CumulusCore/Routing/BeforeFilter.swift` — the doc comment gains
  the redirect example.
- `Tests/CumulusCoreTests/RoutesTests.swift` — cases for `Root` and `Get`
  with an action declared `-> any AsyncResponseEncodable`.
- `Tests/CumulusCoreTests/MethodOverrideTests.swift` — one new test for the
  typed error. No existing case changes.
- `docs/issues/m2/README.md` — tick line 111 (#208) and line 112 (#168).
  Nothing else in that file.
- `.claude/agent-memory/` — whatever the implementer's own memory rules ask
  for; stage explicit paths.

Not touched: anything under `Sources/CumulusData` (another session is
editing it for #205 — if a step seems to need it, stop and flag it),
`Package.swift`, `FormOutcome.swift`, `Resources.swift`, `Resource.swift`,
the app template, accepted ADRs.

## Order of Operations

Each step builds and its tests pass before the next starts.

**0. Rebase.** `git fetch origin && git rebase origin/master`. Confirm
`Sources/CumulusCore/FormOutcome.swift` and `Routing/MethodOverride.swift`
exist (they are #207's).

**1. `FormError`** (`Forms/FormError.swift`). As in decision 3. `///` docs
name the Rails analogue: `ActionController::ParameterMissing` and
`ActionController::BadRequest`, both 400 in Rails; Rails has no 415 here
because it parses multipart too. Unit-test `status` and `reason` per case.

**2. The decoder** (`Forms/FormDecoder.swift`), internal. The shape below
was probed and compiled clean under warnings-as-errors.

- An `enum FormDecoder` with
  `package static func decode<T: Decodable>(_: T.Type, fromURLEncoded body: String) throws(FormError) -> T`.
- It calls `URLEncodedFormDecoder(configuration: .init(dateDecodingStrategy: .custom(…)))`
  `.decode(Envelope<T>.self, from: body)`. `Envelope<T>`'s `init(from:)`
  does `T(from: Wrapped(base: decoder))`.
- `Wrapped: Decoder` forwards `codingPath`/`userInfo`, wraps the keyed
  container in `Keyed`, wraps the single-value container in `Single`, and
  forwards the unkeyed container unchanged.
- `Keyed<Key>: KeyedDecodingContainerProtocol` holds the base
  `KeyedDecodingContainer<Key>`. One generic `decode<T>(_:forKey:)`
  witnesses every `decode` requirement (Vapor's own container does the
  same). Its rules:
  - `decodeNil(forKey:)`: true if the base says so, or if
    `(try? base.decode(String.self, forKey: key)) == ""`. The synthesized
    `decodeIfPresent` calls this, so a blank becomes nil **only** for an
    optional. A required `String` calls `decode` directly and keeps `""`.
  - `T == String`: decode from the base, then replace `\r\n` with `\n`.
  - `T` is `Bool`, `Date` or a standard numeric type: `base.decode`. `Bool`
    **must** take this path: Vapor answers an absent key with `false` only
    in its keyed container. `Date` reaches the custom strategy here.
  - Anything else (enums, `ObjectID`, a single-value wrapper type):
    `T(from: Wrapped(base: try base.superDecoder(forKey: key)))`, so a
    string inside a wrapper type is normalized too.
  - A thrown `DecodingError` passes through. Any other error is rethrown as
    `DecodingError.dataCorrupted` with `codingPath + [key]` and a fixed
    description.
- `Single` normalizes `String` and forwards everything else.
- **The date parser** is a hand-written function, not a `DateFormatter`:
  exactly `yyyy-MM-ddTHH:mm` (16 bytes) or `yyyy-MM-ddTHH:mm:ss` (19
  bytes), ASCII digits only, built with a Gregorian `Calendar` whose time
  zone is UTC, and `DateComponents.isValidDate(in:)` so `2026-02-30` is
  refused. A trailing `Z`, an offset, or a fraction is refused. The
  strategy callback reads the string from
  `decoder.singleValueContainer()` and throws `dataCorrupted` at
  `decoder.codingPath` on failure.
- **Error mapping**, in one `catch` around the whole decode, so nothing
  escapes as another type:
  - `keyNotFound`, `valueNotFound` → `.missing(field:)`
  - `typeMismatch`, `dataCorrupted` → `.invalid(field:)`
  - a `DecodingError` with an empty `codingPath`, and every other error
    (`URLEncodedFormError`) → `.unreadable`
  - `field` is `codingPath.first?.stringValue`.

**Probed results the tests should pin** (Vapor 4.122.1):

| Body fragment | Result |
|---|---|
| `featured=0&featured=1` | true (last value wins) |
| `featured=1&featured=0` | false |
| `featured` absent | false |
| `featured=on`, bare `featured` | true |
| `featured=`, `featured=maybe` | 400 invalid `featured` |
| `publishedAt=2026-12-04T10%3A30%3A15` | 1796380215 |
| `publishedAt=2026-12-04T10%3A30` | 1796380200 |
| `publishedAt=` on `Date?` | nil |
| `…T10%3A00%3A00Z`, `…%3A00.5`, `2026-02-30T…` | 400 invalid `publishedAt` |
| `status=bogus`, `status=` (required enum) | 400 invalid `status` |
| `count=` on `Int?` / `count=x` | nil / 400 invalid `count` |
| `title` absent / `title=` (required `String`) | 400 missing `title` / `""` |
| `body=a%0D%0Ab%0D%0A` | `"a\nb\n"` |
| `subtitle=a%0Ab%0Dc` | unchanged (`\n` and a lone `\r` are kept) |
| `subtitle=a+b%2Bc`, `a,b|c` | `a b+c`, `a,b|c` (no array splitting) |
| `subtitle=%zz` | 400 invalid `subtitle` |
| `%zz=1`, 200-deep `a[b][b]…` | 400 unreadable |
| empty body | 400 missing `title` |
| `role=admin` extra | ignored |

**3. `req.form`** (`Forms/Request+Form.swift`).

```swift
extension Request {
    public func form<T: Decodable>(_ type: T.Type) throws(FormError) -> T
}
```

- Not `async`: the route has already collected the body. ADR 0027 writes
  `try req.form(Post.Draft.self)`.
- If the content type is not URL-encoded (or is absent) →
  `.unsupportedContentType`. Use the same test `MethodOverride` uses
  (`req.headers.contentType == .urlEncodedForm`, which ignores parameters
  such as `charset`) through one shared internal helper, so the two cannot
  drift.
- A nil body decodes as the empty string.
- `///` docs: the Rails analogue (`params.require(:post).permit(…)`), the
  divergence (the permitted list is a type; an absent field is written,
  not skipped — ADR 0027 decision 3), every rule above in one list, and
  that the Draft must be flat.

**4. `MethodOverride`** (decision 1). `Choice` gains `.unreadable`; the
`try?` failure returns it; the handler throws `FormError.unreadable`.
`.unknown` is unchanged.

**5. Body limit** (decision 2), in `Cumulus+Routes.swift`. The async
`application.on(_:_:body:use:)` overload takes the strategy
(`vapor/Sources/Vapor/Concurrency/RoutesBuilder+Concurrency.swift`). Keep
the 1 MB figure as one internal constant with a comment giving the reason.

**6. `Abort.redirect(to: RoutePath)`** (`Routing/Abort+RoutePath.swift`).

```swift
extension Abort {
    public static func redirect(to path: RoutePath) -> Abort
}
```

It calls Vapor's `redirect(to: path.description)`, whose default is 303
(**probed:** 303, `Location` set, the error middleware's small JSON body).
No `redirectType` parameter: nothing in Prose needs another status.
`RoutePath` is not string-literal-expressible, so the two overloads cannot
be ambiguous. Docs: Rails analogue `redirect_to new_admin_session_path`
inside a `before_action`; the divergence is that a filter throws instead of
rendering (ADR 0010 §4). Update `BeforeFilter`'s doc example to show it.

**7. #168** — `Root.init` and both `Get.init`s: change
`-> some AsyncResponseEncodable` to `-> any AsyncResponseEncodable` in the
action parameter. The bodies already call `encodeResponse(for:)` on the
result and need no other change; `RouteHandler.bind` may be reused if it
reads better. A method reference to an action declared with `some`
converts to the `any` shape (this is what `Resources` relies on).

**8. Gate.** `swift format` (run it, do not hand-align), then `bin/check`
with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27208/cumulus_test`.
State the result in the PR body.

**9. Linux and the port.**

- Run the new suites in a `swift:6.2-noble` container on its native
  filesystem (`git archive` piped in, not a bind mount). Three things here
  have never run on Linux: Foundation's `replacingOccurrences(of: "\r\n", …)`,
  `DateComponents.isValidDate(in:)`, and `.running(port: 0)`. Tell the
  container how to reach Mongo or let the Mongo suites skip; none of the
  new tests needs Mongo.
- Copy prose-swift to the scratchpad, point its `.package(name: "cumulus", path:)`
  at this worktree, and `swift build`. Report the result in the PR body.
  Do not edit prose-swift.

**10. Ledger and PR.** Tick lines 111 and 112 of
`docs/issues/m2/README.md` in the same commit. PR body: `Closes #208`,
`Closes #168`, the `bin/check` result, the container result, the
prose-swift build result, and the four decisions as taken. Commit message
body names M2.

## Test Strategy

Swift Testing throughout; VaporTesting request tests in the style of
`MethodOverrideTests` (parameterized `arguments:` tables with
`CustomTestStringConvertible` cases). No test needs MongoDB. No golden
changes. No existing test changes.

**`FormDecodingTests`** (suite "Form decoding", `@testable import
CumulusCore`, calls `FormDecoder.decode` directly). A file-private `Draft`
with a required `String`, `String?`, a `String`-backed enum, `Date?`, two
`Bool`s, `Int?`, and a single-value wrapper type.

- One parameterized test over the table in step 2: each row is a body and
  either an expected value or an expected `FormError`.
- A date test for both shapes, compared to `Date(timeIntervalSince1970:)`
  literals so the UTC reading is pinned regardless of the machine's zone.
- A newline test that compares `Array(value.utf8)`. **Do not** assert with
  `contains("\r")` or `==` on `Character`s: `"\r\n"` is a single Swift
  `Character`, so such an assertion passes for the wrong reason.
- A test that no `FormError.reason` contains the submitted value, run over
  the error rows with a recognizable marker in the bad value.

**`FormRequestTests`** (suite "req.form"). A `UsersController.create` that
calls `req.form(User.Draft.self)` and writes what it decoded to a
`RouteLog`, registered through `Resources`.

- Happy path: 303, and the log holds the decoded fields.
- **`role=admin`:** `User.Draft` has no `role`; the stub `User` does. Post
  `name=…&role=admin`, apply the draft, and assert the logged user's role
  is still the default.
- 415 for `multipart/form-data`, `application/json`, and no content type;
  the action's log entry after `req.form` is absent.
- 400 for a missing required field and for a wrong type; assert the
  status, that the response body carries the `FormError` reason, and that
  the log shows the model was never touched ("never a partially applied
  model").
- **Long post** on `app.testing(method: .running(port: 0))` — one tester
  for the test, not one per request: a body of about 200 KB answers 303
  and the logged length matches; a body over 1 MB answers 413. Comment why
  the in-memory tester cannot be used. **Mutant check, stated in the PR
  body:** remove the `body:` argument from step 5 and confirm the 200 KB
  case fails with 413.
- A GET route registered through Cumulus keeps Vapor's default limit
  (running server, 100 KB body → 413).

**`MethodOverrideTests`** — add one test: `%zz=` posted to a member path
answers 400 with `FormError.unreadable`'s reason, and no filter ran.

**`FilterRedirectTests`** (suite "Filter redirect"). Reuse `RouteLog`,
`Note` and `withAdminRoutes` from `CRUDRoutesTests.swift`.

- A filter that throws `Abort.redirect(to: SomeRoutes.session.newPath())`
  in a `Group` around a GET and a POST route: status 303 (assert
  `status.code == 303`), `Location` is the path, and the log holds the
  filter's entry and no action entry.
- The same error thrown from an action also answers 303.
- A path with a query (`.query([...])`) arrives intact in `Location`.

**`RoutesTests`** — add a controller whose collection action and member
action are declared `-> any AsyncResponseEncodable` and return one of two
different types by a query flag; register it with `Root`, `Get("x", …)`
and `Get(":slug", …)`; assert both branches answer. The existing `some`
actions in that file are the proof that nothing regressed.

**`FormObjectIDTests`** (in `CumulusFixturesTests`, suite "req.form
ObjectID"). A Draft with `ObjectID` and `ObjectID?`, decoded through a
plain Vapor route calling the public `req.form`: the five rows of the
table in decision 4. No database, so no Mongo gate.

## Non-Goals

- **Multipart, JSON, file uploads.** 415. M5 brings multipart.
- **Nested or array fields** (`post[title]`, `tag_ids[]`). ADR 0027
  decision 3 says flat. Arrays inside a Draft are forwarded to Vapor
  untouched, are not normalized, and are not tested. Prose's `tag_ids: []`
  is a later issue's problem; file a follow-up if #218 needs it.
- **`Date.datetimeLocal`, `RenderedForm`, publishing CumulusTesting** —
  #211. This PR only leaves the `package` entry point for it.
- **Flash.** `notice:`/`alert:` stay inert until #209. The "Please sign
  in" alert on a filter redirect waits for #202/#209.
- **CSRF** — #210.
- **Fractions of a second, offsets or `Z` in dates.** Refused with a 400.
- **Trimming whitespace** or any other value cleanup beyond `\r\n`.
- **A configurable limit** or a Cumulus setting for it.
- **HTML error pages** for 400/413/415. Vapor's JSON error body stands.
- **Removing prose-swift's `PostsIndexResponse` workaround.** That is a
  port change in prose-swift, after this merges.
- **Editing ADR 0010 or 0027**, or the issue files under `docs/issues/m2/`.
- **Changing `Resources`/`Resource`**, or making `.unknown` a typed error.
- **Anything in `Sources/CumulusData`.**

## Risks

- **Linux is unprobed** for the three items in step 9. If
  `replacingOccurrences` misbehaves there, replace it with a scan over
  `unicodeScalars`.
- **The decoder leans on Vapor internals that are not API:** the keyed
  container's `superDecoder(forKey:)` returning the same data its generic
  `decode` uses, absent-`Bool`-is-false living only in the keyed container,
  and last-value-wins for repeated keys. The table test in step 2 is the
  tripwire for a Vapor upgrade; say so in a comment above it.
- **`HTTPMediaType ==` treats `*` as a wildcard**, so `Content-Type: */*`
  passes the URL-encoded check. `MethodOverride` already behaves this way.
  Harmless (the body then decodes or is a 400); note it, do not fix it.
- **`field` could be input-derived** if a Draft has a dictionary-typed
  property and the failure is beneath it. Taking only `codingPath.first`
  avoids this for any struct Draft. A Draft that *is* a dictionary is
  outside the flat contract.
- **The body is collected before filters run**, so an unauthenticated POST
  can make the server buffer 1 MB instead of 16 KB. Accepted: it is what
  nginx allows by default. It is the reason GET and DELETE keep 16 KB.
- **`.running(port: 0)` is new to this repo's tests.** If it proves flaky
  in the container, keep the test and report it; do not swap in the
  in-memory tester, which cannot fail.
- **Typed throws** (`throws(FormError)`) inside generic code and closures
  can produce poor diagnostics on 6.2. The fallback is in decision 3.
- **`max(1 MB, defaultMaxBodySize)` is read at registration.** An app that
  raises Vapor's setting *after* `app.cumulus.routes(…)` gets 1 MB on
  Cumulus routes. Document it on `routes(_:)`.
- **Overlap with #205's session** is nil by file list, but both PRs tick
  boxes in `docs/issues/m2/README.md`; expect a trivial rebase conflict.

## Complexity Assessment

**medium** — the label says high, but the design is settled, the one
uncertain piece (the decoder wrapper, `ObjectID`, the body-limit test
method) was probed end to end on macOS, and the rest is four small,
independent changes; what keeps it above low is the decoder's reliance on
Vapor internals and three behaviours still to be confirmed on Linux.

## Addendum: Linux probes (2026-12-04) — step 7 must change

Appended by a second planning run that found this plan already written and
its implementation under way. Nothing above was edited. Where this section
and the text above disagree, this section is the newer evidence.

Probed on a scratch copy of fc1cb5e carrying this plan's design, in a
`swift:6.2-noble` container (Swift 6.2.4) on its own filesystem, and on
macOS (Swift 6.4.2).

### A. Step 7 as written hangs the Swift 6.2.4 compiler (blocking)

Switching `Root` and `Get` from `some` to `any` builds on macOS and **never
finishes on Linux**. `swift build --build-tests` sits at 100% CPU in one
`swift-frontend` whose primary file is
`Tests/CumulusCoreTests/RequestLocalTests.swift`: 18 minutes in one run, a
7-minute timeout in a second. With `some` restored, the same tree builds in
109 seconds. There is no diagnostic; the build just does not end.

The trigger, narrowed by editing that one file (`any`-only tree, 6.2.4):

| `EchoController.show` returns | `EchoController` | `TokenPage` | Result |
|---|---|---|---|
| `some AsyncResponseEncodable` | private | private | hangs (the file as it is on master) |
| `Rendered<TokenPage>` | private | private | builds |
| `some AsyncResponseEncodable` | internal | internal | builds |
| `some AsyncResponseEncodable` | internal | private | hangs |
| `some AsyncResponseEncodable` | private | internal | builds |

So, in this debug build: an action returning `some AsyncResponseEncodable`
whose hidden type involves a **file-private** type (see B's correction for
the general rule), passed to a parameter typed
`… -> any AsyncResponseEncodable`. Qualifying `Group` and removing the
`await` in the body made no difference.

**Replace step 7 with: keep the three `some` initializers exactly as they
are on master, and add three `any` overloads beside them** (one on `Root`,
two on `Get`). This is issue #168's option 1 ("gain the existential
overload"), and `Root` and `Get` still take `any`, as ADR 0027 decision 4
says. Probed with both overloads present:

- Linux 6.2.4: builds in seconds with `RequestLocalTests.swift` untouched;
  `RequestLocal`, `Routes`, `CRUD routes`, `Method override`,
  `CompileFailTests` and `PublicTypeNameTests` pass (61 tests).
- macOS 6.4.2: `CumulusCoreTests`, `CompileFailTests` and
  `PublicTypeNameTests` pass (140 tests). No call became ambiguous: an
  action returning a concrete type or `some` picks the generic overload, and
  one declared `-> any AsyncResponseEncodable` picks the new one.
- An action declared `-> any AsyncResponseEncodable` was served from `Root`,
  a collection `Get` and a member `Get` on both platforms.
- A scratch copy of prose-swift (6945fce) builds against it unchanged, and
  also with `PostsController.index` rewritten to return `any` and
  `PostsIndexResponse` bypassed. Decision 5's scratch build is therefore
  already done; repeat it only if the initializers end up different from
  this.

Do **not** fix this by editing `RequestLocalTests.swift`. That file, as it
is, is the only tripwire for the hang; say so in a comment above the `some`
initializers, and say that they must not be merged into the `any` ones.

The `any` overloads can use `RouteHandler.bind(_:to:)`.

### B. The same hang already exists in `Resources` on master (not this PR)

On the same tree, `Resources<EchoController, String>(index: EchoController.show)`
in that file also hung. `Resources.swift` is unchanged from master, and its
seven optional parameters cannot be overloaded this way.

**Correction (root-cause probe after the build, 2026-12-04).** This is
#194 (closed): a Swift 6.2.4 SILGen bug, fixed in 6.4.2, in the thunk for
converting a `-> some P` function reference to `-> any P`. It needs three
things together: that conversion; an underlying type that involves a type
of the module being compiled; and the `some` function compiled with the
conversion (same file per-file, any file under WMO). "File-private" holds
only for debug builds: SwiftPM passes `-enable-testing` there, which
spares internal types. A release build hangs on internal types too, which
is #194's case. Full notes:
`side-session-notes/…/208-swift62-hang-root-cause.md`.

- **In this PR's new tests**, never pass an action that returns
  `some AsyncResponseEncodable` over a `private` type, declared in the same
  file, to `Resources`, `Resource`, or the new `any` overloads. Return a
  concrete type (`String`, `Rendered<Page>`, `FormOutcome`) or leave the
  types internal. macOS will not warn you.
- **No new issue.** This is #194; add the debug-build, same-file finding to
  #194 if the user wants it recorded there.

### C. Confirmed on Linux, so step 9 has less to prove

- `app.testing(method: .running(port: 0))` works; eight cases ran in
  parallel. With a 1 MB route limit: 200 KB, 900 KB and 1,048,000 bytes got
  through, 1.1 MB and 3 MB got a clean 413. With Vapor's default, 17 KB got
  413. Same numbers on macOS.
- The live tester's HTTP client follows redirects on Linux too.
- The wrapper (`Envelope<T>` over Vapor's decoder with one generic `decode`),
  blank-to-nil, absent `Bool`, `0` then `1`, a real `ObjectID` (lower and
  upper case hex, blank, absent, bad hex → `invalid`), and the error mapping
  gave the same results as on macOS.
- `import CumulusCore` from `CumulusFixturesTests` works on Linux without a
  `Package.swift` change, including `package` access.
- Foundation's `replacingOccurrences` handled `"\r"`, `"\n"` and a
  case-insensitive `"%0D%0A"` correctly on Linux. The exact call in step 2
  (`of: "\r\n"`) and `DateComponents.isValidDate(in:)` were **not** run
  there and still need step 9.
- A public `FormError` passes `PublicTypeNameTests` on both platforms.

### D. Two traps met while probing

- **Do not copy the tree into the container with `tar` from macOS.** It
  adds `._*` AppleDouble files, and `PublicTypeNameTests` then fails with
  `The file isn’t in the correct format`. `git archive`, as step 9 says, is
  clean.
- **`Date.ISO8601FormatStyle` is lenient**: `2026-02-30T10:00Z` parses as
  2 March and `T25:00` as the next day, on both platforms. Step 2's
  hand-written parser avoids this; do not swap it for the format style
  without a format-back-and-compare check. Do not pin year-1 dates: they
  print differently on Linux.

### Decision for the user, added by this addendum

**6. `Root` and `Get`: add `any` overloads instead of replacing `some`.**
*Recommend: add.* Replacing does not build on Linux today (A). The cost is
three more initializers with near-identical doc comments. The alternative —
replace, and make the test file's template internal — builds, but leaves
every app-side `Root` and `Get` call one same-file private type away from
a build that never ends, on the toolchain the deploy image uses.

Complexity stays **medium**.

## Amendment: review fixes (PR #233 review, 2026-12-04, user-approved)

The review found no blocking issues. The user asked for its five
non-blocking findings to be fixed in this PR. Do these, and nothing else:

1. **CRLF in array fields.** `FormDecoder`'s keyed wrapper hands arrays to
   Vapor unwrapped (around `FormDecoder.swift:139-141` and `:196-198`), so
   `tags[]=a%0D%0Ab` into `[String]?` keeps `\r\n`. Wrap the unkeyed
   container too, so every `String` reached through an array is normalized,
   applying the same rules as the keyed wrapper (scalars to Vapor; other
   types rewrapped). Don't add blank-to-nil semantics for array elements
   beyond what falls out of the shared code. Add rows to the decoding
   table: `[String]` and `[String]?` with CRLF, and an array of a nested
   struct with a CRLF string.
2. **`Decimal`.** Add `Decimal` to the scalar set that goes to Vapor's own
   container (`FormDecoder.swift:149-152`). Add rows: `price=1.5` into
   `Decimal` and `Decimal?`, blank into `Decimal?` is nil, `price=abc` is
   `.invalid(field: "price")`.
3. **PATCH/PUT body limit.** Add a live-server test (`.running(port: 0)`,
   as the long-post test does) that a 200 KB body reaches an `update`
   action through PATCH and through PUT, and 1.1 MB is a 413. The mutant
   `case .POST: formBody` must fail it.
4. **The vacuous `reasonsDoNotEchoInput` row**
   (`FormDecodingTests.swift:186-196`). The row
   `&MARKER[b]=1&MARKER=2` decodes successfully, so it asserts nothing.
   Make every row assert its outcome: a row that must throw uses
   `#expect(throws:)` and then checks the reason; replace or drop a row
   that cannot fail, and say which.
5. **`package` on an internal type.** `FormDecoder` is `internal`, so
   `package static func decode` is effectively internal, and its docs and
   the planner memory claim #211 can call it from another module. No other
   target uses it today. Make it `internal static` and drop the
   cross-module claim from the doc comment. Don't add speculative API; #211
   decides its own access when it lands.

Also a plan correction (no code change): decision 1 and the "req.form"
test notes treat a POST to a plural collection path as going straight to
`create`. In fact `Resources.swift:148` wraps it in the override handler,
so an unreadable body there is caught by `MethodOverride` before `create`.
The code and `FormRequestTests.swift:131` are right.

Verification: `swift format lint --strict`, `swift build`, and the touched
suites (Form decoding, req.form, Method override) with
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27208/cumulus_test`.
