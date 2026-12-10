# Issue #324: Mail: refuse a production boot while the delivery is .log (ADR 0042 decision 7)

Planned 2026-12-10 against `origin/master` a01a6e7. Nothing in this plan was
compiled or run; every claim about current behaviour was read from the
source files named beside it.

## Understanding

ADR 0042 decision 7 says "A production boot fails while the delivery is
`.log`, as for the base URL (decision 4)". Nothing implements it. The harm
the issue names is specific: an app that sets `app.cumulus.mail.defaultFrom`
and never sets `app.cumulus.mail.delivery` runs in production with
`LogDelivery`, so every `deliverNow` succeeds, sends nothing, and writes the
text part (for a magic-link mail, the raw sign-in token) to the log at
`.info`.

State of master that the issue body predates:

- #297, #298, #299 and #300 are all merged. `.sendGrid(apiKey:sandbox:)`,
  `.file(directory:)`, `.log` and CumulusTesting's `recording()` outbox all
  exist. The "Blocked By #297" line is satisfied.
- `Mail.deliverNow(on:)` throws `MailDeliveryError.noSender` **before** it
  calls the delivery when `defaultFrom` is `nil`
  (`Sources/CumulusMail/Mail+Delivery.swift`), and `deliverLater(on:)` throws
  the same error and stores nothing (`Sources/CumulusMail/Mail+DeliverLater.swift`).
  So an app with no sender can never reach `LogDelivery`: it cannot lose a
  mail silently and cannot log a token.
- The generated app (`cumulus new`) sets `.file(directory: "tmp/mail")` in
  development only, and carries the sender and SendGrid lines **commented**.
  In production it has no sender and the default `.log` delivery.
- CumulusMail runs no code in an app that never touches `app.cumulus.mail`.
  The base-URL check is installed from `app.cumulus.routes(_:)` in
  CumulusCore, which cannot see CumulusMail (CumulusMail depends on
  CumulusCore, not the reverse).

