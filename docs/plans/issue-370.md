# Issue #370: Gap: Mail has no custom metadata (SendGrid custom_args) for event webhooks

## Understanding

`Mail` cannot carry key/value pairs for the provider to echo back on its
events, and `SendGridDelivery` hard-codes open and click tracking off. The
SendGrid event webhook port (#468) needs both: ids on every event, and
`open`/`click` events at all. ADR 0078
(`docs/adr/0078-mail-metadata-and-tracking.md`, accepted 2026-12-16) designs
the fix, and the issue's eight acceptance criteria are that ADR's decisions
1 to 5. This plan implements exactly those.

**Prose source read** (`~/Projects/full-stack-vapor/prose-rails`, 2026-12-16;
it matches the ADR's survey):

- `app/services/email_service/sendgrid.rb:16` passes
  `metadata: { newsletter_id:, subscriber_id: }`; lines 27-28 copy those two
  keys, `.to_s`, onto the one personalization as `SendGrid::CustomArg`.
- Lines 34-37: `open_tracking` enable `true`, `click_tracking` enable `true`
  with `enable_text: false`, on every send through this service.
- `app/services/email_service/sendgrid/webhook_processor.rb:13-14` reads
  `event.dig("unique_args", key) || event[key]` and skips an event missing
  either id (line 16).
- `smtp.rb` sends no metadata.

**What the code is today** (read at `9d06970`):

- `Sources/CumulusMail/Mail.swift`: `Mail` has `to`, `subject`, `html`,
  `text`, `listUnsubscribe`; `Codable` is fully synthesised; one `init`.
- `Sources/CumulusMail/SendGridDelivery.swift`: the private
  `SendGridRequest` builds `Personalization(to:)` and a fixed
  `TrackingSettings()` (`ClickTracking` with `enable = false`,
  `enableText = false`; `openTracking = Flag(enable: false)`).
- `FileDelivery.compose` and `LogDelivery.deliver` read only `to`,
  `subject`, `text`, `html` and `mail.headers`; they need no change.
- `Mail.checkHeaderValues` (in `Mail+Delivery.swift`) lists six fields; it
  needs no change.
- `SentMail.mail` (`Sources/CumulusTesting/Outbox.swift`) is the `Mail`
  value, so the outbox exposes the new fields with no CumulusTesting change.
- A queued mail is stored as **BSON**, not JSON: `JobQueue` encodes
  `DeliverMailJob` with `BSONEncoder` into `cumulus_jobs.payload`, so the
  stored shape is `payload.mail.{to,subject,html,text,listUnsubscribe?}`.
  Criterion 5 names JSON; this plan tests the JSON it names and the BSON
  path a real queued job takes.

**One reading to flag: "byte-identical" (criterion 3, "the same JSON body as
before").** The raw bytes of the request body are not stable today and
cannot be compared. Vapor encodes with a plain `JSONEncoder`, whose key order
varies: a probe printed two bodies from one process with different top-level
key orders (`from, subject, content, …` then `subject, from,
personalizations, …`). This plan reads the criterion as: the empty mail's
body has the same keys and the same values at every level, with no
`custom_args` key anywhere. The test compares a canonical (sorted-key)
re-serialisation against a literal. `SendGridTestSupport.swift`'s
`StubRequest.json()` already says "key order is not part of the contract".

**Probed for this plan** (macOS, Swift 6.4.4, a scratch copy of this tree
with the change applied; `swift build --build-tests` under the repo's
warnings-as-errors was clean):

- The whole test tree compiles with the two trailing defaulted `init`
  parameters; no call site changes.
- A hand-written `public init(from decoder: any Decoder) throws` compiles
  beside a synthesised `encode(to:)`; the synthesised `CodingKeys` is usable
  inside it.
- All of `CumulusMailTests` passed (Mongo cases skipped, see Risks), as did
  the `Public type names` and `Driver boundary` suites in
  `CumulusDataTests`: `MailTracking` clashes with nothing in Foundation or
  Vapor (ADR 0023) and needs no pin edit.
- `swift format lint --strict` was clean on both source files.
- JSON: `{"subject":"Hi"}`-style input without the two keys decodes with both
  empty. An empty mail now **encodes** `"metadata":{},"tracking":0`;
  `[.opens, .clicks]` encodes as the bare integer `3`.
- BSON: `BSONEncoder().encode(DeliverMailJob(mail:))` gives
  `mail.metadata` as a sub-document and `mail.tracking` as an integer, and
  round-trips to an equal `Mail`, including keys `"a.b"`, `"$x"` and `""`.
  The same document with `metadata` and `tracking` removed decodes with both
  empty. An `Int32` `tracking` decodes too.
- SendGrid body with metadata and `[.opens, .clicks]`:
  `"personalizations":[{"custom_args":{…},"to":[…]}]`,
  `"open_tracking":{"enable":true}`,
  `"click_tracking":{"enable":true,"enable_text":false}`.
- The empty mail's body, canonical form (the literal for the pin in § Test
  Strategy), for `greeting()` sent from `news@example.com` / `Example News`:

  ```
  {"content":[{"type":"text/plain","value":"Hello, Ada!\n"},{"type":"text/html","value":"<html><body><p>Hello, Ada!</p></body></html>"}],"from":{"email":"news@example.com","name":"Example News"},"personalizations":[{"to":[{"email":"reader@example.com"}]}],"subject":"Hello","tracking_settings":{"click_tracking":{"enable":false,"enable_text":false},"open_tracking":{"enable":false}}}
  ```

  It is `JSONSerialization.data(withJSONObject:options: [.sortedKeys,
  .withoutEscapingSlashes])` of the parsed body. The patched code produced
  it; step 1 confirms the unpatched code does too.

Not probed: anything on Linux (Swift 6.2), and anything through a real
MongoDB. Docker on the planning machine was unusable (read-only daemon
store) and nothing listened on `localhost:27017`. See Risks.

## Milestone

M5 (PRD §5, "the long tail"). The Prose need is the SendGrid event webhook
and newsletter open/click/bounce analytics, issue #468 (draft 41 in
`docs/issues/m5/README.md`), which lists #370 as a dependency. #468's
webhook looks up the `NewsletterDelivery` row by the two ids this change
lets `NewsletterMailer.campaign` attach, and two of its four stat cards
(opens, clicks) stay at zero unless campaign mails turn tracking on.

## ADR Coverage

ADR 0078 (accepted 2026-12-16, extends 0042 decision 5 and the SendGrid body
of 0042 decision 7) covers every new app-facing name: `Mail.metadata`,
`Mail.tracking`, the two `Mail.init` parameters, and `MailTracking` with
`.opens` and `.clicks`. ADR 0043 (control-character scan) and ADR 0045 (the
file is the delivered message) are left as they are by 0078 decisions 3
and 4. No `/design-api` run is needed.

The ADR is on branch `automated/adr-0078-mail-metadata` (PR #486, open and
mergeable when this plan was written), not yet on `master`. See step 0.

Two details the ADR leaves to the implementer, decided here:

- **Raw values.** The ADR's sketch gives `public static let opens:
  MailTracking` with no value. Use `1 << 0` for `.opens` and `1 << 1` for
  `.clicks`. They are stored in `cumulus_jobs`, so they must never change; a
  test pins them.
- **Where `MailTracking` lives.** In `Sources/CumulusMail/Mail.swift`, below
  `Mail`, as `EmailAddress` already sits above it. No new file.

## Files to Touch

- `Sources/CumulusMail/Mail.swift` — add `public var metadata: [String:
  String]` and `public var tracking: MailTracking` after `listUnsubscribe`;
  add the two trailing `init` parameters (`metadata: [String: String] =
  [:]`, `tracking: MailTracking = []`); add a hand-written `public
  init(from:)` reading the five existing keys as the synthesised one did
  (`decode` for `to`, `subject`, `html`, `text`; `decodeIfPresent` for
  `listUnsubscribe`) and the two new keys with `decodeIfPresent … ?? [:]` /
  `?? []`; leave `encode(to:)` synthesised; add `public struct
  MailTracking: OptionSet, Codable, Sendable, Hashable`; write the doc
  comments of criterion 7 and update the type's doc comment.
- `Sources/CumulusMail/SendGridDelivery.swift` — `Personalization` gains
  `customArgs: [String: String]?` with coding key `custom_args`, `nil` when
  `mail.metadata` is empty; `TrackingSettings` is built from `mail.tracking`;
  `ClickTracking.enableText` stays `false`; the type's doc comment is
  rewritten for "tracking follows the mail, off by default" and mentions
  `custom_args`.
- `Tests/CumulusMailTests/SendGridDeliveryTests.swift` — three new tests
  (empty-body pin, `custom_args`, tracking matrix).
- `Tests/CumulusMailTests/MailTests.swift` — defaults, init parameters,
  the pre-upgrade JSON decode, raw-value pins; extend
  `mailRoundTripsThroughCodable`.
- `Tests/CumulusMailTests/OutboxTests.swift` — one test that `sent.mail`
  exposes both fields (criterion 6).
- `Tests/CumulusMailTests/DeliverLaterTests.swift` — a third argument for
  `queuedMailEqualsImmediateMail`; a Mongo-free BSON decode of a pre-upgrade
  `DeliverMailJob` document; a Mongo-gated delivery of a stored pre-upgrade
  job.
- `Tests/CumulusMailTests/FileDeliveryTests.swift` — one test that the
  composed message is the same with and without the two fields.
- `Tests/CumulusMailTests/LogDeliveryTests.swift` — one test that the log
  line carries neither.
- `Tests/CumulusMailTests/MailDeliveryTests.swift` — one test that metadata
  holding a line break is delivered, not refused (the ADR 0043 scan is
  unchanged).
- `.claude/skills/cumulus-conventions/SKILL.md` — the SendGrid bullet (line
  980 today) says "tracking off, no `custom_args`", which becomes false;
  reword it and name `mail.metadata` / `mail.tracking`.
- `docs/issues/m5/README.md` — tick `- [ ] #370 — Mail custom metadata
  (before 41)` (line 481 today).

Not touched, on purpose: `Sources/CumulusMail/FileDelivery.swift`,
`MailDelivery.swift` (`LogDelivery`, `MailHeaderField`),
`Mail+Delivery.swift`, `DeliverMailJob.swift`, everything in
`Sources/CumulusTesting/`, `Tests/CumulusMailTests/MailTestSupport.swift`
(tests set the fields with `var mail = greeting()`; the `greeting` helper
keeps its signature), `Tests/CumulusDataTests/PublicTypeNameTests.swift`,
the CLI app template, and every ADR.

## Order of Operations

0. **Base.** `git fetch origin`. If
   `git cat-file -e origin/master:docs/adr/0078-mail-metadata-and-tracking.md`
   succeeds, branch from `origin/master`. If not, PR #486 has not merged:
   branch from `origin/automated/adr-0078-mail-metadata` and say in the PR
   body that it is stacked on #486. Do not copy the ADR into this PR.
1. **Pin today's body first.** In `SendGridDeliveryTests.swift` add
   `emptyMailBodyIsUnchanged` (see § Test Strategy) and run
   `swift test --filter SendGridDeliveryTests` **before any source edit**.
   It must pass on the unchanged code; that run is the proof of "as before".
   If the literal in § Understanding does not match, stop and report the
   difference rather than editing the literal to fit.
2. **`MailTracking`** in `Mail.swift`: `rawValue: Int`, `init(rawValue:)`,
   `.opens = 1 << 0`, `.clicks = 1 << 1`, each member documented. The type's
   doc comment carries the analogue: none in Action Mailer; sendgrid-ruby's
   `TrackingSettings` (`OpenTracking`, `ClickTracking` with `enable_text:
   false`). Say that the raw values are stored with queued mail and must not
   change.
3. **`Mail` fields, init, decoder** in `Mail.swift`, as listed in § Files to
   Touch. Doc comments:
   - `metadata`: the ADR's text, plus criterion 7's warning: SendGrid puts
     these pairs at the top level of each event beside its own fields
     (`event`, `email`, `timestamp`, …), so a key with one of those names
     collides; use names of your own such as `newsletter_id`. Also: values
     are strings (an `ObjectID` goes in as `hexString`); not a header, and
     only `SendGridDelivery` sends it. Rails analogue: sendgrid-ruby's
     `personalization.add_custom_arg`.
   - `tracking`: which recipient actions the provider records; empty by
     default; only `SendGridDelivery` acts on it.
   - `init`: extend the existing comment with one sentence for the two new
     parameters.
   - `init(from:)`: a job queued by a build before ADR 0078 has neither key
     and decodes with both empty.
   - the `Mail` type comment: keep "no headers dictionary"; add that
     `metadata` and `tracking` are instructions to the provider, not parts of
     the message (ADR 0078).
   Build. Every existing test must still pass untouched.
4. **SendGrid body** in `SendGridDelivery.swift`, as listed. Give
   `TrackingSettings` and `ClickTracking` no default for the values that now
   come from the mail, so the one construction site states them. Rewrite the
   doc comment's body paragraph: one personalization with the recipient and,
   when ``Mail/metadata`` is not empty, its pairs as `custom_args`;
   `tracking_settings` with open tracking on when ``Mail/tracking`` holds
   `.opens` and click tracking on when it holds `.clicks`, both off by
   default; the text part's links are never rewritten (`enable_text` is
   always `false`); click tracking rewrites every HTML link through
   SendGrid's domain, so leave it off for sign-in links. Remove "nothing
   reads the events before M5". Re-run step 1's test: still green.
5. **Tests** of § Test Strategy, file by file.
6. **`SKILL.md`** bullet. Suggested wording: "…one POST to SendGrid's v3
   Mail Send through `client`. `mail.metadata` (`[String: String]`) is sent
   as the personalization's `custom_args` and comes back on every event;
   `mail.tracking = [.opens, .clicks]` turns on open and click tracking for
   that mail, off by default (ADR 0078). File and log delivery ignore both."
7. **Ledger.** Tick the #370 box in `docs/issues/m5/README.md` in the same
   PR.
8. **Gate.** `swift format --in-place` on the touched Swift files, then
   `bin/check`; state its result in the PR body, and state whether the
   Mongo-gated mail cases ran or skipped. The CLI generator is not changed,
   so the `CUMULUS_GENERATOR_BUILD=1` run is not required. Commit message:
   imperative subject, body says it serves M5 (#370, ADR 0078).

## Test Strategy

Swift Testing throughout; no goldens (no template-compiler change); no
generator test (no generator change). Existing tests need no edit except
the two extensions named below, and neither is a regression: each adds an
argument to a list.

**`Tests/CumulusMailTests/SendGridDeliveryTests.swift`, suite
`SendGridDeliveryTests`** (uses the existing `withSendGrid` stub; no Mongo):

- `emptyMailBodyIsUnchanged` — send `greeting()`; take
  `stub.requests.first`; re-serialise `request.json()` with
  `JSONSerialization.data(withJSONObject:options: [.sortedKeys,
  .withoutEscapingSlashes])`; expect the string to equal the literal in
  § Understanding. Also expect the raw body text not to contain
  `custom_args`. Its comment says why it is not a byte comparison
  (`JSONEncoder` key order varies between two requests in one process) and
  that it was green before ADR 0078's change. This is criterion 3's "same
  JSON body as before".
- `metadataIsSentAsCustomArgs` — metadata
  `["newsletter_id": "65f0…", "subscriber_id": "65f1…", "note": "Zoë \"q\"\r\nx"]`;
  expect `personalizations.count == 1`,
  `personalizations[0]["custom_args"] as? [String: String] == metadata`,
  `Set(personalizations[0].keys) == ["to", "custom_args"]`, and
  `json["custom_args"] == nil` at the top level. The third value shows values
  go verbatim, JSON escaping only.
- `trackingFollowsTheMail` — `@Test(arguments:)` over the four sets `[]`,
  `[.opens]`, `[.clicks]`, `[.opens, .clicks]`; expect
  `open_tracking.enable == tracking.contains(.opens)`,
  `click_tracking.enable == tracking.contains(.clicks)`,
  `click_tracking.enable_text == false` in all four, and
  `Set(click.keys) == ["enable", "enable_text"]`. Mutants it must kill: the
  two flags swapped (the two single-option cases), and `enable_text`
  following `enable`.
- `sendGridBodyMatchesSchema` stays as it is; its `custom_args == nil` and
  tracking-off assertions still hold for a mail with neither field set.

**`Tests/CumulusMailTests/MailTests.swift`, suite `MailTests`:**

- `metadataAndTrackingDefaultToEmpty` — `greeting().metadata.isEmpty`,
  `greeting().tracking.isEmpty`.
- `initTakesMetadataAndTracking` — `Mail(to:subject:html:text:metadata:
  tracking:)` without `listUnsubscribe`, and with all three; the stored
  values equal the arguments (criterion 1's trailing parameters).
- `mailRoundTripsThroughCodable` — add a third mail with metadata and
  `[.opens, .clicks]` to its list.
- `mailStoredBeforeMetadataDecodes` — two **literal** JSON strings in the
  pre-change shape, one with `listUnsubscribe` and a recipient `name`, one
  with neither:
  `{"to":{"address":"reader@example.com"},"subject":"Hello","html":"<p>Hi</p>","text":"Hi\n"}`.
  Expect the decoded `metadata` and `tracking` empty and the other five
  members as written. Literal, not encode-then-strip, so the input is what
  the previous build wrote (criterion 5).
- `trackingRawValuesAreStable` — `MailTracking.opens.rawValue == 1`,
  `.clicks.rawValue == 2`, `.opens != .clicks`, and
  `JSONEncoder().encode(MailTracking([.opens, .clicks]))` is `3`. Comment:
  the values are stored in `cumulus_jobs`.

**`Tests/CumulusMailTests/OutboxTests.swift`, suite `OutboxTests`** (this
target already imports `CumulusTesting`; this is criterion 6's test):

- `outboxExposesMetadataAndTracking` — `withBareMailApp`, `recording()`,
  deliver a mail with metadata and `[.opens, .clicks]`; `let sent = try
  #require(outbox.last(to: "reader@example.com"))`; expect
  `sent.mail.metadata["newsletter_id"]` and `sent.mail.tracking ==
  [.opens, .clicks]`, the ADR's own sample.

**`Tests/CumulusMailTests/DeliverLaterTests.swift`, suite
`DeliverLaterTests`** (already `@testable import CumulusMail` and imports
MongoKitten):

- `queuedMailEqualsImmediateMail` — add a third argument: a mail with
  metadata (include one key containing a `.`, for example `"list.id"`) and
  `[.opens, .clicks]`. Mongo-gated like its siblings. It proves the BSON
  round trip through a real server; see Risks for the dotted key.
- `mailJobEncodedBeforeMetadataDecodes` — **no Mongo**: encode
  `DeliverMailJob(mail: greeting())` with `BSONEncoder`, set
  `mail["metadata"] = nil` and `mail["tracking"] = nil` on the `mail`
  sub-document, `#require` that the remaining keys are exactly `to`,
  `subject`, `html`, `text`, decode with `BSONDecoder`, expect
  `== greeting()`. This is the codec a real queued job goes through, and it
  runs on every machine.
- `jobQueuedBeforeMetadataIsDelivered` — `mongoReachable`: `deliverLater`,
  then `db.mongo["cumulus_jobs"].updateMany(where: [:], to: ["$unset":
  ["payload.mail.metadata": 1, "payload.mail.tracking": 1]])`, `#require`
  the stored payload no longer has either key, `performEnqueued()`, expect
  one mail in the outbox equal to `greeting()`. Skips cleanly without Mongo
  through the existing trait; never a mocked driver.

**`Tests/CumulusMailTests/FileDeliveryTests.swift`, suite
`FileDeliveryTests`:**

- `metadataAndTrackingAreNotWritten` — `FileDelivery.compose` (the static
  the `wholeMessage` test already calls, fixed date and boundary) of a mail
  with metadata `["newsletter_id": "marker-370"]` and `[.opens, .clicks]`
  equals `compose` of the same mail without them, and does not contain
  `marker-370` or `newsletter_id`. `wholeMessage` stays untouched and is the
  pin that the file itself did not change.

**`Tests/CumulusMailTests/LogDeliveryTests.swift`, suite
`LogDeliveryTests`:**

- `logDeliveryLogsNeitherMetadataNorTracking` — the existing
  `LogRecorder` idiom; deliver the same marked mail; no record contains
  `marker-370` or `newsletter_id`.

**`Tests/CumulusMailTests/MailDeliveryTests.swift`, suite "Mail delivery":**

- `metadataIsNotScanned` — `withMailApp`; metadata
  `["k\r\nBcc": "a\r\nb"]`; `deliverNow` succeeds and
  `log.sent.first?.mail == mail`. It pins ADR 0078 decision 4 (the ADR 0043
  scan does not extend to metadata). Scan-by-`Character` is not involved,
  but keep the `"\r\n"` input, per the suite's `lineBreaks` convention.

**Pins that must stay green without edits:** `Public type names` and
`Driver boundary` in `Tests/CumulusDataTests` (probed green with
`MailTracking` added), `FileDeliveryTests.wholeMessage`, and the whole of
`NewCommandTests` (the app template is not touched).

## Non-Goals

- **No change to `FileDelivery`, `LogDelivery`, `MailHeaderField` or
  `checkHeaderValues`.** No `X-` headers for metadata (ADR 0078 "Rejected").
- **No validation of metadata**: no size limit, no reserved-key refusal, no
  key-character check, no control-character scan (ADR 0078 decision 4). The
  doc comment warns; nothing enforces.
- **No delivery-wide tracking switch** on `.sendGrid(apiKey:sandbox:)`, no
  `enable_text` option, no third tracking option (subscription tracking,
  Google Analytics).
- **No typed or generic metadata** (`Mail<Metadata>`, an `Encodable`
  flattener), and no `ObjectID` convenience overload.
- **No webhook code**: no event type, no signature check, no route. That is
  #468 with ADR 0072.
- **No prose-swift edit.** Setting the fields in `NewsletterMailer.campaign`
  and removing `SendNewsletterJob`'s `TODO(M5)` belong to #468.
- **No edit to any ADR**, 0042 and 0078 included. 0078 already records what
  it changes in 0042.
- **No change to the `greeting` test helper's signature**, and no custom
  `encode(to:)` that omits empty values. ADR 0078 decision 5 keeps encoding
  synthesised.
- **No CLI template, README or `cumulus g mailer` change**; the generated
  mailer needs neither field.
- **No refactor of `SendGridRequest`** beyond the two fields it needs.

## Risks

- **MongoDB and Linux were not probed.** The planning machine had no usable
  Docker and no Mongo on `localhost:27017`. The three Mongo-gated mail cases
  were compiled but skipped, and nothing ran on Swift 6.2. The change uses
  no platform API beyond `Codable`, so the Linux risk is low. If the
  implementer's `bin/check` also skips the Mongo cases, say so in the PR
  body; do not report them as passed.
- **Metadata keys with `.` or a leading `$`.** `deliverNow` sends them to
  SendGrid as plain JSON. `deliverLater` stores them as BSON field names
  under `payload.mail.metadata`. The BSON codec round-trips them (probed
  without a server); whether the server accepts the insert was not probed.
  The third argument of `queuedMailEqualsImmediateMail` carries a dotted key
  to find out. If that insert is refused, do not add a check: remove the
  dotted key from the argument, record the server's error text in the PR
  body, and file a follow-up issue against #468's milestone, because a
  refusal would be a new rule ADR 0078 decision 4 did not design.
- **The stored payload grows two keys for every mail**, including mails that
  set neither (`"metadata": {}`, `"tracking": 0`). A build before this
  change still decodes such a job (a synthesised decoder ignores unknown
  keys), so a rollback is safe.
- **The byte-identical wording.** A reviewer may ask for a raw-byte
  comparison. It cannot be written: see § Understanding. The canonical-form
  pin, run green before the change, is the strongest true statement.
- **`Equatable` now compares the two fields.** Tests that compare whole
  `Mail` values still pass because both default to empty (the full mail
  suite passed in the probe). #468 will need to set the fields in its
  expected values.
- **Unknown tracking bits survive decoding** (raw value 7 decodes and keeps
  bit 2). Harmless: the adapter reads only `.opens` and `.clicks`.
- **Stacking on PR #486.** If #486 changes before it merges, rebase; the
  ADR is the contract.

## Complexity Assessment

low — agreed with the label: two source files change in an obvious way
(about forty lines), there is an accepted ADR for every name, the change
was applied to a scratch copy and built clean under warnings-as-errors with
all non-Mongo mail tests passing, and the only care needed is in the tests
(the canonical-body pin and the pre-upgrade decode).

## Review follow-up (build re-run, 2026-12-16)

From the PR #499 review (no Blocking findings). The owner asked for all of these to be fixed.

1. `Sources/CumulusMail/Mail.swift`, the `metadata` doc comment. Replace "Nothing validates them" with a precise statement: Cumulus does not validate the keys. Keys containing `.` or `$` queue and deliver unchanged. A key or value containing a NUL character cannot be stored in a queued job, so `deliverLater` throws when it enqueues the mail.
2. `Mail.swift`: give `MailTracking.rawValue` and `init(rawValue:)` `///` doc comments.
3. `Mail.swift`: add a Rails-analogue line to `tracking` ("Rails analogue: none in Action Mailer; sendgrid-ruby's `TrackingSettings`").
4. `Mail.swift:31-32`: re-wrap the type doc comment's inserted sentence to the paragraph's width.
5. `Tests/CumulusMailTests/SendGridDeliveryTests.swift:78`: remove the "Green before ADR 0078's change" history from the test comment; the PR body records it.
6. Commit the planner's and reviewer's memory files under `.claude/agent-memory/`. Correct the planner's stale line on dotted/`$` BSON keys, which the review probed: they round-trip; a NUL key makes the insert fail.
7. Run a Linux probe in `swift:6.2-noble` on the container's native filesystem: `swift build --build-tests`, then `swift test --filter CumulusMailTests` (Mongo-gated cases skip). It covers `emptyMailBodyIsUnchanged` on Linux Foundation's serialiser.
