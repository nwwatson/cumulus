# Issue #299: Mail: SendGrid HTTP delivery

Planned 2026-12-09 against `origin/master` at b907cc8 (the branch is level
with it; #297 is merged as PR #323). ADR 0042 (`docs/adr/0042-mail.md`,
decision 7) and ADR 0043 (`docs/adr/0043-mail-sender-and-header-safety.md`)
are accepted and are the design. Where this plan and an ADR disagree, the
ADR is right and the plan is wrong.

## Understanding

Add the production delivery adapter ADR 0042 decision 7 designs:
`SendGridDelivery`, reached as `.sendGrid(apiKey:sandbox:)`, which sends one
`Mail` as one JSON POST to `https://api.sendgrid.com/v3/mail/send` through
the Vapor `Client` that `deliverNow(on:)` hands it, and maps the response to
the `MailDeliveryError` cases that already exist. No Swift SendGrid package
is used and no dependency is added.

Everything the adapter plugs into is on master: the `MailDelivery` protocol,
`MailDeliveryError` (`rejected`, `unavailable`, `transport`, …),
`MailService`, `Mail.deliverNow(on:)` and the package-scoped `Mail.headers`.
**This issue needs no edit to `MailDelivery.swift`, `MailService.swift`,
`Mail.swift` or `Mail+Delivery.swift`.** #298 (file, log and recording
delivery) is being implemented at the same time in `Sources/CumulusMail`, so
that is a rule of this plan, not a convenience: SendGrid lives in one new
source file and new test files.