**Interpretation this plan is written against (flagged; see Open Question).**
The refusal fires when, at boot, the environment is neither development nor
testing, the command is not `assets`, **a sender is set**
(`app.cumulus.mail.defaultFrom != nil`) and the delivery is a `LogDelivery`.
An app with no sender boots with `.log`. This narrows ADR 0042 decision 7,
which has no exception, so the plan writes an extends-record, ADR 0052,
before any code. Acceptance criterion 1 ("a production boot whose mail
delivery is `LogDelivery` fails") is therefore met for an app that has a
sender, and deliberately not met for an app that has none. If the owner
rejects the narrowing at the plan gate, stop: option A in Open Question
needs a different wiring (a hook in CumulusCore) and a live production
delivery in the generated app, and this plan does not cover it.

## Milestone

M3 (PRD §5: a scheduled newsletter reaches a real inbox). The Prose need is
the subscriber confirmation and magic-link mails (`SubscriberMailer`, ported
by #307) and the campaign mails after them: a production deploy that forgot
its delivery would report every one as sent, send none, and put working
sign-in links in the log.

## ADR Coverage

- **ADR 0042 decision 7** settles that the refusal exists and that it
  follows the base URL's rule (decision 4: every environment except
  development and testing).
- **ADR 0043 decision 1** settles that nothing is delivered without a
  sender. That is the fact the narrowing rests on.
- **Not covered, so written by this issue as step 1: ADR 0052**, an
  extends-record of 0042 dated 2026-12-10. `docs/adr/README.md` says an
  accepted record is never edited, so the "amendment to ADR 0042" is a new
  record and 0042's text stays as it is. 0050 and 0051 are taken; 0052 is
  the next free number. It records:
  1. the refusal applies only when a sender is set at boot, and why
     (Open Question, option B);
  2. the `assets` command is exempt, as for the base URL, `MONGO_URL` and
     `SECRET_KEY_BASE`;
  3. the error type, `MailConfigurationError.logDelivery(environment:)`
     (a public type the app never names; `BaseURLError.notSet(environment:)`
     is the precedent);
  4. what the check does not catch: a sender first set after boot, and an
     app-written adapter that only logs;
  5. the consequence for the generated app (nothing live changes; with the
     SendGrid block uncommented, an environment other than production,
     development and testing refuses to boot until it sets a delivery).
- The record adds no call an app writes. It does change a decided
  behaviour, so the owner accepts ADR 0052 at the plan gate. No
  `/design-api` session is needed if the owner accepts option B as written
  here; one is needed if the owner prefers option C (an explicit opt-out is
  new API).

## Open Question

*Should an app that never sends mail have to configure a delivery?*

**Option A — ADR 0042 as written: every app outside development and testing
must set a non-log delivery.**

- The generated app would need a live production delivery. The choices
  today are `.sendGrid(apiKey:)`, which needs a real SendGrid key before
  `docker compose up` works on a fresh app (`MONGO_URL` and `APP_URL` have
  working local values in `compose.yaml`; a SendGrid key has none), and
  `.file(directory:)`, which in production writes sign-in links to the
  container's disk and still sends nothing: the failure this issue exists
  to stop, moved from the log to a file.
- CumulusMail cannot install the check by itself, because an app that never
  touches `app.cumulus.mail` runs none of its code and Swift has no module
  initialiser. CumulusCore would need a mail-shaped flag and a handler
  installed from `routes(_:)`, so Core learns about mail.
- Every production boot in the repo's tests and scripts would need a
  delivery: `NewCommandTests`' production runs, `bin/check-docker`, the
  production helpers in `SignedCookiesTests`, `SecretsTests` and
  `FormTokenTests` if the check sits behind `routes(_:)`, and prose-swift's
  compose deploy.
- It protects nothing extra: with no sender, no mail reaches `.log`.

**Option B — refuse only when a sender is set (recommended).**

- With `defaultFrom == nil`, `deliverNow` and `deliverLater` both throw
  `.noSender` before any adapter runs (ADR 0043 decision 1). The two harms
  the issue names need a sender. An app with no sender that tries to send
  fails loudly at the first mail.
- "A sender is set" is the app's own statement that it sends mail, and it
  is already the switch that registers the delivery job and starts the
  workers. No new setting is invented.
- The check installs from the `defaultFrom` setter, inside CumulusMail.
  CumulusCore is untouched.
- Generator consequence: no live line changes. The generated app has no
  sender, so its production boot, `bin/check-docker` and `NewCommandTests`
  are unaffected. Only wording changes (the README currently says
  "Production mail is logged, not sent", which is not what happens with no
  sender). With the SendGrid block uncommented, production gets SendGrid or
  refuses on `SENDGRID_API_KEY` as today; a `staging` environment now
  refuses to boot naming `app.cumulus.mail.delivery`, because the block
  sets a delivery only for production. That is the designed behaviour and
  the template comments say so.
- Limit: the check reads the state at boot. An app that first sets a sender
  after boot is not caught. `defaultFrom`'s documentation already says to
  set it in `configure(_:)`.

**Option C — an explicit opt-out** (`app.cumulus.mail.delivery = .disabled`
or similar).

- New app-facing API, so `/design-api` first. It still needs option A's
  hook in CumulusCore, and the generated app would ship the opt-out live.
  It asks every app without mail to write a line whose meaning ("this app
  has no mail") an unset sender already carries.

**Rejected outright: exempt apps with "no mailer registered".** There is no
mailer registry. A mailer is a plain struct (ADR 0042 decision 1).

**Recommendation: option B, recorded as ADR 0052.** It narrows ADR 0042
decision 7, which is why the record is step 1 and why the narrowing is
stated in Understanding rather than applied quietly.

## Files to Touch

- `docs/adr/0052-log-delivery-boot-refusal-needs-a-sender.md` — new
  extends-record of 0042 (contents under ADR Coverage and Open Question).
  Follow the shape of `docs/adr/0043-mail-sender-and-header-safety.md`:
  status line `accepted · 2026-12-10 · extends 0042 (mail), 0043 (sender)`,
  pulling need, the surface (the unchanged `configure.swift` lines and the
  error), decisions, rejected options A and C, consequences.
- `docs/adr/README.md` — one index line for 0052.
- `Sources/CumulusMail/LogDeliveryBootHandler.swift` — new. Holds
  `struct LogDeliveryBootHandler: LifecycleHandler` (internal), the public
  `MailConfigurationError`, `MailService.installLogDeliveryBootHandler()`
  and a private installed-once `StorageKey`. Mirrors
  `Sources/CumulusCore/BaseURL.swift` lines 137–186.
- `Sources/CumulusMail/MailService.swift` — the `defaultFrom` setter calls
  `installLogDeliveryBootHandler()` when the new value is not `nil`; the
  `///` on `delivery` and `defaultFrom` state the refusal.
- `Sources/CumulusMail/MailDelivery.swift` — `LogDelivery`'s and `.log`'s
  `///` only: outside development and testing an app with a sender refuses
  to boot on it. No code change.
- `Tests/CumulusMailTests/LogDeliveryBootTests.swift` — new suite (Test
  Strategy).
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — comments only:
  the development block's "Other environments keep the default, `.log`,
  until the app sets a delivery" and the SendGrid block's lead comment.
  The commented block's seven lines stay byte-identical (they are pinned by
  `sendGridBlockCommented` in `NewCommandTests`).
- `Sources/cumulus/AppTemplate/README.md` — the paragraph starting
  "Production mail is logged, not sent" (about line 309).
- `Sources/cumulus/AppTemplate/.env.example` — the `SENDGRID_API_KEY`
  comment's "Other environments never read it" sentence gains the refusal.
- `Sources/cumulus/AppTemplate/compose.yaml` — only if its SendGrid comment
  needs the same sentence; keep `# SENDGRID_API_KEY:` and `# MAIL_FROM:`
  lines byte-identical.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one text test for the new
  wording, and two runs added to `sendGridBootInGeneratedApp`.
- `.claude/skills/cumulus-conventions/SKILL.md` — the mail bullet
  "`app.cumulus.mail.delivery` defaults to `.log`" gains the rule and the
  error's name.
- `docs/issues/m3/README.md` — tick `- [ ] #324` (line 142).

Not touched: anything in `Sources/CumulusCore`, `Sources/CumulusQueue`,
`Sources/CumulusTesting`, `Sources/CumulusFixtures`, `bin/`, `Package.swift`,
`docs/adr/0042-mail.md`, and `../prose-swift`.

## Order of Operations

1. **Write ADR 0052 and its index line.** Verifiable by reading. This is
   the gate: the owner accepts the narrowing here.
2. **Add `MailConfigurationError`** in the new file:

   ```swift
   public enum MailConfigurationError: Error, Equatable, CustomStringConvertible {
       case logDelivery(environment: String)
   }
   ```

   `Sendable` is implied for an enum of `String`; state it if the compiler
   asks. Description, one sentence per claim, each true whenever the error
   is thrown (the handler throws only with a sender set and a
   `LogDelivery`, default or assigned):

   > app.cumulus.mail.delivery is .log in the \<environment\> environment
   > and app.cumulus.mail.defaultFrom is set. The log delivery sends
   > nothing, and at info level it writes each mail's text part, with any
   > sign-in link in it, to the log. In configure, set a delivery that
   > sends, such as app.cumulus.mail.delivery = .sendGrid(apiKey: key), or
   > leave app.cumulus.mail.defaultFrom unset if this app sends no mail.

   Do not write "mail is logged": production's default log level hides
   `.info`. `///` on the type and case, with the Rails note from the issue
   (Rails has no equivalent; `delivery_method` defaults to `:smtp` and
   fails at send time).
3. **Add `LogDeliveryBootHandler`** in the same file. Only the sync
   `didBoot`, as `BaseURLBootHandler` (the async default forwards to it and
   `app.testing()` calls only the sync path):

   - return unless `environment != .development`, `environment != .testing`;
   - return if `AssetBootHandler.isAssetsCommand(environment.arguments)`
     (`package` in CumulusCore, already callable from CumulusMail; do not
     write a second definition);
   - return if `application.cumulus.mail.defaultFrom == nil` (read at boot,
     so a sender set and then cleared boots);
   - return unless `application.cumulus.mail.delivery is LogDelivery`;
   - `throw MailConfigurationError.logDelivery(environment: environment.name)`.
4. **Add `MailService.installLogDeliveryBootHandler()`** (internal): guard
   on a private `StorageKey` of `Bool`, set it, `application.lifecycle.use(…)`.
   Copy `installBaseURLBootHandler()`.
5. **Call it from the `defaultFrom` setter** inside the existing
   `if newValue != nil`, beside `registerFrameworkJob`. The check runs at
   boot, so the order of `defaultFrom` and `delivery` in `configure` does
   not matter.
6. **Write `LogDeliveryBootTests`** and run
   `swift test --filter CumulusMailTests`. Then run the whole suite: no
   existing test boots a non-development environment with a sender (grep
   for `production` and `Environment(name` in `Tests/CumulusMailTests`,
   `Tests/CumulusFixturesTests` and `Tests/CumulusQueueTests` finds none on
   a01a6e7; repeat the grep after rebasing).
7. **Update the `///` comments** on `delivery`, `defaultFrom`, `LogDelivery`
   and `.log`.
8. **Update the generator template wording** (`configure.swift` comments,
   `README.md`, `.env.example`, `compose.yaml` if needed). What the text
   must now say: a new app sets no sender, so it sends nothing and
   `deliverNow` throws `noSender`; once `defaultFrom` is set, every
   environment other than development and testing refuses to boot while
   the delivery is `.log`; the block as written sets a delivery for
   production only, so another such environment (staging) needs its own
   line. Remove "Production mail is logged, not sent".
9. **Update `NewCommandTests`** (Test Strategy), then run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
   MongoDB up. This is the production-boot probe of the generated app.
10. **Update `SKILL.md`** and **tick #324** in `docs/issues/m3/README.md`.
11. **`bin/check`**, and state the result in the PR body. Run
    `bin/check-docker` if Docker is available and say so either way; the
    generated app has no sender, so it is expected to pass unchanged.
    The PR body states the narrowing and links ADR 0052.

## Test Strategy

All new framework tests are Mongo-free. Setting `defaultFrom` installs the
queue, whose boot handler only checks the job registry and schedules
(`Sources/CumulusQueue/QueueBootHandler.swift`) and needs no database.
`routes(_:)` is not called, so the base-URL handler is not installed and no
`APP_URL` is needed.

**`Tests/CumulusMailTests/LogDeliveryBootTests.swift`, `@Suite("Log
delivery boot refusal")`.** App shape, copied from
`Tests/CumulusCoreTests/BaseURLTests.swift`:
`Application.make(Environment(name: name, arguments: ["App"]))`, then
`try app.testing()` as the boot, with `asyncShutdown` on both paths. Pass
`arguments` explicitly: `Environment.production`'s default is the test
runner's command line.

| Case | Setup | Expect |
|---|---|---|
| `productionBootWithSenderAndDefaultDeliveryFails` | production, sender, delivery untouched | `#expect(throws: MailConfigurationError.self)`; equals `.logDelivery(environment: "production")`; description contains `app.cumulus.mail.delivery` |
| `explicitLogIsRefusedToo` | production, sender, `delivery = .log` | same error |
| `stagingIsRefusedToo` | `staging`, sender | `.logDelivery(environment: "staging")` |
| `developmentAndTestingBoot` (arguments `development`, `testing`) | sender, `.log` | boots |
| `productionBootsWithAnotherDelivery` (one case each) | production, sender set first, then `.sendGrid(apiKey: "SG.x")`, `.file(directory:)` on `withTemporaryPath`, the suite's `RecordingDelivery`, and `app.cumulus.mail.recording()` | boots; for `.file`, the directory does not exist afterwards (a boot delivers nothing) |
| `assetsCommandIsExempt` | production, arguments `["App", "assets", "build"]`, sender, `.log` | boots |
| `noSenderBootsWithLog` | production, no sender | boots; `deliverNow` throws `.noSender`; a `CapturingLogHandler` (in `MailTestSupport.swift`) recorded no line containing the recipient |
| `clearedSenderBoots` | production, sender set then set to `nil` | boots |
| `errorText` | none | description contains `app.cumulus.mail.delivery`, `app.cumulus.mail.defaultFrom`, the environment name and `.sendGrid(` |

Each guard has a case that fails without it: the environment guard
(`developmentAndTestingBoot`), the assets exemption
(`assetsCommandIsExempt`), the sender read at boot (`noSenderBootsWithLog`,
`clearedSenderBoots`), the `is LogDelivery` test (the first case against
`productionBootsWithAnotherDelivery`), the install (the first case). The
implementer checks this by removing each guard once and watching the named
case fail.

**`Tests/CumulusCLITests/NewCommandTests.swift`.**

- New text test, `theAppSaysWhenLogDeliveryRefusesToBoot`: the generated
  README and `.env.example` name `app.cumulus.mail.delivery`'s refusal, and
  the README no longer contains "Production mail is logged, not sent".
  Pin short phrases, not paragraphs.
- `sendGridBootInGeneratedApp` (runs under `CUMULUS_GENERATOR_BUILD=1` with
  MongoDB reachable) gains two runs:
  1. with the block uncommented: `[binary, "routes", "--env", "staging"]`
     with `MONGO_URL` and `APP_URL` set and `SENDGRID_API_KEY` unset exits 1,
     the output contains `app.cumulus.mail.delivery`, and it does not contain
     `Fatal error`;
  2. after the original `configure.swift` is restored and rebuilt:
     `[binary, "routes", "--env", "production"]` with `MONGO_URL` and
     `APP_URL` exits 0. This is the direct proof of "the generated app
     still boots in production". (`seedGeneratedDatabase`'s
     `--allow-production` run already implies it; this one says it.)
