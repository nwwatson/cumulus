# Issue #298: Mail: file and log delivery for development, and a recording delivery for tests

Planned 2026-12-09 against master `b907cc8` (PR #323, issue #297, merged) on
branch `issue-298-mail-file-log-recording-delivery`. Probes ran on Swift 6.4.2
(macOS) and, where stated, Swift 6.2.4 in `swift:6.2-noble`.

## Understanding

Three deliveries, all settled by ADR 0042 decisions 7 and 8 and ADR 0043:

1. **`.file(directory:)`** — new. Writes one `.eml` file per mail so a
   developer can read a magic link without a SendGrid account.
2. **`.log`** — **already exists** (`LogDelivery` in
   `Sources/CumulusMail/MailDelivery.swift`, landed by #297, and it is already
   the default delivery). It logs `"mail to <address>: <subject>\n<text>"` at
   `.info` and never the HTML part. This issue adds only the missing test
   with a captured logger. No source change to `LogDelivery`.
3. **A recording delivery for tests** — new, in CumulusTesting:
   `app.cumulus.mail.recording()` returns an `Outbox`; `SentMail.linkPaths`
   gives the links a test follows.

Plus the generator: `cumulus new`'s `configure.swift` picks file delivery in
development, `.gitignore` lists `tmp/mail/`, and a generated app's tests can
reach the recorder.

### Where the ADR overrides the issue body

The issue's header says ADR 0042 supersedes its sketch. Its acceptance
criteria still carry three pre-ADR ideas. Plan against the ADR:

| Issue text | ADR | Planned |
|---|---|---|
| `mail.firstLink(containing:)`, "finds an absolute URL in the HTML **or text** part" | Decision 8: `SentMail.linkPaths: [String]` — the **HTML part's `href`s** that start with `app.cumulus.baseURL`, as path and query, in document order | `linkPaths` only. No `firstLink`. The text part is not scanned. "A mail with no such link returns nil" becomes `linkPaths.first { … } == nil` / `linkPaths.isEmpty`; both are tested. |
| "the recorder is a value the test holds" via `outbox.last(to:)` returning a mail | `last(to:)` returns `SentMail` (`mail`, `from`, `linkPaths`) | As the ADR. |
| "holding from, to, subject, headers, the text part and the HTML part" | "one RFC 5322 `multipart/alternative` file per mail, `<UTC timestamp>-<recipient>.eml`" | An `.eml` holding exactly those. |
| "throws the ADR's typed delivery error naming the path" | `MailDeliveryError.notWritten(path:reason:)` — exists on master | Used as is. |

### What already holds on master (do not rebuild)

- `MailDelivery`, `MailDeliveryError` (all six cases, including
  `.notWritten(path:reason:)`), `LogDelivery`, `.log`, `MailService`,
  `Mail.deliverNow(on:)`, and `Mail.headers` (`package`; the RFC 8058 pair in
  write order).
- `deliverNow` refuses a missing sender and control characters **before** the
  adapter runs (ADR 0043 decision 2). Adapters receive checked values and
  only encode for their own format (decision 4).
- `CumulusFixtures` has `NoteMailer` with plugin-compiled views
  (`views/note_mailer/shared.html`, `.text.txt`, `layouts/mailer.html`).

### Facts probed while planning (rely on them; re-probe only if they fail)

- `Outbox`, `SentMail` and `FileDelivery` are not declared by Foundation or
  Vapor ("cannot find type" on 6.4.2 beside `import Foundation; import Vapor`),
  so ADR 0023's naming rule holds.
- `Data.write(to:options: .withoutOverwriting)` on an existing file throws
  `CocoaError` with `.code == .fileWriteFileExists` and leaves the first file
  intact — **on both 6.4.2 macOS and 6.2.4 Linux**. This is the collision
  mechanism below.
- `FileManager.createDirectory(atPath: "<regular file>/sub",
  withIntermediateDirectories: true)` throws on both platforms (also as root,
  which a permission-bit test would not: the container runs as root). The
  error's `localizedDescription` differs per platform — never pin it.
- Vapor's `Application` is `Sendable`, and both `shutdown()` and
  `asyncShutdown()` call `storage.clear()`
  (`.build/checkouts/vapor/Sources/Vapor/Application.swift`), so a delivery
  stored in `app.storage` that holds the `Application` is released at
  shutdown.
- The resolved swift-log deprecates the old `LogHandler.log(level:message:…)`
  default; under warnings-as-errors a test handler must implement
  `func log(event: LogEvent)` (precedent: `CapturingLogHandler` in
  `Tests/CumulusCoreTests/AssetsTests.swift`).
- `Mutex` (`import Synchronization`) cannot be a stored property of a struct
  (non-copyable); it lives in a `final class`. It is already used in
  CumulusCore and CumulusQueue, so it builds on Linux 6.2.4.
- `cumulus dev` watches only `app`, `Package.swift` and `Package.resolved`
  (`Sources/cumulus/Dev/FileSnapshot.swift`) and runs `App serve` with the app
  root as its working directory, so a relative `tmp/mail` lands in
  `<app>/tmp/mail` and writing there does not trigger a rebuild.

## Milestone

**M3** ("a scheduled newsletter reaches a real inbox", PRD §5). The Prose
need: the subscriber magic-link flow (#307 ports
`SubscriberMailer#confirmation` / `#magic_link`). A developer must read the
link from a mail in development, and #307's test must follow the link from the
recorded mail. Prose: `config/environments/test.rb` sets
`config.action_mailer.delivery_method = :test`.

## ADR Coverage

**ADR 0042 decisions 7 and 8, as amended by ADR 0043, cover every
app-developer-facing API this issue adds.** No `/design-api` is needed:

- `extension MailDelivery where Self == FileDelivery { static func file(directory: String) -> FileDelivery }`
- `MailDeliveryError.notWritten(path:reason:)` (exists)
- CumulusTesting: `extension MailService { public func recording() -> Outbox }`,
  `public final class Outbox: Sendable { var all: [SentMail]; func last(to: String) -> SentMail? }`,
  `public struct SentMail: Sendable { let mail: Mail; let from: EmailAddress; let linkPaths: [String] }`

Not designed by the ADR, and **not built**: `firstLink(containing:)` (the
ADR's `linkPaths` replaces it) and any scan of the text part.

**Gaps: behaviour the ADR leaves open.** None is a Swift API an app spells,
so none stops the pipeline, but each is decided here rather than in an ADR.
State all of them in the PR body so the decision is on record; if the
reviewer wants them in `docs/adr/`, that is a new `extends 0042` record
(next free number: 0044 at planning time — check `ls docs/adr`), never an
edit to 0042.

1. **The ADR's file name cannot be used literally.** `<UTC
   timestamp>-<recipient>.eml` collides for two mails to one recipient in the
   same millisecond (acceptance criterion 2), and the recipient is typed by a
   stranger in Prose's subscription form: ADR 0043 refuses control characters
   only, so `../../x@example.com` or an address with `/` would otherwise
   become a path. Decided here: the recipient is sanitised for the name, and a
   `-2`, `-3`, … suffix is added only on collision (details in Order of
   Operations step 2).
2. **The timestamp's format** is not given. Decided: `yyyyMMdd'T'HHmmss.SSS'Z'`
   (UTC, sortable, no `:`).
3. **The transfer encoding** is not given. Decided: bodies are written
   `8bit`, not quoted-printable or base64, because the file exists to be read
   and copied from: quoted-printable would turn `?token=abc` into
   `?token=3Dabc`.
4. **`linkPaths`' reading rule**: which `href` spellings count, that
   references are decoded, that a fragment is dropped, and that
   `app.cumulus.baseURL` is read when the mail is delivered. Decided in step 4.
5. **`last(to:)`' match** is exact string equality on `mail.to.address`.
6. **`recording()` called twice** replaces the first outbox, which stops
   receiving.

**One non-public prerequisite outside CumulusMail/CumulusTesting.**
`BaseURL.origin` is `internal` to CumulusCore and `RoutePath.init` is
internal, so CumulusTesting has no way to learn the origin string that
`linkPaths` must compare against. The plan widens `origin` to `package` (one
word, no public API). This touches `Sources/CumulusCore/BaseURL.swift`, which
is outside the directories the coordinating session listed — flagged in Risks.

## Files to Touch

Source:

- `Sources/CumulusMail/FileDelivery.swift` — **new**. `public struct
  FileDelivery: MailDelivery`, the `.file(directory:)` static, and the `.eml`
  writer. Nothing is added to `MailDelivery.swift` or `MailService.swift`
  (#299 works there concurrently).
- `Sources/CumulusTesting/Outbox.swift` — **new**. `Outbox`, `SentMail`,
  `MailService.recording()`, and the internal `OutboxDelivery`.
- `Sources/CumulusCore/BaseURL.swift` — `let origin` becomes `package let
  origin` (and its `///` says CumulusTesting reads it for `linkPaths`).
  Nothing else.
- `Package.swift` — `CumulusTesting` gains the `"CumulusMail"` dependency
  (ADR 0042 Consequences says so) and its comment a clause naming `Outbox`;
  `CumulusMailTests` gains `"CumulusTesting"`.

Generator:

- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `import
  CumulusMail`; file delivery in development, before `routes(_:)`.
- `Sources/cumulus/AppTemplate/.gitignore` — add `tmp/mail/`.

Tests:

- `Tests/CumulusMailTests/FileDeliveryTests.swift` — **new**, suite "File
  delivery".
- `Tests/CumulusMailTests/LogDeliveryTests.swift` — **new**, suite "Log
  delivery".
- `Tests/CumulusMailTests/OutboxTests.swift` — **new**, suite "Outbox".
- `Tests/CumulusMailTests/MailTestSupport.swift` — add a `LogRecorder` /
  `CapturingLogHandler` pair (copy the shape in
  `Tests/CumulusCoreTests/AssetsTests.swift`, with an accessor returning
  `(Logger.Level, String)` pairs), a `LinkMail: Template` whose HTML is given
  by the test, and a temp-directory helper. The existing test-local
  `RecordingDelivery`/`DeliveryLog` stay; update the comment that says "The
  framework's recording outbox is #298's" to name `Outbox`.
- `Tests/CumulusFixturesTests/MailRoundTripTests.swift` — **new**, suite
  "Mail round trip": the `TestBrowser` round trip.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — the pin in
  `scannerFindsCumulusTestingsSurface` becomes `["Outbox", "RenderedForm",
  "SentMail", "TestBrowser"]`, its title "four public types", and
  `testDatabaseIsOutOfReach`'s reachable control may add the two names.
  Required: the pin is an exact list. Outside the coordinator's listed
  directories — flagged in Risks.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one new text-pin test, and
  an outbox probe planted beside `plantRenderedFormProbe` in
  `generatedAppBuildsAndServesThePage`.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` § Mail — replace "the file
  and SendGrid adapters (#298, #299) … follow" with what landed; add bullets
  for `.file(directory:)`, and for `recording()` / `outbox.last(to:)` /
  `sent.linkPaths` in § Mail or § Testing rules. (#299 edits the same
  paragraph; keep the edit to the #298 words.)
- `Sources/CumulusFixtures/README.md` — one sentence under "One mailer"
  naming `MailRoundTripTests` and that its routes are the test's own.
- `docs/issues/m3/README.md` — tick `- [ ] #298` (line 137) in the PR that
  closes it.

Not touched: `Sources/CumulusMail/MailDelivery.swift`, `MailService.swift`,
`Mail.swift`, `Mail+Delivery.swift`; `Sources/CumulusTesting/TestBrowser.swift`,
`RenderedForm.swift`, `TestDatabase.swift` and any queue file there;
everything under `Sources/CumulusFixtures/` except the README.

## Order of Operations

0. **Rebase check.** `git fetch origin && git log --oneline -1 origin/master`.
   If #299, #294, #318 or #324 has merged, re-read `MailDelivery.swift`,
   `Package.swift` (the `CumulusTesting` dependency list) and
   `PublicTypeNameTests.swift` before editing them: all three are shared.

1. **`package let origin`** in `Sources/CumulusCore/BaseURL.swift`.
   `swift build` proves nothing else changes.

2. **`FileDelivery`** (`Sources/CumulusMail/FileDelivery.swift`).

   ```swift
   public struct FileDelivery: MailDelivery {
       let directory: String
       /// The clock. `package` so a test can hold it still.
       package var now: @Sendable () -> Date = { Date() }
       package init(directory: String, now: @escaping @Sendable () -> Date = { Date() })
       public func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
           async throws(MailDeliveryError)
   }
   extension MailDelivery where Self == FileDelivery {
       public static func file(directory: String) -> FileDelivery
   }
   ```

   No public init beyond `.file(directory:)` (the ADR lists none). `///` on
   the type and the static: Rails analogue `delivery_method :file`; a
   relative directory resolves against the process's working directory (the
   app root under `cumulus dev`); the files may hold live sign-in links, so
   the directory is git-ignored.

   `deliver`:
   - Resolve `let root = URL(fileURLWithPath: directory)`.
   - `FileManager.default.createDirectory(at: root,
     withIntermediateDirectories: true)`; on failure throw
     `.notWritten(path: root.path, reason: String(describing: error))` (or
     `localizedDescription`; the text is not pinned).
   - **File name**: `<timestamp>-<recipient><suffix>.eml`.
     - `timestamp`: from `now()`, UTC, `yyyyMMdd'T'HHmmss.SSS'Z'`, e.g.
       `20261209T153045.123Z`. Compute milliseconds as
       `Int((date.timeIntervalSince1970 * 1000).rounded(.down))`, split into
       whole seconds and `ms % 1000`, and take the calendar fields from
       `Calendar(identifier: .gregorian)` with the UTC time zone on the
       whole-second date. Do not use `DateFormatter` (not `Sendable`,
       locale-dependent) and do not read `.nanosecond` (it rounds `.123` to
       `.122`).
     - `recipient`: `mail.to.address` with every Unicode scalar outside
       ASCII letters, digits and `. _ - + @` replaced by `_`, then truncated
       to 64 characters. Because the name starts with the timestamp, a
       recipient of `..` cannot form a `..` component, and `/` is gone.
     - `suffix`: empty first, then `-2`, `-3`, ….
   - **Write** with `Data(eml.utf8).write(to: file, options:
     .withoutOverwriting)`. On `CocoaError` with `.code ==
     .fileWriteFileExists`, try the next suffix; stop after 1,000 attempts
     with `.notWritten(path:reason:)`. Any other error is `.notWritten(path:
     file.path, reason: …)`. The exclusive create, not a counter in memory,
     is what makes two tasks — or the web process and a worker process —
     get two files. Do not use `.atomic` together with it (atomic renames
     over the target).
   - A `do`/`catch` converts every Foundation error; the function's typed
     `throws(MailDeliveryError)` must not need `as!` or `try!`.

   **The `.eml`** — lines end in CRLF, in this order:

   ```
   From: <mailbox>
   To: <mailbox>
   Subject: <encoded subject>
   Date: Wed, 09 Dec 2026 15:30:45 +0000
   MIME-Version: 1.0
   List-Unsubscribe: <https://…>            ← mail.headers, verbatim, when set
   List-Unsubscribe-Post: List-Unsubscribe=One-Click
   Content-Type: multipart/alternative; boundary="<boundary>"
   (blank)
   --<boundary>
   Content-Type: text/plain; charset=utf-8
   Content-Transfer-Encoding: 8bit
   (blank)
   <text part>
   --<boundary>
   Content-Type: text/html; charset=utf-8
   Content-Transfer-Encoding: 8bit
   (blank)
   <html part>
   --<boundary>--
   ```

   - `text/plain` first, then `text/html` (the preferred alternative is
     last, RFC 2046 §5.1.4; ADR 0042 decision 7 gives the same order for
     SendGrid).
   - **Mailbox**: no name → the bare address. ASCII name → `"Name"
     <address>` with `\` and `"` backslash-escaped. Non-ASCII name → RFC
     2047 encoded words, then ` <address>`.
   - **Subject**: all-ASCII → verbatim (a tab is legal, ADR 0043).
     Otherwise RFC 2047 `=?UTF-8?B?…?=` words: split the subject's
     **Unicode scalars** into chunks of at most 45 UTF-8 bytes (never inside
     a scalar; 45 bytes → 60 base64 characters → a 72-character word, under
     the 75 limit), joined by CRLF + one space.
   - **`Date`**: from the same `now()`; weekday and month names from fixed
     English arrays, not a locale formatter; always `+0000`.
   - **Bodies**: the rendered string with every line ending (`\r\n`, lone
     `\n`, lone `\r`) normalised to CRLF — scan `unicodeScalars` or `utf8`,
     never `Character`s: `"\r\n"` is one `Character`, so `split(separator:
     "\n")` and `replacingOccurrences` on characters miss it. Lines longer
     than 998 octets are left alone: the file is never sent over SMTP.
   - **Boundary**: `cumulus-` + a UUID string. Tests read it from the
     `Content-Type` header instead of pinning it.
   - No `Message-ID`, no `Bcc`, no attachments.
   - The file I/O is synchronous inside the `async` function. That is
     acceptable for a development adapter writing a few kilobytes; say so in
     a comment.

   Keep the composer a `static` internal function taking `(mail, from, date,
   boundary)` and returning `String`, so a test can pin a whole message.

3. **`Package.swift`**: add `"CumulusMail"` to `CumulusTesting`'s
   dependencies and `"CumulusTesting"` to `CumulusMailTests`'. Extend the
   `CumulusTesting` comment: "`CumulusMail` for `Outbox`, the recording
   delivery (ADR 0042 decision 8)". No cycle: CumulusMail does not depend on
   CumulusTesting.

4. **`Outbox`** (`Sources/CumulusTesting/Outbox.swift`). Imports:
   `CumulusCore`, `CumulusMail`, `Synchronization`, `Vapor`. It stays free of
   `Testing` and `VaporTesting` (the target's rule).

   ```swift
   extension MailService {
       /// Replaces the delivery with an in-memory outbox for this application.
       @discardableResult
       public func recording() -> Outbox
   }
   public final class Outbox: Sendable {
       public var all: [SentMail] { get }                 // delivery order
       public func last(to address: String) -> SentMail?  // newest whose mail.to.address == address
   }
   public struct SentMail: Sendable {
       public let mail: Mail
       public let from: EmailAddress
       public let linkPaths: [String]
   }
   struct OutboxDelivery: MailDelivery { … }   // internal
   ```

   - `Outbox` holds `private let sent = Mutex<[SentMail]>([])`; `all`,
     `last(to:)` and an internal `append` each take the lock once. `Mutex`
     makes the class `Sendable` with no `@unchecked`. Its `init` is internal:
     `recording()` is the one way to get an outbox. `SentMail`'s init is
     internal too.
   - `recording()` builds `Outbox()`, sets `delivery = OutboxDelivery(outbox:
     outbox, application: application)` (`MailService.application` is
     `package`) and returns the outbox.
   - `OutboxDelivery.deliver` reads `application.cumulus.baseURL` **at
     delivery**, so a test that sets the base URL after `recording()` still
     gets matching `linkPaths`, then appends `SentMail(mail:from:linkPaths:)`.
     It holds the `Application`; put a comment on the stored property: the
     application's storage holds this delivery and this delivery holds the
     application, and `Application.shutdown()` / `asyncShutdown()` clear the
     storage, which is what releases both (verified in the Vapor checkout).
   - `deliverNow` still runs first, so a mail with no sender or an unsafe
     header value throws and is **not** recorded (ADR 0043 decision 2).
   - **`linkPaths`** — a `static` internal function `linkPaths(in html:
     String, origin: String) -> [String]`:
     1. Scan the HTML's **UTF-8 bytes** for `href="` or `href='` (lower
        case) where the byte before `href` is ASCII whitespace (so
        `data-href=` is not read); the value runs to the matching quote. An
        unterminated value ends the scan. Bytes, not `Character`s: a
        combining mark after a quote would join it into one `Character`.
     2. Decode the value with `TestBrowser.decodeReferences(_:)` (already
        `static` and internal in the same module): the compiler writes `&`
        in an attribute as `&amp;`.
     3. Keep it when it equals `origin` (→ `"/"`), or starts with `origin +
        "/"` (→ the rest, from the `/`), or with `origin + "?"` (→ `"/"` +
        the rest). A bare `hasPrefix(origin)` is wrong: for
        `http://localhost:8080` it would accept
        `http://localhost:8080.evil.example/x` and
        `http://localhost:80801/x`.
     4. Drop a `#fragment`: the result is path and query.
     5. Document order, duplicates kept.
   - `///` on `linkPaths` states the limits, as `TestBrowser.metaOpening`
     does: it reads quoted lower-case `href` attributes; it is not an HTML
     parser (an unquoted value or `HREF=` is not read, and an `href` inside a
     comment is); the text part is not read.
   - `///` on `recording()`: Rails analogue
     `ActionMailer::Base.deliveries` with `delivery_method = :test`; one
     outbox per application, so parallel tests do not share it; a second call
     replaces the first outbox; mail sent with `deliverLater` (#300) appears
     after the test drains the queue.

5. **`cumulus new` template.**
   - `app/config/configure.swift`: add `import CumulusMail` (alphabetical,
     after `CumulusData`) and, after the `APP_URL` block and before `try
     app.cumulus.routes(Routes.self)`:

     ```swift
         // Development mail is written to tmp/mail/ (git-ignored), one .eml
         // file per mail, and not sent; open a file to read its links. Tests
         // record mail with `app.cumulus.mail.recording()`. Other environments
         // keep the default, `.log`, until the app sets a delivery. Rails
         // analogue: delivery_method :file.
         if app.environment == .development { app.cumulus.mail.delivery = .file(directory: "tmp/mail") }
     ```

     The template is linted with `Sources`: if `swift format lint` objects to
     the line length, put the `if` body on its own line.
   - `.gitignore`: add the line `tmp/mail/`.

6. **Tests** (next section), then the docs edits, then `bin/check`.

7. **Generator and Linux proof.**
   - `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the
     template changed; CLAUDE.md requires it; ≈3 min per nested build).
   - Linux, on the container's own filesystem (CI is disabled). After
     committing:
     `git archive --format=tar HEAD | docker run --rm -i swift:6.2-noble bash -c 'mkdir /w && tar -x -C /w && cd /w && timeout 3000 swift build --build-tests && swift test --skip-build --filter "FileDeliveryTests|LogDeliveryTests|OutboxTests|MailRoundTripTests"'`.
     The `timeout` matters: `MailRoundTripTests` has file-private controllers
     and templates, the shape that hangs 6.2.4 when an action returns `some
     AsyncResponseEncodable` (#194; see Risks). A "Corrupted JSON" line from
     the macro plugin is harmless (ADR 0017). These suites need no MongoDB.

8. Tick #298 in `docs/issues/m3/README.md`; PR body states the `bin/check`
   result, both runs from step 7, the ADR-vs-issue table above, and the six
   open-behaviour decisions from ADR Coverage.

## Test Strategy

All Swift Testing. Everything below is **Mongo-free**: bare `Application`s
(`withMailApp`, or VaporTesting's `withApp`), no `configure`, no `req.db`.

### `Tests/CumulusMailTests/FileDeliveryTests.swift` — `@Suite("File delivery")`

Each test uses a fresh directory under
`FileManager.default.temporaryDirectory` (UUID-named, removed afterwards) and
sends through `deliverNow(on: app.cumulus.mail)` with
`app.cumulus.mail.delivery = FileDelivery(directory:now:)` (package init,
fixed clock) unless it says otherwise.

- `fileDeliveryWritesMessage` (the name the issue asks for) — the directory
  does **not** exist beforehand (a nested `a/b/mail` path); after one
  delivery it holds exactly one file named
  `20261209T153045.123Z-reader@example.com.eml`; the file contains `From:
  "Example News" <news@example.com>`, `To: reader@example.com`, `Subject:
  Hello`, `MIME-Version: 1.0`, a `Content-Type: multipart/alternative;
  boundary="…"` header, the text part and the HTML part, text before HTML,
  and ends with the closing `--<boundary>--`. Every line ending is CRLF (no
  lone `\n`: check on `utf8`).
- `listUnsubscribeHeadersAreWritten` — with `listUnsubscribe:` both RFC 8058
  lines appear; without it neither does.
- `sameMillisecondGetsTwoFiles` — two deliveries to one recipient under a
  fixed clock: two files, the second named `…-2.eml`, each holding its own
  subject.
- `concurrentDeliveriesGetDistinctFiles` — 20 deliveries to one recipient in
  a `withThrowingTaskGroup` under a fixed clock: 20 files, 20 distinct
  subjects read back. This is the pin for the exclusive create; it must
  pass on Linux too.
- `unwritableDirectoryThrowsNotWritten` — the directory is `<temp regular
  file>/mail`. Expect `MailDeliveryError.notWritten` whose `path` is
  `URL(fileURLWithPath: thatDirectory).path`, matched with `if case` (the
  `reason` differs per platform — do not compare the whole value), and
  `error.description.contains(path)`. Do **not** use permission bits: the
  Linux container runs as root.
- `recipientCannotEscapeTheDirectory` — recipients
  `../../escape@example.com` and `a/b@example.com`: the one file created is a
  direct child of the directory, nothing is created beside or above it, and
  the name holds no `/`. Call `FileDelivery.deliver` directly or through
  `deliverNow` (both values pass ADR 0043's check: no control characters).
- `nonASCIIHeadersAreEncoded` — subject `Weekly digest — café` and sender
  name `Éditions`: the `Subject:` and `From:` lines are ASCII-only and their
  `=?UTF-8?B?…?=` words base64-decode back to the originals; a subject over
  45 UTF-8 bytes of non-ASCII yields more than one word, each ≤ 75
  characters, and decoding the words in order gives the subject back.
- `quotedDisplayName` — name `Ada "the first" Lovelace` → `"Ada \"the
  first\" Lovelace" <…>`.
- `bodiesAreWrittenVerbatim` — an HTML part with `&amp;` and a text part
  with `?token=a=b` and a non-ASCII character appear byte-for-byte (no
  `=3D`, no base64); a text part with `\n`, `\r\n` and a lone `\r` comes out
  with CRLF only.
- `dotFileFactoryIsFileDelivery` — `app.cumulus.mail.delivery =
  .file(directory: dir)`; `app.cumulus.mail.delivery is FileDelivery`; a
  delivery through it writes a file whose name matches
  `^\d{8}T\d{6}\.\d{3}Z-reader@example\.com\.eml$` (real clock).
- A whole-message pin on the static composer with a fixed date and a fixed
  boundary: one `#expect(eml == "…")`, so a change in header order or
  spacing is visible in one place.

### `Tests/CumulusMailTests/LogDeliveryTests.swift` — `@Suite("Log delivery")`

- `logDeliveryLogsRecipientSubjectAndText` — `app.logger = Logger(label:
  "cumulus.mail.test") { _ in CapturingLogHandler(recorder: logs) }`, default
  delivery, `defaultFrom` set, `deliverNow`. Exactly one record at `.info`
  whose message contains the recipient address, the subject and the text
  part.
- `logDeliveryNeverLogsTheHTMLPart` — a mail whose HTML part holds a marker
  absent from its text part (`GreetingMail` gives `<p>Hello, Ada!</p>`; the
  text part is `Hello, Ada!`): no captured record at any level contains
  `<p>` or `<html>`.

No change to `LogDelivery`; `MailDeliveryTests.defaultDeliveryIsLog` stays.

### `Tests/CumulusMailTests/OutboxTests.swift` — `@Suite("Outbox")`

Imports `CumulusTesting`. Uses a bare app with `defaultFrom` set and a
test-local `LinkMail: Template` that writes HTML handed to it.

- `recordingReplacesTheDelivery` — after `recording()`, a delivery writes no
  log line and `outbox.all.count == 1`; `sent.mail == mail`, `sent.from ==
  defaultFrom`.
- `mailsAreReturnedInDeliveryOrder` — three sequential mails; `all.map(\.mail.subject)`
  in order.
- `lastToReturnsTheNewestForThatAddress` — two to `a@`, one to `b@`;
  `last(to: "a@example.com")` is the second; `last(to: "nobody@example.com")
  == nil`; a different-case address does not match (pins decision 5).
- `concurrentDeliveriesAreAllRecorded` — 100 `deliverNow` calls in a task
  group: `all.count == 100` and the set of subjects is complete.
- `refusedMailIsNotRecorded` — `defaultFrom = nil` → `.noSender`, and a
  subject with `\r\n` → `.unsafeHeaderValue(field: .subject)`; `all.isEmpty`
  after both.
- `linkPathsAreTheBaseURLHrefsInOrder` — HTML with, in order: an `href` on
  the base URL with a query holding `&amp;`; one on another origin; a
  single-quoted one on the base URL; one with a `#fragment`; the bare origin;
  origin + `?x=1`. Expect exactly `["/a?x=1&y=2", "/b", "/c", "/", "/?x=1"]`
  (the `&amp;` decoded, the foreign origin skipped, the fragment dropped).
- `lookalikeOriginsAreNotLinks` — `http://localhost:8080.evil.example/x`,
  `http://localhost:80801/x`, `data-href="http://localhost:8080/x"` and a
  relative `/x`: `linkPaths.isEmpty`.
- `mailWithNoLinkHasNoLinkPaths` — HTML with no `href`: `linkPaths.isEmpty`
  and `linkPaths.first { $0.hasPrefix("/subscriber_session") } == nil` (the
  issue's "returns nil" criterion in the ADR's spelling). A link that exists
  only in the **text** part is also not found — pins the ADR's "HTML part".
- `linkPathsFollowTheConfiguredBaseURL` — set `app.cumulus.baseURL = try
  BaseURL("https://fixture.example")` **after** `recording()`; a mail linking
  there yields its path, and one linking to `http://localhost:8080/…` yields
  nothing.
- `secondRecordingReplacesTheFirst` — the first outbox stays at its count
  while the second receives.

Before trusting the lookalike and fragment tests, break the rule once
(`hasPrefix(origin)` alone) and confirm `lookalikeOriginsAreNotLinks` fails;
restore it.

### `Tests/CumulusFixturesTests/MailRoundTripTests.swift` — `@Suite("Mail round trip")`

The issue's "one CumulusFixtures round trip through `TestBrowser`". It uses
the fixture's `NoteMailer` and its plugin-compiled views, and — like
`FormTokenIntegrationTests` — its **own** file-private route table, so
`Sources/CumulusFixtures` does not grow and no database is needed:

```swift
private enum ShareRoutes: RouteDefinition {
    static let shares = Resources(new: SharesController.new, create: SharesController.create)
    static let notes = Resources(param: "title", show: SharedNotesController.show)
    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) { shares; notes }
    }
}
```

- `SharesController.new` → `Rendered<ShareFormPage>` (a hand-written
  `Template` writing `context.csrfMetaTags`, as `NoteFormPage` does).
- `SharesController.create` → `FormOutcome`: decodes `email` and `title`
  with `req.form`, builds an in-memory `Note`, sends
  `NoteMailer(baseURL: req.application.cumulus.baseURL).shared(note, to:
  EmailAddress(email)).deliverNow(on: req.mail)`, redirects to the new page.
- `SharedNotesController.show(_:title:)` → `Rendered<SharedNotePage>`: writes
  the title and `req.query[String.self, at: "ref"]`.
- `/notes/:title` is the same path shape as the fixture's `Routes.notes`,
  whose helper `NoteMailer` uses to build the link.
- **Every action returns a concrete type** (`Rendered<…>`, `FormOutcome`),
  never `some AsyncResponseEncodable`: with file-private types that hangs
  Swift 6.2.4 forever (#194).

Boot: `withApp(configure: { app in try app.cumulus.secrets.configure(); try
app.cumulus.routes(ShareRoutes.self); app.cumulus.mail.defaultFrom =
EmailAddress("fixture@example.com") })`.

- `browserFollowsTheMailedLink` — `let outbox =
  app.cumulus.mail.recording()`; `GET /shares/new`, absorb; `POST /shares`
  with `browser.headers` plus a form body `email=reader%40example.com&title=Lace`
  → 303, absorb; `let sent = try #require(outbox.last(to:
  "reader@example.com"))`; `sent.mail.subject == "Shared with you: Lace"`;
  `sent.from == EmailAddress("fixture@example.com")`; `sent.linkPaths ==
  ["/notes/Lace?ref=mail&to=reader%40example.com"]`; `GET` that path with
  `browser.headers` → 200 and the body holds `Lace` and `mail`.
- `postWithoutTheTokenSendsNothing` — the same `POST` with no browser
  headers → 422 and `outbox.all.isEmpty`. The negative control: without it
  the first test could pass with an action that never checks anything.

### `Tests/CumulusCLITests/NewCommandTests.swift`

- New `@Test("the app writes development mail to tmp/mail and ignores it")`
  (text pins, no build), modelled on `appReadsAppURL`: the generated
  `configure.swift` contains `import CumulusMail` and
  `app.cumulus.mail.delivery = .file(directory: "tmp/mail")`, guarded by
  `app.environment == .development`, before `try
  app.cumulus.routes(Routes.self)`; the generated `.gitignore`'s lines
  contain `tmp/mail/`.
- Generate-then-build: add `plantOutboxProbe(in:)` beside
  `plantRenderedFormProbe` and call it in `generatedAppBuildsAndServesThePage`.
  It writes `Tests/AppTests/OutboxProbeTests.swift` into the generated app:
  imports `CumulusCore`, `CumulusMail`, `CumulusTesting`, `CumulusView`,
  `Testing`, `Vapor`, `VaporTesting`; two private templates (`Template` with
  `buffer.raw("<a href=\"http://localhost:8080/welcome?a=1&amp;b=2\">Go</a>")`,
  and a `TextTemplate`); one test that, inside `withApp { app in … }` with no
  `configure`, sets `defaultFrom`, calls `app.cumulus.mail.recording()`,
  delivers, and expects `let sent: SentMail = try
  #require(outbox.last(to: "reader@example.com"))`, `sent.linkPaths ==
  ["/welcome?a=1&b=2"]`, `outbox.all.count == 1`. The nested `swift build
  --build-tests` proves an app outside the package can spell `Outbox`,
  `SentMail` and `recording()`; the nested `swift test` runs it when Mongo is
  reachable (the suite's existing gate).
- The generated app's own `Tests/AppTests/AppTests.swift` is **not** changed:
  the stock app sends no mail, so a shipped test would assert nothing.

### Existing tests that change, and why that is not a regression

- `PublicTypeNameTests.scannerFindsCumulusTestingsSurface` pins
  CumulusTesting's public types as an exact list. It gains `Outbox` and
  `SentMail`: the surface grew on purpose (ADR 0042 decision 8). The two
  probe tests beside it then check the new names against Foundation and
  Vapor automatically (probed clean while planning). `FileDelivery` is picked
  up by the CumulusMail scan with no edit.
- No golden changes. No template-compiler change.
- `Tests/CumulusMailTests/MailDeliveryTests.swift` is unchanged.

## Non-Goals

- **The production boot refusal while the delivery is `.log`** (ADR 0042
  decision 7's last bullet). Issue #324 owns it, including what the generated
  app does in production. Do not add a boot handler, and do not add a
  production branch to the generated `configure.swift`.
- **SendGrid** (#299), **`deliverLater`** and the queue (#300), **`cumulus g
  mailer`** (#303). No `performEnqueued` use, no queue files in
  CumulusTesting.
- **`firstLink(containing:)`**, a scan of the text part, or any `SentMail` /
  `Outbox` member the ADR does not list (`count`, `clear()`, `first(to:)`,
  `Equatable`, a public init).
- **`defaultFrom` / `MAIL_FROM` in the generated app.** Not in the
  acceptance criteria, and it would pull `.env.example`, `compose.yaml` and
  README pins into this issue. An app that sends without one gets
  `.noSender`, whose description names the setting. Suggest it for #303.
- **A browser inbox** (letter_opener), a `cumulus` command that opens or
  lists mail, or pruning old files in `tmp/mail`.
- **Changing `LogDelivery`** or its message, or moving it out of
  `MailDelivery.swift`.
- **An HTML parser** for `linkPaths`, or reusing `RenderedForm`'s scanner for
  it. It reads quoted `href`s and says so.
- **Quoted-printable or base64 bodies, line folding at 78 columns,
  `Message-ID`, attachments, `cc`/`bcc`.** The file is for reading, not for
  SMTP.
- **`.dockerignore`, the generated README, `.env.example`, `compose.yaml`,
  `bin/check-docker`.** `tmp/mail` reaches only the build stage of the image
  (`COPY . .`); the runtime stage copies named files.
- **Editing ADR 0042 or 0043.** Accepted ADRs are not edited; anything to
  record goes in a new `extends` record.
- **Making `BaseURL.origin` public**, or adding a public way to build a
  `RoutePath`.
- **Growing `Sources/CumulusFixtures`** with a share route. The round trip's
  routes are the test's own.
- **Refactoring** the test-local `RecordingDelivery` in `MailTestSupport.swift`
  onto `Outbox`: #297's tests use its `failure:` injection, which `Outbox`
  does not have.

## Risks

- **Shared files with concurrent work.** `Package.swift` (the `CumulusTesting`
  dependency list — #294/#318 will add `CumulusQueue` on the same line),
  `Tests/CumulusDataTests/PublicTypeNameTests.swift` (the exact-list pin —
  any CumulusTesting addition by #318 edits the same array) and SKILL.md's
  mail paragraph (#299). Expect small merge conflicts; step 0 is the guard.
  `MailDelivery.swift` and `MailService.swift` are deliberately untouched.
- **Three edits fall outside the directories the coordinating session
  listed**: `Package.swift`, `Sources/CumulusCore/BaseURL.swift` (one word:
  `package`), and `Tests/CumulusDataTests/PublicTypeNameTests.swift`. Each is
  required: without the dependency `Outbox` cannot name `Mail`; without the
  origin `linkPaths` cannot be computed; without the pin update `bin/check`
  fails.
- **Swift 6.2.4 hang (#194)** in `MailRoundTripTests.swift` if any
  file-private action returns `some AsyncResponseEncodable`. macOS 6.4.2 will
  not show it. Concrete return types, and the `timeout` in step 7.
- **The recipient is attacker-controlled** and ends up in a file name. The
  sanitiser and its test are not optional polish.
- **`.eml` correctness is only partly testable.** Tests pin structure and
  encodings; that macOS Mail opens the file (ADR 0042 decision 7's claim) is
  a manual check: `open <dir>/<file>.eml` once and say in the PR body whether
  it was done.
- **Synchronous file I/O in an async function** blocks one cooperative thread
  for a small write. Fine for development; do not let it become the
  production path.
- **The retained `Application` in `OutboxDelivery`** is a storage ↔ delivery
  cycle until shutdown. Every test shuts its app down (Vapor crashes the
  process otherwise), so nothing leaks in practice; the comment must say why.
- **Relative `tmp/mail`** depends on the working directory. Under `cumulus
  dev` and `swift run App` from the app root it is the app root; an app
  started elsewhere writes elsewhere. Documented on `.file(directory:)`, not
  solved.
- **The nested generator build** takes minutes and its `swift test` half only
  runs with MongoDB reachable; without Mongo the probe is compiled but not
  run. `OutboxTests` covers the behaviour either way.
- **`.withoutOverwriting` semantics** were probed on local APFS and the
  container's overlay filesystem only. A network or FUSE mount for `tmp/mail`
  is out of scope.

## Complexity Assessment

**medium** — matches the label. Two small new source files and no design
work, but the `.eml` writer (RFC 2047 words, CRLF normalisation, a
collision-safe and traversal-safe file name) and the `href` reader each need
careful tests, and the change crosses five targets plus the generator with a
Linux run.

## Amendment: review follow-ups (PR #326)

The #326 review found nothing blocking. The owner asked for its three should-fix items in the same PR:

1. **Development mail in the Docker build stage.** `Sources/cumulus/AppTemplate/.dockerignore` gains `tmp/`, and `appWritesDevelopmentMailToTmpMail` asserts it.
2. **Six behaviours missing from `docs/adr/`.** `docs/adr/0045-file-delivery-names-and-outbox-reading-rules.md` (extends 0042) records the six choices from ADR Coverage, and `docs/adr/README.md` lists it. ADR 0044 was already taken by #325, so the record is 0045. The doc comments point to it.
3. **Untested failure branches.** `FileDeliveryTests` gains two tests:
   - `readOnlyDirectoryThrowsNotWrittenForTheFile`, which is skipped when run as root;
   - `exhaustedNamesThrowNotWritten`, which pre-creates all 1000 names.

The nits (a bare origin with a `#fragment`, and the generated README) are left for later; #303 owns the README.