The issue was drafted before ADR 0042. Its header says the ADR supersedes
the *sketch*; four acceptance criteria also carry pre-ADR ideas. This table
is the interpretation the plan is written against. Where they differ the ADR
wins, because `docs/adr/` decisions are settled and `Mail` (merged in #297)
already has the ADR's shape.

| # | Criterion | ADR | Planned |
|---|---|---|---|
| 1 | One POST to `/v3/mail/send`, bearer token, v3 JSON body (`from`, `personalizations[0].to`, `subject`, `content` plain before HTML) | 0042 §7 agrees | As written. `from` is the `from:` argument `deliverNow` passes (`defaultFrom`), not a member of `Mail`. |
| 2 | Message headers go in `headers`, **except those SendGrid reserves ("the ADR lists them"), which are refused with a typed error** | 0042 §5 rejects a headers dictionary: the only header is the typed `listUnsubscribe`. 0043 §4: header names are fixed by the framework, "an app cannot name a header". Neither ADR lists reserved headers and `MailDeliveryError` has no case for one. | **ADR wins.** `Mail.headers` (the RFC 8058 pair, or nothing) is sent as the `headers` object. There is no refusal and no new error case, because no app-supplied header name can reach the adapter. A test pins that the names the framework emits are not in SendGrid's reserved set, so a future typed header that collides is caught. |
| 3 | Per-message metadata is sent as `custom_args` | 0042 §5 "No metadata": `custom_args` are read only by the M5 event webhook and "arrive with it". `Mail` has no metadata member. | **ADR wins.** Not sent. A test pins that the body has no `custom_args` key. |
| 4 | A message with no text part is sent HTML-only, no empty `text/plain` entry | 0042 §2: `Mail.init` requires both parts; `Mail.text` is a non-optional `String`. A mail without a text part cannot be built. | **ADR wins on the type.** The case that can still happen is a text template that renders the empty string. SendGrid refuses a content entry whose value is empty, so the adapter omits the `text/plain` entry when `mail.text.isEmpty`. That is wire encoding, which ADR 0043 leaves to each adapter. |
| 5 | 202 succeeds; 429 and 5xx retryable; 400/401/403 not retried, "carrying SendGrid's error messages"; "the queue treats as" | 0042 §7: 2xx success, 429 or 5xx `.unavailable(status:)`, any other 4xx `.rejected(status:body:)` with the response body. 0042 §6 and 0043 §5 give the `UnretryableError` mapping to `DeliverMailJob`, which is #300. | Cases as the ADR names them. "SendGrid's error messages" is the response body verbatim (SendGrid's `{"errors":[…]}` JSON), not a parsed list. **The queue half belongs to #300**: `MailDeliveryError` is not an `UnretryableError`, CumulusMail has no CumulusQueue edge until #300, and `JobRunner` retries anything that is not `UnretryableError`. This issue's tests pin the case thrown per status; #300 pins what the queue does with each case. |
| 6 | Connection failure or timeout is retryable; the timeout is set and tested | 0042: `.transport(String)`, "no response: retried". No ADR names a timeout value or a way to set one. | `.transport`. The timeout is a package-scoped value of 30 seconds, overridable only from tests in this package. It is not app-facing API (see ADR Coverage). |
| 7 | The key never appears in an error description or a log line | 0042 §7 "The API key is never logged". | As written, and wider than it sounds: see step 4. |
| 8 | Base URL override, package-scoped | Not app-facing. | `package var baseURL`. |
| 9 | A `cumulus new` app in production with `.sendGrid` selected and no key fails at boot naming `SENDGRID_API_KEY` | 0042's `configure.swift` sample does this in app code with `throw ConfigurationMissing(name: "SENDGRID_API_KEY")`. `.sendGrid(apiKey:)` does not throw. `ConfigurationMissing` is not in the ADR's "framework types" list and does not exist in `Sources/`. | App-side, as the ADR's sample has it. See "Criterion 9" below. |
| 10 | One opt-in live test in sandbox mode | 0042 §7 `sandbox: true` sets `mail_settings.sandbox_mode`. | As written. |

One thing the ADR decides that the issue body only half says: `tracking_settings`
is sent with **click and open tracking off** (0042 §7). Prose turns both on;
the ADR turns them on with M5's webhook.

### Criterion 9: what "with `.sendGrid` selected" means

A freshly generated app sends no mail and today does not mention mail in
`configure.swift`. Making every generated app demand `SENDGRID_API_KEY` in
production would change `compose.yaml`, `bin/check-docker`, the README's
deploy recipes and `NewCommandTests`' production runs, and it would answer
the open question of #324 ("should an app that never sends mail have to
configure a delivery?") inside the wrong issue.

So the plan reads the criterion as conditional, the way it is worded: the
generated `configure.swift` carries ADR 0042's SendGrid block **commented
out**, as `compose.yaml` already carries `SECRET_KEY_BASE` "for the app to
uncomment, never live". A generator test uncomments it, builds the app and
shows the boot failure. A default generated app is unchanged at run time.
#324 decides later whether the block becomes live.

The block throws `ConfigurationMissing(name: "SENDGRID_API_KEY")`, the
spelling in ADR 0042's sample. Since the framework declares no such type,
the template declares it in the app (eight lines at the foot of
`configure.swift`). This is flagged for the approval gate: it is the one
judgement call in the plan. The alternatives are `throw Abort(.internalServerError,
reason: "SENDGRID_API_KEY is not set …")` (no new type, a Vapor HTTP error
used at boot) or a framework type, which would be new app-developer API and
would need `/design-api` first.

### Prose behaviour read

`~/Projects/full-stack-vapor/prose-rails/app/services/email_service/sendgrid.rb`:
one `from` (address only, no name), one personalization with one `to`
(address only), `custom_args` on the personalization, `text/plain` then
`text/html` content (the text is `""` when the message has no text part,
which SendGrid would refuse), open and click tracking on, the two
`List-Unsubscribe` headers copied from the message, and a non-2xx response
logged with the recipient, status and body and then ignored. The port
diverges as the ADR records: typed errors instead of a log line, tracking
off, no `custom_args`, and display names are sent when the app set them.

### Facts probed for this plan

Probed 2026-12-09 on macOS, Swift 6.4, Vapor 4.122.1, AsyncHTTPClient
1.36.1, with a throwaway adapter in a `git archive` copy of the tree (the
real `deliverNow`, the real `Client`, a stub on port 0). **Nothing here was
run on Linux.**

- **The stub recipe works.** A second `Application.make(.testing)` with one
  route, started with `try await stub.server.start(address:
  .hostname("127.0.0.1", port: 0))`; the port is
  `stub.http.server.shared.localAddress?.port`; stopped with `await
  stub.server.shutdown()` then `asyncShutdown()`. A send to it took 5 ms.
- **`request.timeout` is honoured.** `client.post(uri) { request in
  request.timeout = .milliseconds(300) }` against a handler that sleeps 3
  seconds threw `HTTPClientError.deadlineExceeded` after 0.302 s.
- **A refused connection takes the whole timeout.** With the stub stopped
  and a 5-second timeout the send failed after 5.00 s with `connection reset
  (error set): Connection refused) (errno: 61)`: the client keeps retrying
  the connection until the deadline. The connection-failure test must set a
  short timeout or it takes 30 seconds.
- **A key that is not a legal header value leaks through the client's
  error.** With the key `"SG.probe-secret-key\n"` (a trailing newline, the
  usual result of reading a key from a file) the client threw
  `HTTPClientError.invalidHeaderFieldValues(["Bearer SG.probe-secret-key\n"])`:
  the key is in the error text, and the newline is printed *escaped* (a
  backslash and an `n`), so replacing the configured key as a substring does
  **not** remove it. Step 4 handles this before the request.
- **The client does not log the key.** At `.trace` the sending application
  logged 80 lines for these sends (AsyncHTTPClient logs the response head
  and its connection state, never the request headers); none held the key.
- `request.content.encode(_, as: .json)` sends `Content-Type:
  application/json; charset=utf-8`.
- **`TimeAmount` cannot be named** in a file that imports only `Vapor`
  (`cannot find type 'TimeAmount' in scope`), and CumulusMail must not
  import NIOCore (swift-nio is not a declared package of the manifest).
  `request.timeout = .milliseconds(n)` compiles, because the type is
  inferred. So the timeout is stored as a number.
- A capturing `LogHandler` must implement `log(event:)` (the older
  `log(level:message:…)` is a deprecation error under warnings-as-errors);
  copy the shape of `QueueLogHandler` in
  `Tests/CumulusQueueTests/QueueTestSupport.swift`, which stores lines in a
  `Synchronization.Mutex`. `NIOLockedValueBox` is not visible through
  `import Vapor`.
- The generated `Entrypoint` reports a `configure` error with
  `app.logger.report(error:)`, which prints `String(reflecting: error)`; for
  a `CustomStringConvertible` type that is its `description`. (Read in
  Vapor's source, not run.)

## Milestone

M3 (PRD §5: "a scheduled newsletter reaches a real inbox"). The Prose need:
every M3 mail (`SubscriberMailer`, `NewsletterMailer`, `PostNotificationMailer`,
`DigestMailer`) must leave the app, and PRD §4.5 as amended by ADR 0042 sends
all of it over SendGrid's HTTP API. #306 (the real-inbox risk) and #314 (the
M3 demo) cannot start without this adapter.

## ADR Coverage

**ADR 0042 decision 7** covers the app-developer API this issue adds:

```swift
extension MailDelivery where Self == SendGridDelivery {
    public static func sendGrid(apiKey: String, sandbox: Bool = false) -> SendGridDelivery
}
```

and the request shape, the status mapping and "the key is never logged".
**ADR 0043** covers what the adapter may assume (a sender is present, no
header value holds a control character) and says it "still encode[s] for
[its] own format".

`SendGridDelivery` is a public type with **no public initializer and no
public member** beyond `deliver`: the ADR gives the factory and nothing else.

Behaviour the criteria ask for that **no ADR covers**:

1. **Reserved-header refusal (criterion 2).** Not designed and, with typed
   headers, not reachable. Not built. If a later mail needs app-named
   headers, that ADR owns the reserved list and the error case.
2. **`custom_args` / metadata (criterion 3).** Decided against for M3 by
   ADR 0042 §5. Not built.
3. **The request timeout (criterion 6).** No ADR names a value or a
   setting. Planned as a package-scoped constant, not API. If an app ever
   needs to change it, that is a `/design-api` question then.
4. **`ConfigurationMissing` (criterion 9).** ADR 0042's sample uses it and
   never declares it. Planned as app code in the generated template, not
   framework API. A framework spelling (`Environment.require`, as the
   issue's superseded sketch had) would need `/design-api`.
5. **A status that is neither 2xx, 4xx nor 5xx** (a 3xx that the HTTP client
   did not follow, a 1xx). ADR 0042 names only the three classes. Planned as
   `.rejected`: nothing about a redirect from the API improves on a retry.
6. **An API key that holds a control character** (found by probe, see
   "Facts probed"). No ADR says what happens. Planned as a `.transport`
   thrown before any request, because the alternative is the key printed in
   an error. No new error case.
7. **A production boot while the delivery is `.log`** (ADR 0042 §7) is
   #324's, not this issue's.

None of these adds app-developer API, so the pipeline does not stop for
`/design-api`. Items 3, 4 and 6 are the ones to confirm at the approval
gate.

## Files to Touch

Framework:

- `Sources/CumulusMail/SendGridDelivery.swift` — **new.** `SendGridDelivery`
  (the adapter), the `.sendGrid(apiKey:sandbox:)` factory, the private
  `Encodable` request body, the status mapping and the key redaction. The
  only source file this issue adds or changes in `Sources/CumulusMail`.

Tests:

- `Tests/CumulusMailTests/SendGridTestSupport.swift` — **new.** The stub
  SendGrid (a second Vapor `Application` bound to `127.0.0.1` on port 0), a
  capturing `LogHandler`, and `withSendGrid(…)`. A new file so
  `MailTestSupport.swift`, which #298 also edits, is not touched; it reuses
  that file's `greeting(…)` read-only.
- `Tests/CumulusMailTests/SendGridDeliveryTests.swift` — **new.** Suite
  `SendGridDeliveryTests` (stub-backed) and suite `SendGridLiveTests` (the
  opt-in live test).

Generator (criterion 9):

- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `import
  CumulusMail`; a commented SendGrid block before
  `try app.cumulus.routes(Routes.self)`; `ConfigurationMissing` at the foot.
- `Sources/cumulus/AppTemplate/.env.example` — a commented
  `# SENDGRID_API_KEY=` entry with two lines saying when it is read.
- `Sources/cumulus/AppTemplate/compose.yaml` — a commented
  `# SENDGRID_API_KEY: ${SENDGRID_API_KEY:?set SENDGRID_API_KEY}` line under
  `environment:`, beside the commented `SECRET_KEY_BASE` line and in its
  style.
- `Sources/cumulus/AppTemplate/README.md` — one short paragraph in the
  deploy section: mail is logged until the SendGrid block in
  `configure.swift` is uncommented, and production then needs
  `SENDGRID_API_KEY`.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one ungated test pinning
  the template text, and one step in the gated
  `generatedAppBuildsAndServesThePage` that uncomments the block and boots.

Docs and ledger:

- `.claude/skills/cumulus-conventions/SKILL.md` — in "Mail (CumulusMail, ADR
  0042 and ADR 0043)": drop "#299" from the "follow" sentence and **add one
  bullet** for `.sendGrid` (do not rewrite the `.log` bullet; #298 edits it).
- `docs/issues/m3/README.md` — tick `#299`.
- `.claude/agent-memory/issue-planner/` — the planner's memory files changed
  while writing this plan; they are versioned on purpose. Stage them by
  explicit path in the PR.

Not touched, on purpose: `Package.swift` (no new target, product or
dependency; `CumulusMailTests` already links `VaporTesting` and Vapor),
`MailDelivery.swift`, `MailService.swift`, `Mail.swift`,
`Mail+Delivery.swift`, `MailTestSupport.swift`, `MailDeliveryTests.swift`,
`MailTests.swift`, `bin/check-docker`, any ADR.

## Order of Operations

0. `git fetch origin && git rebase origin/master`. If #298 has merged, read
   its `Sources/CumulusMail` and `Tests/CumulusMailTests` changes and its
   edit to the template's `configure.swift` before step 7; nothing in steps
   1 to 6 depends on it.

1. **The adapter type and factory** (`SendGridDelivery.swift`).

   ```swift
   public struct SendGridDelivery: MailDelivery {
       let apiKey: String
       let sandbox: Bool
       /// Tests only: where `/v3/mail/send` is appended.
       package var baseURL: String = "https://api.sendgrid.com"
       /// Tests only: the deadline for the whole request. A number, because
       /// `TimeAmount` cannot be named through `import Vapor`.
       package var timeoutMilliseconds: Int64 = 30_000
   }

   extension MailDelivery where Self == SendGridDelivery {
       public static func sendGrid(apiKey: String, sandbox: Bool = false) -> SendGridDelivery
   }
   ```

   `apiKey` and `sandbox` are internal; `baseURL` and `timeoutMilliseconds`
   are `package`. No `public init`. Document the type and the factory with
   `///`: the Rails analogue (`sendgrid-ruby` behind Action Mailer's
   `delivery_method`), the ADR's `configure.swift` sample, that tracking is
   off, what `sandbox` does, and which `MailDeliveryError` case each outcome
   throws. Verify: `swift build` under warnings-as-errors.

2. **The request body.** Private `Encodable` structs with explicit
   `CodingKeys`, encoded with `JSONEncoder` (through
   `request.content.encode(_, as: .json)` or by setting the body and
   `Content-Type: application/json`). The shape, for a mail with every
   optional present and `sandbox: true`:

   ```json
   {
     "personalizations": [{ "to": [{ "email": "reader@example.com", "name": "Ada" }] }],
     "from": { "email": "news@example.com", "name": "Example News" },
     "subject": "Hello",
     "content": [
       { "type": "text/plain", "value": "…" },
       { "type": "text/html", "value": "…" }
     ],
     "headers": {
       "List-Unsubscribe": "<https://example.com/unsubscribe?token=…>",
       "List-Unsubscribe-Post": "List-Unsubscribe=One-Click"
     },
     "tracking_settings": {
       "click_tracking": { "enable": false, "enable_text": false },
       "open_tracking": { "enable": false }
     },
     "mail_settings": { "sandbox_mode": { "enable": true } }
   }
   ```

   Rules, each with a test in step 6:
   - Exactly one personalization with exactly one `to`.
   - `name` is **absent** (not `null`) when `EmailAddress.name` is nil
     (`encodeIfPresent`, which a synthesized `Encodable` gives an optional).
   - `content` is an array: `text/plain` first, then `text/html`. The
     `text/plain` entry is omitted when `mail.text.isEmpty`. The HTML entry
     is always sent.
   - `headers` is built from `mail.headers` (the `package` member in
     `Mail+Delivery.swift`) and is **absent** when that is empty. Do not
     spell the header names again in this file.
   - `tracking_settings` is always sent, with all three flags `false`.
   - `mail_settings` is absent unless `sandbox` is true.
   - No `custom_args`, `reply_to`, `categories`, `cc` or `bcc`.
   - Values are passed verbatim (ADR 0043 §4); JSON string escaping is the
     only encoding.

3. **Send and classify.** `deliver` posts to `baseURL + "/v3/mail/send"`
   with `Authorization: Bearer <apiKey>` and `request.timeout =
   .milliseconds(timeoutMilliseconds)`, through the `client` argument (never
   a client of its own).

   - The call is wrapped in `do`/`catch`; the function is
     `throws(MailDeliveryError)`, so every other error (a refused
     connection, a deadline, an encoding failure) is caught and rethrown as
     `.transport(reason)`.
   - 200 to 299: return. (202 is the normal answer; sandbox mode answers
     200.)
   - 429, or 500 to 599: `.unavailable(status:)`.
   - Anything else: `.rejected(status:, body:)`, the body being the response
     body decoded as UTF-8 (lossily), or `""` when there is none.

4. **Redaction.** The key must not reach an error or a log. The error
   matters more than it looks: `JobRunner` stores `String(describing:
   error)` in `cumulus_jobs.lastError` and logs it, and Vapor's
   `Logger.report(error:)` prints `String(reflecting:)`.

   - **Check the key before the request.** If `apiKey` holds a control
     character other than tab (the same rule as ADR 0043 §3; `Mail.isUnsafe`
     is internal to the module and can be reused), throw
     `.transport("the SendGrid API key holds a control character such as a
     line break; check SENDGRID_API_KEY")` and send nothing. Without this
     the HTTP client refuses the header and its error prints the key with
     the control character escaped, which a substring replacement cannot
     find ("Facts probed"). `.transport` is the only existing case that
     fits; it is retried, which wastes four attempts on a value that will
     not change, and that is accepted rather than adding an error case no
     ADR has (say so in the PR body).
   - One private function replaces every occurrence of `apiKey` in a string
     with `[redacted]` (no-op for an empty key). Apply it to the
     `.transport` reason (built from `String(describing:)` of the caught
     error) and to the `.rejected` body.
   - `SendGridDelivery` conforms to `CustomStringConvertible`,
     `CustomDebugStringConvertible` and `CustomReflectable` so that
     `"\(delivery)"`, `String(reflecting: delivery)` and `dump(delivery)`
     show `SendGridDelivery(apiKey: [redacted], sandbox: …)` and no key.
     Without this, logging the configured delivery prints the key.
   - The adapter writes no log line that interpolates the request or its
     headers. It does not need to log at all; do not add a success line
     (Non-Goals).

5. **Stub SendGrid** (`SendGridTestSupport.swift`).

   ```swift
   /// What the stub answers and what it saw.
   func withSendGrid(
       status: HTTPStatus = .accepted, body: String = "", delay: Duration? = nil,
       echoAuthorization: Bool = false,
       _ test: (Application, SendGridStub) async throws -> Void) async throws
   ```

   - The stub is its own `Application.make(.testing)` with one route,
     `POST v3/mail/send`, that appends the request (method, path,
     `Authorization`, `Content-Type`, body bytes) to an actor, optionally
     sleeps, and answers `status` with `body` (or, with `echoAuthorization`,
     a body containing the `Authorization` header it received).
   - Start it with `try await stub.server.start(address: .hostname("127.0.0.1", port: 0))`
     and read the port from `stub.http.server.shared.localAddress?.port`
     (`#require` it). This is what `app.testing(method: .running(port: 0))`
     does internally; it avoids `ServeCommand`, so no signal handler is left
     behind. Stop with `await stub.server.shutdown()` then
     `try await stub.asyncShutdown()`, on the success and the failure path
     (the `do`/`catch` shape of `withMailApp`): an application dropped
     without `asyncShutdown()` crashes the test process.
   - The sending application is a second `Application.make(.testing, logger:)`
     whose logger is a capturing `LogHandler` at `.trace`, with
     `defaultFrom` set and `delivery` set to a `SendGridDelivery` whose
     `baseURL` is `http://127.0.0.1:<port>` and whose
     `timeoutMilliseconds` is 2 000 unless the test says otherwise. Tests
     send with
     `mail.deliverNow(on: app.cumulus.mail)`, so the real `Client` and the
     real `deliverNow` checks run.
   - `SendGridStub` exposes `requests`, the captured log lines, `port`, and
     a `stop()` for the connection-failure test.
   - Every test gets its own stub and port, so the suite needs no
     `.serialized`.

6. **Tests** (`SendGridDeliveryTests.swift`): the cases in Test Strategy.
   Run `swift test --filter SendGridDeliveryTests` (the filter takes the
   type name, not the suite's display name).

7. **Generator** (criterion 9).

   a. `configure.swift` in the template gains `import CumulusMail` and,
      between the `APP_URL` line and `try app.cumulus.routes(Routes.self)`:

      ```swift
          // Mail leaves through app.cumulus.mail.delivery, which logs each mail
          // and sends nothing until it is set. To send through SendGrid's HTTP
          // API in production, uncomment this block and set SENDGRID_API_KEY
          // (see .env.example); production then refuses to boot without the key.
          // Rails analogue: config.action_mailer.delivery_method.
          // app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
          // if app.environment == .production {
          //     guard let key = Environment.get("SENDGRID_API_KEY") else {
          //         throw ConfigurationMissing(name: "SENDGRID_API_KEY")
          //     }
          //     app.cumulus.mail.delivery = .sendGrid(apiKey: key)
          // }
      ```

      and, after `configure`:

      ```swift
      /// A setting this environment cannot boot without. Rails analogue: the
      /// `KeyError` from `ENV.fetch`.
      struct ConfigurationMissing: Error, CustomStringConvertible {
          var name: String
          var description: String { "\(name) is not set; this environment requires it" }
      }
      ```

      The generated `Entrypoint` reports a `configure` error with
      `app.logger.report(error:)` and exits 1, and that prints the
      description, so the boot failure reads `SENDGRID_API_KEY is not set;
      this environment requires it`.

      If #298 has already put a live `defaultFrom` line or a development
      `.file` arm in this file, keep its lines, drop the commented
      `defaultFrom` line here, and keep only the commented production block.
      The end state both issues converge on is ADR 0042's sample.

   b. `.env.example`, `compose.yaml` and `README.md` as listed in Files to
      Touch. Keep every new line commented or prose: no live variable. The
      README paragraph must not contain the words `prune` or `--force` (a
      text scan in `NewCommandTests` reads READMEs).

   c. `NewCommandTests`: the ungated pin and the gated boot step (Test
      Strategy).

8. **Docs and ledger.** SKILL.md bullet; tick #299 in
   `docs/issues/m3/README.md`; stage the planner memory files.

9. **Gate.** `swift format lint`, `bin/check`, and, because the generator
   template changed, `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests`. State all three results in the PR body, and state
   whether the live test was run (it needs the owner's key; see Risks).
   Linux: build and run `swift test --filter SendGridDeliveryTests` in a
   `swift:6.2-noble` container on its native filesystem (pipe `git archive
   "$(git write-tree)"` in; the container has no `curl`, which this suite
   does not need). The transport error strings differ per platform, so no
   test may compare them (Risks).

## Test Strategy

All Swift Testing. The adapter is tested as integration: the real Vapor
`Client` against an in-process fake SendGrid. **No test in `bin/check`
contacts `api.sendgrid.com`**; the only code path that does is the live test,
which is disabled unless three environment variables are set.

### Suite `SendGridDeliveryTests` ("SendGrid delivery")

Bodies are compared after decoding the bytes the stub received with
`JSONSerialization` (or a `Decodable` mirror), never as a string: key order
in an object is not part of the contract, the order of the `content` array
is.

| Test | Proves |
|---|---|
| `sendGridBodyMatchesSchema` | Exactly one request. Method `POST`, path `/v3/mail/send`, `Authorization` is exactly `Bearer SG.test-key`, `Content-Type` starts with `application/json`. `from` is `defaultFrom`'s address and name; `personalizations` has one element whose `to` has one element with the recipient's address and name; `subject`; `content` is `[text/plain, text/html]` in that order with the mail's rendered `text` and `html`; all three tracking flags are `false`; there is no `custom_args`, no `mail_settings`, and no `headers` key (the mail has no `listUnsubscribe`). The subject used holds a `"`, a `\` and a non-ASCII character and arrives unchanged. |
| `defaultBaseURLIsSendGrid` | `SendGridDelivery.sendGrid(apiKey:)`'s `baseURL` is `https://api.sendgrid.com` and its `timeoutMilliseconds` is 30 000. No request. With the path pinned above, this is the criterion's URL. |
| `namesAreOmittedWhenAbsent` | With no display name on either address, neither object has a `name` key (decode and check `keys`, so a `null` fails). |
| `listUnsubscribeHeadersAreSent` | With `listUnsubscribe` set, `headers` equals exactly the RFC 8058 pair from `Mail.headers`. Also asserts none of those names, compared case-insensitively, is in SendGrid's reserved list, kept as a constant in the test: `x-sg-id`, `x-sg-eid`, `received`, `dkim-signature`, `Content-Type`, `Content-Transfer-Encoding`, `To`, `From`, `Subject`, `Reply-To`, `CC`, `BCC` (re-read SendGrid's v3 Mail Send reference when writing it). |
| `emptyTextPartIsOmitted` | A mail whose `text` is `""` (set the `var` after building it) sends `content` with one entry, `text/html`. |
| `sandboxSetsMailSettings` | `.sendGrid(apiKey:, sandbox: true)` sends `mail_settings.sandbox_mode.enable == true`. |
| `acceptedStatusesSucceed` (arguments 200, 202) | `deliverNow` returns. |
| `busyStatusesAreUnavailable` (429, 500, 502, 503, 504) | Throws exactly `.unavailable(status: n)`. |
| `refusedStatusesAreRejected` (400, 401, 403, 404, 413) | Throws exactly `.rejected(status: n, body: <the stub's body>)`, the stub answering SendGrid's shape, `{"errors":[{"message":"…","field":"from","help":null}]}`; the description contains the message text. |
| `connectionFailureIsTransport` | The stub is stopped before the send (its port is then closed) and the timeout is 500 ms: the client retries a refused connection until the deadline, so the test lasts as long as the timeout. Throws `.transport`; match the case with `if case`, never the string. |
| `timeoutIsTransport` | The stub sleeps 3 seconds; the delivery's `timeoutMilliseconds` is 300. Throws `.transport`, and the send returns in well under the stub's delay (assert under 2 seconds). This is the "timeout is set" proof: remove the `request.timeout` line and the test fails by waiting out the stub and succeeding. |
| `apiKeyIsRedacted` | The key is a distinctive string. (a) Against a stub that echoes the `Authorization` header into a 401 body, the thrown error's `description`, `String(describing:)` and `String(reflecting:)` do not contain the key, and the `.rejected` body contains `[redacted]`. (b) The errors from the 500, closed-port and timeout cases do not contain it. (c) A key with a trailing `\n` throws `.transport` whose description does not contain the key's text before the newline, and the stub saw zero requests. (d) `String(describing:)`, `String(reflecting:)` and `dump` of the delivery do not contain it. (e) No captured log line at `.trace`, across a successful send and each failure, contains it. |
| `nothingIsSentWhenDeliverNowRefuses` | With `defaultFrom` nil, and separately with a CR/LF in the recipient, `deliverNow` throws ADR 0043's error and the stub saw **zero** requests. This is the true form of criterion 2's "before any request". |

Mutants the suite must kill (run each by hand once, with `--filter
SendGridDeliveryTests`, and list the result in the PR body):

| Mutant | Killed by |
|---|---|
| `text/html` before `text/plain` | `sendGridBodyMatchesSchema` |
| `name: null` instead of absent | `namesAreOmittedWhenAbsent` |
| 429 classified `.rejected` | `busyStatusesAreUnavailable` |
| 404 classified `.unavailable` | `refusedStatusesAreRejected` |
| `request.timeout` not set | `timeoutIsTransport` |
| redaction removed from the `.rejected` body | `apiKeyIsRedacted` (a) |
| the control-character check on the key removed | `apiKeyIsRedacted` (c): the client's error then prints the key |
| the `CustomStringConvertible` conformance removed | `apiKeyIsRedacted` (d) |
| tracking flag `true` | `sendGridBodyMatchesSchema` |
| empty `text/plain` entry kept | `emptyTextPartIsOmitted` |

### Suite `SendGridLiveTests` ("SendGrid live")

One test, `sandboxMessageIsAccepted`, enabled only when
`CUMULUS_SENDGRID_LIVE == "1"` (`.enabled(if:)`, the idiom
`NewCommandTests` uses for `CUMULUS_GENERATOR_BUILD`). It reads
`SENDGRID_API_KEY`, `CUMULUS_SENDGRID_LIVE_TO` and
`CUMULUS_SENDGRID_LIVE_FROM` with `#require` (a missing one fails the test
with its name: the developer opted in), sends `greeting()` through
`.sendGrid(apiKey: key, sandbox: true)` at the default base URL, and expects
no throw. Sandbox mode validates the request and delivers nothing. `bin/check`
never sets the variable, so the test never runs there.

### Generator (`NewCommandTests`)

- **Ungated** `appCarriesTheSendGridBlockCommented`: the generated
  `configure.swift` contains the commented block verbatim (one constant in
  the test), before `try app.cumulus.routes(Routes.self)`; contains `import
  CumulusMail` and `struct ConfigurationMissing`; and has **no uncommented
  line** containing `.sendGrid(` or `SENDGRID_API_KEY`. `.env.example` has
  `# SENDGRID_API_KEY=` and no live `SENDGRID_API_KEY=`; `compose.yaml` has
  no live `SENDGRID_API_KEY:` line (the shape of the existing
  `SECRET_KEY_BASE` pin).
- **Gated** (`CUMULUS_GENERATOR_BUILD=1`), a new last step
  `sendGridBootInGeneratedApp(app:url:)` in
  `generatedAppBuildsAndServesThePage`, after `routesInGeneratedApp`, inside
  the `databaseReachable` part (a production boot connects to MongoDB first,
  and needs the asset manifest the seed step has already built):
  1. Replace the commented block in the generated `configure.swift` with its
     uncommented form (exact-string replacement of the same constant;
     `#require` that the replacement changed the file) and rebuild.
  2. `App routes --env production` with `MONGO_URL` and `APP_URL` set and
     `SENDGRID_API_KEY` **unset** (the helper's `unsetting:`): exit status 1,
     output contains `SENDGRID_API_KEY is not set`, no `Fatal error`.
  3. The same with `SENDGRID_API_KEY=SG.not-a-real-key`: exit 0. A boot
     sends nothing, so no request leaves the machine.
  4. `App routes` (development) with the key unset: exit 0.
  5. Restore the file (`defer`), as `seedGeneratedDatabase` does for
     `seeds.swift`.

  The existing build in the same test proves the default app (block
  commented, `import CumulusMail` and `ConfigurationMissing` unused) still
  builds and passes its tests.

### Existing tests

No existing test or golden should change. `PublicTypeNameTests` scans
`Sources/CumulusMail`; `SendGridDelivery` is not a Foundation or Vapor name.
The generator goldens under `Tests/CumulusCLITests/Goldens` hold no
`configure.swift`. `appReadsAppURL` pins the `APP_URL` line and its position
before `routes`, which the new block does not move. If any existing pin does
fail, that is a finding to report, not a string to update.

## Non-Goals

- **No edit to `MailDelivery.swift`, `MailService.swift`, `Mail.swift`,
  `Mail+Delivery.swift` or `MailTestSupport.swift`.** If something seems to
  need one, stop and say so; #298 is changing those files.
- No new `MailDeliveryError` case (no `.reservedHeader`, no `.timeout`, no
  `.missingKey`), no `headers` or `metadata` on `Mail`, no `custom_args`.
- No `UnretryableError` conformance or mapping, and no CumulusQueue
  dependency: #300.
- No parsing of SendGrid's error JSON into a typed list; the body is carried
  verbatim, as ADR 0042 says.
- No retry, backoff or `Retry-After` handling inside the adapter; the queue
  retries.
- No public initializer, no public `baseURL` or timeout, no
  `Environment.require`, no framework `ConfigurationMissing`.
- No reading of the environment in the framework: the app reads
  `SENDGRID_API_KEY`.
- No validation or trimming of the key in the factory (it cannot throw); a
  bad key is a 401 at send, or a `.transport` when it holds a control
  character. The key is not trimmed: ADR 0043 refuses rather than repairs.
- No live SendGrid block in the generated app, no `SENDGRID_API_KEY` in
  `bin/check-docker`, no live `compose.yaml` variable, no production refusal
  for `.log`: #324.
- No `.file` delivery arm, recording outbox or development default in the
  template: #298.
- No open or click tracking, categories, templates, batch personalizations,
  attachments, reply-to, the event webhook, or SMTP.
- No success log line and no logging of the `X-Message-Id` response header.
  If #306 wants it for tracing a real send, it asks for it.
- No cap on the size of the `.rejected` body (see Risks; file a follow-up if
  the review wants one, since ADR 0042 says "with the response body").
- No edit to any accepted ADR. The gaps listed under ADR Coverage are
  reported in the PR body.

## Risks

- **Concurrent #298.** Three shared files can conflict: the template's
  `configure.swift`, `.claude/skills/cumulus-conventions/SKILL.md` and
  `docs/issues/m3/README.md`. All three edits here are additive lines.
  Whichever PR lands second rebases; step 7a says how the `configure.swift`
  block merges. If #298 adds a public log-capturing helper, do not switch to
  it in this PR.
- **A refused connection is reported only at the deadline** (probed): with
  the 30-second default, a send to an unreachable SendGrid holds its worker
  slot for 30 seconds before `.transport`. That is the cost of one timeout
  for the whole request; `ClientRequest` has no separate connect timeout.
- **Nothing was probed on Linux.** The stub recipe, the deadline and the
  header-validation error come from macOS. Step 9's container run is the
  proof; the header-validation text may differ there, which is why the key
  is checked before the request instead of relying on that text.
- **Transport error text is platform- and version-specific.** The reason
  string comes from AsyncHTTPClient and NIO. Tests match the case and
  assert on what the string must *not* contain; none compares it.
- **Timing in `timeoutIsTransport`.** A 300 ms deadline against a 3-second
  stub leaves a wide margin, but the machine runs other builds under load.
  If it flakes, widen the stub's delay, not the assertion.
- **The stub's sleeping handler holds the stub's shutdown** until the 3
  seconds pass, or is cancelled when the connection closes. Stop the server
  after the assertion and accept up to 3 seconds for that one test; do not
  add a sleep to wait for it.
- **Redaction is by substring.** It covers the key as configured. It cannot
  cover a transformed key (base64, URL-encoded). Nothing in the path
  transforms it; say so in the type's doc comment rather than claiming more.
- **A large `.rejected` body.** A proxy or an outage page can return
  kilobytes of HTML, and #300's job will store the description in
  `cumulus_jobs.lastError`. Not capped here because the ADR says the body is
  carried; note it in the PR for #300.
- **The live test needs the owner.** It needs a SendGrid key (#306). The
  implementer will normally not have one: say "live test not run" in the PR
  body rather than implying it passed. Sandbox mode's exact acceptance rules
  (whether the sender must be verified) are unprobed.
- **SendGrid's reserved-header list and the empty-content rule are from
  SendGrid's public reference, not probed** (no test may call the real API).
  The live test is the only check against the real schema.
- **The generated app gains an unused import and an unused type.** Generated
  apps do not treat warnings as errors and neither produces a warning, but
  the gated generator build is what proves it; do not skip it.
- **`ConfigurationMissing` is a judgement call** (see Understanding). If the
  owner prefers `Abort` or a framework type, only step 7a and the two
  generator tests change.

## Complexity Assessment

**medium** — one new source file with a fixed JSON shape and a three-way
status mapping, no new API beyond a factory the ADR already wrote, and no
shared-file edits; what keeps it above low is the in-process stub server, the
redaction surface (errors that end up in the jobs collection, the type's own
description, client logs), the timeout proof, and a gated generate-then-build
step. The issue's `complexity:high` label predates ADR 0042 and #297, which
removed the header dictionary, metadata, reserved-header refusal and the
delivery seam from this issue's scope; it remains security-adjacent (a
secret), which is the argument for keeping the label's review routing.