- Existing pins that must keep passing unchanged: `sendGridBlockCommented`
  / `sendGridBlockUncommented`, `appCarriesTheSendGridBlockCommented`,
  `appWritesDevelopmentMailToTmpMail`, `appReadsAppURL`, and the existing
  four runs of `sendGridBootInGeneratedApp` (a production boot without the
  key still fails in `configure` with `SENDGRID_API_KEY is not set`, before
  the new handler runs).

**Existing tests that change:** none are expected to. If a suite fails
because it boots a non-development environment with a sender and `.log`,
that suite gives its app a delivery; do not weaken the check.

`Tests/CumulusDataTests/PublicTypeNameTests.swift` scans
`Sources/CumulusMail`, so it checks `MailConfigurationError` against
Foundation and Vapor. It needs no edit (only CumulusTesting's surface is an
exact list).

No goldens are involved. No Linux-only fault is expected (no paths, no
Glibc), so no container probe is planned.

## Non-Goals

- Changing ADR 0042's text. The narrowing is ADR 0052.
- A check at send time (`deliverNow` refusing `LogDelivery` outside
  development), or a new `MailDeliveryError` case. The case would break
  the exhaustive switch in `DeliverMailJob.perform` and is not a delivery
  failure. If the after-boot gap matters later, file a follow-up.
