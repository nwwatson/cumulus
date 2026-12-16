---
name: cumulus-mail-facts
description: Facts for planning CumulusMail work (ADR 0042/0043, #297–#300, #303, #324, mail ports) — what the ADR leaves undesigned, the acceptance criteria it overrides, mail view names, the CRLF Character trap, the boot-refusal blast radius, and probed HTTP-adapter facts (stub server recipe, timeouts, secrets leaking through client errors)
metadata:
  type: project
---

Read and probed 2026-12-09 while planning #297 (master 5049dd7, Swift 6.4.2
macOS; nothing here was run on Linux).

**ADR 0042 vs the M3 mail issue bodies.** #297–#300 were drafted before the
ADR; their headers say only that the ADR supersedes the *sketch*. The
acceptance criteria still carry pre-ADR ideas the ADR decided against:
a `headers` dictionary (ADR: one typed `listUnsubscribe`), a `from` on the
mail (ADR: `defaultFrom` at delivery), absolute `assetPath` in mail
(ADR decision 3: relative, nothing changes), a refusal for request-only
context members (ADR: they render empty), an "inline mode" for tests
(ADR: none). Build a criterion-by-ADR table first.

**What ADR 0042 leaves undesigned** (flagged for `/design-api` in the #297
plan; check `docs/adr/` for an extends-record before planning #298–#300):
what `defaultFrom` is when unset and the error for it; any refusal of CR/LF
in recipient, subject or `listUnsubscribe` (`Mail.init` and
`EmailAddress.init` do not throw, `MailDeliveryError` has four cases);
`BaseURLError`'s cases; who refuses a production boot while the delivery is
`.log` (decision 7 says it happens, no draft lists it).

**Probed**
- Mail views need no compiler change: `x_mailer/a.html` → `XMailerA:
  Template`, `x_mailer/a.text.txt` → `XMailerAText: TextTemplate`,
  `layouts/mailer.html` → `Layouts.Mailer`, `components/mailer/cta_button.html`
  → `MailerCtaButton`. `style={ "…\(x)…" }` on an attribute compiles to
  `buffer.escaped(…)`.
- The compiler tool's third argument is the **view-relative path**
  (`welcome_mailer/welcome.html`), not the views directory; giving a
  directory yields a type named after the whole path and `Template` for a
  `.txt`.
- A layout renders its body with `@children`; `{ children }` only warns.
- `"a\r\nb".contains("\n")` is `false` (`"\r\n"` is one `Character`). Any
  line-break check scans `unicodeScalars` or `utf8`, and its tests include
  the `"\r\n"` input.
- Foundation alone declares none of `Mail`, `BaseURL`, `MailService`,
  `LogDelivery`, `MailDeliveryError`, `BaseURLError`. swift-certificates has
  `X509.EmailAddress`.

**Boot-refusal blast radius.** CumulusCore's only hook every app passes is
`app.cumulus.routes(_:)`; a boot rule installed there reaches every
non-development app. For a new required setting that means: the production
helpers in `SignedCookiesTests`, `SecretsTests`, `FormTokenTests`; the
generated app (`configure.swift`, `compose.yaml`, `.env.example`, README,
`NewCommandTests`' two `--env production` runs); `bin/check-docker`; and
prose-swift's compose deploy, which depends on the main cumulus checkout.
`MONGO_URL` and `SECRET_KEY_BASE` are the precedent for "every environment
other than development and testing", and both exempt the `assets` command.

**Fixture.** Mail views must not read a `RequestLocal` (`Current.site`): it
traps outside a request. `layouts/public.html` reads it, so a mail layout is
a separate file. CumulusMailTests has no plugin: hand-written `Template`
conformers there, compiled views in CumulusFixtures.

**HTTP delivery adapters (probed 2026-12-09 planning #299, macOS 6.4,
Vapor 4.122.1, AsyncHTTPClient 1.36.1; Linux unprobed)**
- Stub HTTP server for a test: a second `Application.make(.testing)` with a
  route, `try await stub.server.start(address: .hostname("127.0.0.1", port:
  0))`, port from `stub.http.server.shared.localAddress?.port`, then `await
  stub.server.shutdown()` + `asyncShutdown()`. No `ServeCommand`, so no
  signal handlers are left behind (unlike the queue's `startup()` recipe).
- `ClientRequest.timeout` is honoured (`HTTPClientError.deadlineExceeded` at
  the deadline). A **refused connection is also reported only at the
  deadline**: the client retries connecting until then, so a closed-port
  test lasts as long as the timeout.
- A header value the client refuses (a key with a trailing newline) throws
  `HTTPClientError.invalidHeaderFieldValues(["Bearer <key>\n"])`: the secret
  is in the error text with the control character **escaped**, so substring
  redaction of the raw value misses it. Check the secret before the request.
- AsyncHTTPClient at `.trace` logs the response head, never request headers.
- `JobRunner` stores `String(describing: error)` in `cumulus_jobs.lastError`
  and logs it; `Logger.report(error:)` prints `String(reflecting:)`. An
  error description is therefore persisted: nothing secret may be in one.
- `TimeAmount` and `NIOLockedValueBox` cannot be named through `import
  Vapor` (swift-nio is not a declared package); `request.timeout =
  .milliseconds(n)` compiles by inference. A `LogHandler` must implement
  `log(event:)` (the old method is a deprecation error); `QueueLogHandler`
  is the shape to copy.
- `content.encode(_, as: .json)` sends `application/json; charset=utf-8`.

**Generated app and mail (2026-12-09).** `cumulus new`'s `configure.swift`
does not mention mail; three open issues want to edit the same spot (#298
development `.file`, #299 SendGrid, #324 the `.log` refusal). ADR 0042's
sample uses `ConfigurationMissing(name:)`, which no framework target
declares. The template precedent for "there to uncomment, never live" is
`SECRET_KEY_BASE` in `compose.yaml`, pinned by `NewCommandTests`.
`MailDeliveryError` is not an `UnretryableError`; the mapping is #300's.

Related: [[cumulus-queue-facts]], [[cumulus-vapor-http-and-boot-facts]],
[[cumulus-cookie-and-secrets-facts]], [[public-type-naming-facts]],
[[cumulus-port-admin-layout-facts]].

## #298 planning (2026-12-09, master b907cc8)

- **#297 already shipped `LogDelivery`/`.log` as the default** and all six
  `MailDeliveryError` cases (`.notWritten` included). A later mail issue that
  lists "log delivery" needs only a test. `Mail.headers` (package) is the
  shared RFC 8058 pair for adapters.
- **Issue criteria the ADR overrides**: `firstLink(containing:)` and "HTML or
  text part" → ADR 0042 §8's `SentMail.linkPaths` (HTML `href`s on the base
  URL only).
- **ADR 0042's `<UTC timestamp>-<recipient>.eml` is not literally usable**:
  same-ms collisions, and the recipient is stranger-typed (ADR 0043 refuses
  control characters only, so `/` and `..` survive). Plans sanitise and
  suffix; say so in ADR Coverage.
- **`BaseURL.origin` is internal and `RoutePath.init` is internal**: no other
  target can learn the origin string. A consumer outside CumulusCore needs
  `package let origin`.
- **CumulusTesting's public surface is an exact-list pin** in
  `Tests/CumulusDataTests/PublicTypeNameTests.swift`
  (`scannerFindsCumulusTestingsSurface`); any new public type there edits it.
  `Outbox`, `SentMail`, `FileDelivery` probed free beside Foundation + Vapor.
- **Probed on 6.4.2 macOS and 6.2.4 noble**: `Data.write(options:
  .withoutOverwriting)` on an existing file throws `CocoaError`
  `.fileWriteFileExists` (516) and keeps the first file — a cross-process
  exclusive create. `createDirectory` under a regular file throws on both
  (works as root, unlike permission bits); `localizedDescription` differs per
  platform.
- swift-log in the graph deprecates the old `LogHandler.log(level:…)`
  default: a test handler implements `log(event: LogEvent)` (copy
  `CapturingLogHandler` from `Tests/CumulusCoreTests/AssetsTests.swift`).
  `app.logger` is settable, and `deliverNow` passes it to the adapter.
- `Application` is Sendable; `shutdown`/`asyncShutdown` call
  `storage.clear()`, which breaks a storage ↔ stored-value-holding-app cycle.
- `cumulus dev` watches only `app`, `Package.swift`, `Package.resolved` and
  runs the app with cwd = app root: files under `tmp/` never trigger a
  rebuild.
- A Mongo-free "fixture round trip" is possible: file-private routes in a
  CumulusFixturesTests file (precedent `FormTokenIntegrationTests`) plus the
  fixture's mailer and compiled views; concrete action return types (#194).
- Quoted-printable would rewrite `?token=x` as `?token=3Dx`; a
  developer-readable `.eml` uses 8bit bodies.

## #300 planning (2026-12-09, master ad552f7; probed macOS 6.4 only)

- **A framework target cannot register anything by itself**: Swift has no
  module initializer, so "CumulusMail registers its job" needs a call the
  app already makes. ADR 0040 §1 rejects registering on first enqueue. The
  plan hangs it on the `defaultFrom` setter. Check which setters the
  generated app already calls before choosing a trigger: `cumulus new` sets
  `mail.delivery = .file` in development, so a trigger there would start
  workers in every fresh app and falsify its README.
- The queue installs (boot handler, `serve` wrapped, `cumulus_jobs`
  prepared) only from a setter run in `configure`; anything that registers
  a framework job must call `installOnce()` too, and after boot it starts
  no worker.
- `QueueError.unregistered` and the runner's "not registered" text both
  tell the reader to edit `app.cumulus.queue.jobs`: wrong for a framework
  job, so a framework caller pre-checks `registeredType(named:)` and throws
  its own true error.
- `performEnqueued` rethrows what `perform` threw unchanged, so any wrapper
  error a framework job throws is visible to app tests; a non-public
  wrapper is catchable but not nameable. The wrapper must forward
  `description` (the runner stores `String(describing:)` as `lastError`).
- Probed: `package struct …: Job` holding a `Mail` compiles in CumulusMail
  with only `import CumulusQueue`; a `Mail` with non-ASCII text and a `nil`
  optional round trips `==` through the job; a bare `catch` around a
  `throws(MailDeliveryError)` call infers the typed error; all existing
  mail tests pass with the queue installed on database-less apps.
- Archive-copy probe with the worktree's `.build` cloned: `swift build
  --build-tests` after a `Package.swift` edge change took 206 s (the edge
  rebuilds most test products); `swift test --skip-build --filter` then
  runs in seconds.
- Issue criteria overridden again: "headers, metadata" equality (ADR 0042
  decision 5 has neither).

## #324 planning (2026-12-10, master a01a6e7; read, nothing run)

- #297–#300 are merged: `.sendGrid`, `.file`, `.log`, `recording()` all exist.
- **CumulusMail's only hook an app passes is the `defaultFrom` setter**
  (it already registers the delivery job). Core cannot see Mail, so a mail
  boot rule for apps that never touch `app.cumulus.mail` needs a Core hook.
- `deliverNow` and `deliverLater` throw `.noSender` before any adapter runs,
  so a no-sender app never reaches `LogDelivery`: the ground for narrowing a
  mail rule to "a sender is set".
- `AssetBootHandler.isAssetsCommand` is `package`: callable from CumulusMail.
- `QueueBootHandler.didBoot` only checks registry and schedules (no
  database), so a boot test with a sender can be Mongo-free.
- Generated app: no sender, SendGrid block commented and byte-pinned
  (`sendGridBlockCommented`); its block sets a delivery for production only.
- Production's default log level hides `.info`: never write "mail is logged"
  in a diagnostic about `LogDelivery`.
- Narrowing an accepted ADR = a new extends-record (README: never edited);
  ADR numbers 0050/0051 were claimed before they appeared in `ls docs/adr`,
  so take the next number from the coordinator, not only from `ls`.

## #370 planning (2026-12-16, branch 9d06970; macOS 6.4.4 only, no Mongo, no Linux)

- **A request body's raw bytes cannot be pinned.** Vapor's JSON content
  encoder is a plain `JSONEncoder`; two requests in one process came out
  with different top-level key orders. "Byte-identical body" in an issue
  means same keys and values: compare a canonical
  `JSONSerialization` re-serialisation (`[.sortedKeys,
  .withoutEscapingSlashes]`) against a literal, and run that pin green
  before the source change.
- **A queued mail is BSON, not JSON**: `cumulus_jobs.payload.mail.*` via
  `BSONEncoder`. A "stored before the upgrade still decodes" criterion needs
  a BSON test (encode, drop keys from the sub-document, decode: Mongo-free),
  beside any JSON one. Adding a non-optional member to `Mail` needs a
  hand-written `init(from:)`; the synthesised `CodingKeys` is usable in it
  while `encode(to:)` stays synthesised.
- An `OptionSet` over `Int` stores as a bare integer in JSON and BSON; its
  raw values are then persisted and need a pin. BSON dictionary keys with
  `.` or `$` round-trip through the codec and the server insert (probed in
  the #370 review); a key containing NUL makes the insert fail.
- A public type added to CumulusMail needed no edit in
  `PublicTypeNameTests` (directory scan; `MailTracking` probed free).
- `.claude/skills/cumulus-conventions/SKILL.md` restates adapter behaviour
  ("tracking off, no `custom_args`"): a mail change must grep it.
- **Probe environment traps**: `nc -z localhost 27017` reported success
  with no listener (`lsof` showed none) and the `cumulus-test-mongo`
  container published no host port; the skip text "MongoDB unreachable" is
  the truth. Docker's daemon store can be read-only (no `run`, no `exec`).
  A scratch copy with `cp -cR` of the main checkout's `.build` still took
  16 min for `swift build --build-tests` on a loaded machine (a transient
  link failure cleared on re-run), and a `sleep` over about 170 s is moved
  to the background by the tool.