- An opt-out API (`.disabled`, `.none`).
- Any hook in CumulusCore, or moving the check behind `routes(_:)`.
- Uncommenting the generated app's sender or SendGrid lines, setting a
  production delivery in it, or changing the block's
  `if app.environment == .production` condition.
- Changing `LogDelivery`'s behaviour or log level.
- Catching app-written adapters that only log.
- Edits to `bin/check-docker`, to `CumulusFixtures`, or to `../prose-swift`
  (#307 is being ported there in parallel).
- SendGrid (#299) and file delivery (#298) behaviour.

## Risks

- **The narrowing needs the owner's yes.** Acceptance criterion 1 as
  written has no "with a sender" clause. If option A is chosen instead,
  this plan's wiring and generator sections are wrong and it must be
  re-planned.
- **prose-swift.** Once #307 sets `defaultFrom`, every environment of the
  port other than development and testing needs a delivery, including its
  compose deploy, which builds against the main cumulus checkout. On
  a01a6e7 prose-swift's `configure.swift` sets no mail line, so nothing
  breaks today; tell the #307 session.
- **Unprobed:** that a production-environment `Application` with a sender
  and no database boots through `app.testing()`. It follows from reading
  `QueueBootHandler` and `JobQueue.installOnce()`, and the base-URL tests
  boot production the same way, but nobody ran it. If
  `productionBootsWithAnotherDelivery` fails for an unrelated reason, that
  is where to look.
- **`--env staging` in the nested build** relies on Vapor accepting a
  custom environment name and on only `production` needing the asset
  manifest (`AssetBootHandler` checks `== .production`). Read, not run.
- **Handler order.** The queue's boot handler is installed by the same
  setter. Both only validate, so either order is correct; if a duplicate
  job name and a log delivery coexist, which error shows first depends on
  the order. Do not pin it.
- **Template wording pins.** `NewCommandTests` has a text scan for
  `--prune`/`--force` and several README section tests; reword inside the
  existing paragraphs and rerun the whole `CumulusCLITests` suite.
- The nested generator build takes minutes and needs MongoDB; without
  Mongo the two new runs are skipped with the rest of that function, and
  the PR body must say whether they ran.

## Complexity Assessment

medium — the code is one small lifecycle handler and one error type, but
the issue also carries a decision that narrows an accepted ADR (a new
record), wording changes across four generated files, and a nested
generate-then-build proof.

## Amendment (2026-12-10, approved by the owner after the build halted at step 9)

The staging run in `sendGridBootInGeneratedApp` exited 5, not 1: the
generated `Sources/cumulus/AppTemplate/app/Entrypoint.swift` catches errors
from `configure(app)` but not from `app.execute()`, so a boot-handler
refusal escapes `main` without `asyncShutdown()` and Vapor traps
("ServeCommand did not shutdown before deinit"). The base-URL refusal
shares the path.

Added to Files to Touch: `Sources/cumulus/AppTemplate/app/Entrypoint.swift`.

Added step 8a: wrap `try await app.execute()` exactly as `configure(app)`
is wrapped (`app.logger.report(error:)`, `try? await app.asyncShutdown()`,
`exit(1)`), then `try await app.asyncShutdown()` on success. Pin the new
text in `NewCommandTests` if the template's text is pinned elsewhere.
The staging test stays as planned (exit 1 plus the message). Also confirm,
in the generated-app build, that a base-URL refusal (production, no
`APP_URL`) now exits 1 rather than trapping; add that as an assertion if
it fits the existing run cheaply.

## Amendment 2 (2026-12-10, owner-approved after review of PR #354)

Review non-blocking finding 1: the comments in
`Sources/CumulusData/DatabaseCommands.swift` (`DatabasePrepareCommand.run`
and the command after it) said the generated `Entrypoint.main` rethrows
an error from `app.execute()`. Reword them: the generated entrypoint now
exits 1, `exit(_:)` stays so `--check` keeps its own status, and apps
generated before #324 still trap. Comments only; no behaviour change.
