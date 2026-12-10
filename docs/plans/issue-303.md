# Issue #303: CLI: cumulus g job and cumulus g mailer

Planned 2026-12-10 against `origin/master` fddfa67 (branch
`automated/issue-303-g-job-mailer-12f5a7`). Shapes marked **probed** were
hand-written into a fresh `cumulus new` app (built from this worktree, path
dependency on it), built with `swift build --build-tests`, linted with the
app's `.swift-format --strict`, and run against a local MongoDB on Swift
6.4.2 (macOS). Nothing here was run on Linux.

## Understanding

Two new generators under `cumulus g`, replacing the "lands with its
milestone" placeholder for `job` and `mailer`:

- `cumulus g job <Name> [field specs…]` writes `app/jobs/<Name>Job.swift`
  (a `Job` struct, its stored fields, an empty `perform`) and
  `Tests/AppTests/<Name>JobTests.swift`, then prints the
  `app.cumulus.queue.jobs` registration step (ADR 0040 §10).
- `cumulus g mailer <Name> <action…>` writes `app/mailers/<Name>Mailer.swift`,
  an HTML and a text view per action, `app/views/layouts/mailer.html` when
  the app has none, and `Tests/AppTests/<Name>MailerTests.swift`. It prints
  no step: mailers are registered nowhere (ADR 0042 decision 10).

Both use the existing writer (`GeneratedFileWriter`: `create` / `identical` /
`skip` / `force`, refusal listing every conflicting file, `--force`,
`--skip`, `--directory`), edit no existing file, and are pinned by goldens
plus a gated nested build.

### Where the issue text and the ADRs or the port differ

The issue header says the ADR wins. Each row is planned as the right-hand
column; the implementer copies this table into the PR body.

| # | Issue text | ADR / port (planned) |
|---|---|---|
| 1 | Text parts `confirmation.txt`, `magic_link.txt` | **`confirmation.text.txt`, `magic_link.text.txt`** (ADR 0042 decisions 2 and 10; prose-swift `app/views/subscriber_mailer/*.text.txt`). A bare `confirmation.txt` beside `confirmation.html` is a build error: both name `SubscriberMailerConfirmation`. |
| 2 | "a mailer layout pair (`layouts/mailer.html`, `layouts/mailer.txt`)" | **Only `layouts/mailer.html`.** ADR 0042 decision 2: the text part has no layout (ADR 0012 refuses `@layout` in `.txt`); decision 10 lists only the HTML layout; prose-swift has only `layouts/mailer.html`. `cumulus new` does not create it (checked: `Sources/cumulus/AppTemplate/app/views/layouts/` holds only `application.html`), so `g mailer` creates it once. |
| 3 | Sample `cumulus g job SendNewsletter newsletterID:ObjectID` (also ADR 0040 §10's own sample) | ADR 0040 §10's rule is "the field grammar is `g model`'s", and the issue's third criterion refuses a type outside ADR 0033's grammar. `ObjectID` is not in that grammar, so the sample command is **refused**. The spelling is `newsletter:references`, which declares `newsletterID: ObjectID` (ADR 0033 "Field specs"). The ADR's sample contradicts its own rule; accepted ADRs are not edited (docs/adr/README.md), so the PR body records it. The refusal gains a hint for this exact mistake (Files to Touch, `FieldSpec.swift`). |
| 4 | Output line `next    register SendNewsletterJob.self in app/config/configure.swift` | The existing report format: status lines, then `Next steps:` with a numbered step, "as `g model` prints the `app.cumulus.models` line" (ADR 0040 §10). No `next` status exists in `GeneratedFileWriter`. |
| 5 | Mailer listing omits the layout | The layout line is printed too (`create` the first time, `identical` or `skip` after). |

### Differences from the hand-written port (prose-swift at `origin/master`, prose-swift#19)

Read with `git -C ../prose-swift show origin/master:<path>`; the checkout's
branch was not changed.

- `app/jobs/PublishScheduledPostsJob.swift`: `import CumulusData`, `import
  CumulusQueue`, a doc comment naming the Rails file, `struct X: Job` with
  `func perform(_ job: JobContext) async throws`. The generated job is this
  shape. The port's job has no stored fields and is registered by
  `recurring`; a generated job is registered in `jobs`.
- `Tests/AppTests/PublishScheduledPostsJobTests.swift`: enqueue, then
  `performEnqueued()` at the default instant, then
  `enqueued(X.self).isEmpty`. The generated test is that sequence. The port
  boots through its own `SiteTestDatabase.withApp`; a fresh app has no such
  helper, so the generated test uses `withApp(configure: configure)` as the
  generated `AppTests` and `g controller` tests do, and is not Mongo-gated
  (neither are they).
- `app/mailers/SubscriberMailer.swift`: `import CumulusCore`, `import
  CumulusMail`, `struct SubscriberMailer: Sendable` with `var baseURL:
  BaseURL`, one method per action returning `Mail(to:subject:html:text:)`.
  The generated mailer is this shape with ADR 0042 decision 10's signature
  (`to: EmailAddress`, placeholder subject, views without props). The port's
  `branding` field, model argument and token are app code.
- Views: `@template(…)` on line 1, `@layout(Layouts.Mailer(…))` on line 2 of
  the HTML part; the text part has `@template(…)` and no layout. Generated
  the same way with no props.
- `app/views/layouts/mailer.html`: a table frame around `@children`. The
  generated layout is that frame with `children: Slot` as its only prop (ADR
  0042 decision 10), without the branding props, logo and footer component.
- The port has **no** mailer test file (the mailer is covered through
  `SubscribersTests`). The generated test follows ADR 0042 decision 10: one
  test per action that builds the mail and checks recipient and subject. It
  needs no database.

### Interpretations planned against (flag in the PR body)

1. **Job fields are `name[:type[?]]`.** `g model`'s types, `?`, snake-to-camel
   names and the `references` → `<name>ID` rule apply unchanged. Three things
   in `FieldSpec.parse` exist only because a model has indexes, generated
   members and a form; for a job they would be refused with a message that is
   false, so the job grammar differs there:
   - a modifier (`:unique`, `:index`, or any third part) is refused, naming
     the spec: a job has no indexes;
   - `id`, `createdAt`, `updatedAt` are ordinary field names (a job generates
     none of them);
   - `bool?` is accepted (the model refusal is "a checkbox cannot send nil").
2. **A mailer takes no namespace.** ADR 0042 decision 10 says "the name
   grammar is `g controller`'s". Planned: the name spelling rule
   (`GeneratorNames.typeName`: `Subscriber`, `subscriber`,
   `subscriber_mailer`) and `g controller`'s action rule (a lower-case Swift
   identifier, no keyword, none twice). `Admin::Subscriber` is refused as an
   invalid name. No Prose mailer is namespaced (`prose-rails/app/mailers/`:
   `subscriber`, `newsletter`, `digest`, `post_notification`, `comment`), and
   a namespaced mailer would need a namespace enum, a prefixed file name and
   a view directory nobody has asked for.
3. **The generated job test fails until the printed step is done**, as a
   `g controller` test fails until its routes are listed. Probed: with the
   job not in `app.cumulus.queue.jobs` the test fails with `job type
   CleanupJob is not registered: for an app job, add CleanupJob.self to
   app.cumulus.queue.jobs; …`. The first acceptance criterion ("generated
   tests pass in a fresh `cumulus new` app") is therefore met after the
   printed step, which the nested build applies from the same string the
   command prints (the `g scaffold` nested build does the same with its
   routes and models lines).

## Milestone

**M3 — Jobs, mail, subscribers** (docs/PRD.md §5). The Prose need: the port
writes more jobs and mailers after the two hand-written ones
(`PublishScheduledPostsJob` in prose-swift#18, `SubscriberMailer` in
prose-swift#19): `SendNewsletterJob`, `SendScheduledNewslettersJob`,
`SendPostNotificationsJob`, `SendDigestsJob`, and `NewsletterMailer`,
`PostNotificationMailer`, `DigestMailer` (#310, #312, #313). Epic #20 seeds
`cumulus g job|mailer`; PRD §4.6 lists both generators; ADR 0033 left both
to M3.

## ADR Coverage

No new ADR is needed. Nothing here adds framework API; the app-developer
surface is two CLI commands whose shapes are decided:

- **ADR 0040 §10** (`cumulus g job`): the two files, the printed
  `app.cumulus.queue.jobs` line, the field grammar.
- **ADR 0042 decision 10** (`cumulus g mailer`): the mailer struct and its
  method signature, the view names, the layout created when missing and its
  one prop, the test, "registers nothing". Decision 2 fixes `.text.txt`.
- **ADR 0033 decision 1 and 2** (emitters, goldens, nested build; the write
  policy), **ADR 0034 decision 1** (no two `.swift` basenames under `app/`),
  **ADR 0035 decision 2** (the create-if-missing classification, used here
  for the layout: ADR 0042 decision 10's "if it does not exist"), **ADR
  0020 / 0007 / 0012** (view type names), **ADR 0047** ("#303 calls
  `performEnqueued()` with the default instant").
- ADR 0045's consequence "#303 uses `linkPaths` as described in decision 4"
  constrains how a test reads links from a delivered mail. The generated
  test builds the mail and delivers nothing (ADR 0042 decision 10), so it
  reads no links; nothing contradicts 0045.

Not decided by any ADR and settled here as CLI behaviour, not API: the three
interpretations above, the wording of the printed step, and the refusals in
"Order of Operations" step 3 and 5. If review wants any of them made
durable, that is a short `extends` record (0055 or later; `ls docs/adr` and
`gh pr list` first: master ends at 0051 and no PR was open on 2026-12-10),
written after the fact as ADR 0034 was for #213. It does not gate the build.

One defect in an accepted ADR, reported and not fixed: ADR 0040 §10's sample
command (`newsletterID:ObjectID`) is refused by the grammar the same
paragraph names (row 3 above).

## Files to Touch

New source files (all in the `cumulus-cli` target, which links only
ArgumentParser and CumulusAssets: no Vapor, no framework target):

- `Sources/cumulus/GenerateJob.swift` — the `job` subcommand: arguments
  (`name`, `fields`, `--directory`, `WriteOptions`), `validate()`,
  `parsed()`, `static files(…)`, `static steps(…)`, `static jobsLine(_:)`
  and `static jobsStep(_:)` (the printed strings, reused by the nested
  build). Modelled on `GenerateModel.swift`.
- `Sources/cumulus/JobEmitter.swift` — pure functions from (job type,
  `[FieldSpec]`) to the text of the job file and the test file.
- `Sources/cumulus/GenerateMailer.swift` — the `mailer` subcommand:
  arguments (`name`, `actions`, `--directory`, `WriteOptions`), validation
  of the actions, `static files(…)`. Modelled on `GenerateController.swift`.
- `Sources/cumulus/MailerEmitter.swift` — pure functions for the mailer
  file, the HTML and text view of one action, the layout, and the test file;
  the layout path constant.

Edited source files:

- `Sources/cumulus/CLI.swift` — add `GenerateJob.self` and
  `GenerateMailer.self` to `Generate.subcommands` (before
  `GeneratePending.self`); narrow `GeneratePending`'s doc comment and its
  `@Argument` help to `migration`. `GeneratePending` stays: `g migration`
  is out of scope and still reaches it.
- `Sources/cumulus/GeneratorNames.swift` — add `static func
  suffixedType(_ name: String, suffix: String) throws(GeneratorNameError) ->
  String` (type-case the name, append the suffix unless it already ends in
  it, refuse a name that is only the suffix); add
  `GeneratorNameError.suffixOnly(name:suffix:)`; add `Job`, `JobContext`,
  `Mail`, `EmailAddress` to `reservedTypes` under a new comment line ("What
  `g job` and `g mailer` write"). The set's own doc comment defines it as
  the types generated app code spells unqualified; after this issue that
  includes these four, and a model named `Mail` would shadow `Mail(` in
  every generated mailer.
- `Sources/cumulus/FieldSpec.swift` — give `parse(_:)` and `parse(all:)` a
  parameter saying who owns the field (for example `for owner: Owner =
  .model`, `enum Owner { case model, job }`; the default keeps every
  existing call and test unchanged). Under `.job`: skip the `reservedNames`
  and `optionalBool` refusals; refuse any spec with three or more `:` parts
  with a new `FieldSpecError.jobFieldModifier(String)`. In
  `FieldSpecError.unknownType`'s description add a branch, before the enum
  hint, for a type that equals `ObjectID` ignoring case (see step 2 for the
  text).

New test files (new suites, so the edits to existing CLI test files stay at
one line; see Coordination):

- `Tests/CumulusCLITests/GenerateJobCommandTests.swift` — `@Suite("cumulus g
  job")`.
- `Tests/CumulusCLITests/GenerateMailerCommandTests.swift` —
  `@Suite("cumulus g mailer")`.
- `Tests/CumulusCLITests/GeneratedJobAndMailerBuildTests.swift` — the gated
  nested build: `generatedJobBuilds`, `generatedMailerBuilds`.
- `Tests/CumulusCLITests/Goldens/job-send-newsletter/` — `app/jobs/SendNewsletterJob.swift`,
  `Tests/AppTests/SendNewsletterJobTests.swift`, `stdout.txt` (written by
  update mode, then reviewed by eye).
- `Tests/CumulusCLITests/Goldens/mailer-subscriber/` — `app/mailers/SubscriberMailer.swift`,
  `app/views/subscriber_mailer/{confirmation,magic_link}.{html,text.txt}`,
  `app/views/layouts/mailer.html`, `Tests/AppTests/SubscriberMailerTests.swift`,
  `stdout.txt`.

Edited test file:

- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` — one pin, in
  `parsesTheCommand` (near line 60): `["g", "job", "Welcome"]` parsed as
  `GeneratePending` becomes `["g", "migration", "AddIndex"]` with
  `generator == "migration"` and `arguments == ["AddIndex"]`. `g job` no
  longer reaches the placeholder; this is the behaviour change the issue
  asks for, not a regression.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — a `### cumulus g job|mailer
  (#303, ADR 0040 §10, ADR 0042 decision 10)` subsection after the
  `g model|controller|scaffold` one (what each writes, the job field
  grammar's three differences, `.text.txt`, the layout created once and kept
  under `--force`, the printed step); in the Mail section change
  "`cumulus g mailer` (#303) follows" to say it landed; add the four names
  to the sentence listing what `reservedTypes` covers.
- `docs/issues/m3/README.md` — tick `- [ ] #303 — CLI: cumulus g job|mailer`
  (line 155) in the build commit.

Not touched, on purpose: everything under `Sources/cumulus/AppTemplate/`
(`Entrypoint.swift`, `configure.swift`, the README, `Package.swift`),
`NewCommandTests.swift`, `GenerateScaffoldCommandTests.swift`,
`GeneratorTestSupport.swift`, `Package.swift` (the test target already
depends on CumulusTemplates, CumulusCore, CumulusTesting and excludes
`Goldens`), and every framework target.

## Order of Operations

**0. Rebase.** `git fetch origin && git rebase origin/master`. #324 is in
flight in a parallel session and edits `AppTemplate/app/Entrypoint.swift`,
`AppTemplate/app/config/configure.swift` and CLI tests. This plan depends on
exactly three facts about the template: `configure.swift` contains the line
`    try app.cumulus.routes(Routes.self)\n` (the nested build's anchor, the
one `GenerateScaffoldCommandTests.applyPrintedLines` already uses) and the
line `import Vapor\n` with only `Cumulus…` imports that sort before
`CumulusQueue` above it; and `app/views/layouts/mailer.html` is not in the
template. Re-check both after
the rebase; if #324 or anything else added a mailer layout to `cumulus new`,
stop and report (the layout step below would then be `identical`/`skip`
from the first run and the golden changes).

**1. Names** (`GeneratorNames.swift`). `suffixedType("SendNewsletter",
suffix: "Job")`, `("SendNewsletterJob", …)`, `("send_newsletter", …)` and
`("send_newsletter_job", …)` all give `SendNewsletterJob`; the same for
`Mailer`. Rule: `typeName(name)` first (so `::`, `/`, `-`, a leading digit
are `invalidName`), then append the suffix unless the type already ends in
it. A name that type-cases to exactly the suffix (`Job`, `job`, `Mailer`,
`mailer`) throws `.suffixOnly`, described as `'job' names no job: give its
name, such as SendNewsletter` / `'Mailer' names no mailer: give its name,
such as Subscriber` (pick the example by suffix). The match is on the
type-cased name, so `subscribermailer` gives `SubscribermailerMailer`; say
so in the doc comment. Derived values the emitters need, as small helpers
beside it or on the emitters: the mailer's view directory
`GeneratorNames.underscore(type)` (`subscriber_mailer`), the Rails file
`underscore(type) + ".rb"`. Add the four reserved types.
Verify: unit tests in step 6.

**2. Field grammar** (`FieldSpec.swift`), behaviour under `.job` as listed
in Files to Touch. Texts:
- `jobFieldModifier(spec)`: `'slug:string:unique' has more than a name and
  a type; a job's field is name[:type[?]], with no unique or index`. Thrown
  for any spec with three or more parts under `.job`, before the modifier is
  looked up, so `a:int:nope` and `a:b:c:d` get the same true message.
- `unknownType`, new branch when the type equals `ObjectID` ignoring case,
  replacing the "enums are written by hand" tail for that type only: `; for
  an ObjectID write name:references, which adds ID to the name
  (newsletter:references declares newsletterID: ObjectID)`. This is the
  mistake ADR 0040 §10's sample invites, and it is equally true for `g model`
  and `g scaffold`. Do not suggest `newsletterID:references`: it declares
  `newsletterIDID`.
Existing `FieldSpecTests` must pass unchanged (they use `Post.Status`,
`date?`, `uuid`; none is `ObjectID`).

**3. `g job`** (`JobEmitter.swift`, `GenerateJob.swift`).

Command: `commandName: "job"`, abstract `Generate a background job and its
test.`, a `discussion` giving the field grammar (`name[:type[?]]`, the
accepted types from `FieldType.accepted`, `references` → `<name>ID:
ObjectID`, and the zsh-quoting sentence `g model` prints). `validate()`
calls `write.policy()` and `parsed()`, so every usage error exits 64 before
any file is read. `parsed()` maps `GeneratorNameError` and `FieldSpecError`
to `ValidationError(error.description)`; the field message names the spec,
which is what "refused naming the field" asks for.

`run()` is `Dev.applicationDirectory(directory)`, the writer, then
`print(GeneratedFileWriter.report(outcomes, steps: …), terminator: "")`,
exactly as `GenerateModel.run()`.

Files, in this order: `app/jobs/<Type>.swift`, `Tests/AppTests/<Type>Tests.swift`.

`app/jobs/SendNewsletterJob.swift` for `SendNewsletter newsletter:references`
(**probed**: compiles, lints, and the fields `id`, `job`, `name`,
`maxAttempts` and `perform` compile as stored properties beside the protocol's
members and the `job` parameter, so no field name beyond Swift keywords is
reserved):

```swift
import CumulusData
import CumulusQueue

/// <one or two doc lines: what to write here, the Rails analogue
/// `app/jobs/send_newsletter_job.rb`, how it is enqueued
/// (`try await req.queue.enqueue(SendNewsletterJob(newsletterID: …))`), and
/// that delivery is at-least-once so `perform` must be idempotent>
struct SendNewsletterJob: Job {
    var newsletterID: ObjectID

    func perform(_ job: JobContext) async throws {
        // <one comment line: do the work here; `job.db`, `job.now`>
    }
}
```

- Imports, in swift-format's order: `CumulusData` only when a field is
  `references`; `CumulusQueue` always (without it `Job` resolves to the
  standard library's deprecated `_Concurrency.Job`); `Foundation` only when
  a field is `datetime`.
- Fields are `var <name>: <swiftType>` in the order typed, then a blank
  line, then `perform`. With no fields the struct holds only `perform`.
- Wrap the doc comment with `SwiftLayout.docComment`; every spelling in it
  must exist (grep `Sources/CumulusQueue/JobQueue.swift` for `req.queue`,
  `enqueue`).

`Tests/AppTests/SendNewsletterJobTests.swift` (**probed**, including twelve
consecutive runs with two generated job suites draining in parallel on one
database):

```swift
import CumulusData
import CumulusQueue
import CumulusTesting
import Testing
import Vapor
import VaporTesting

@testable import App

/// <what it proves; that it needs the test database (`CUMULUS_TEST_MONGO_URL`)
/// and fails with "not registered" until the job is listed in
/// `app.cumulus.queue.jobs`; Rails analogue `test/jobs/send_newsletter_job_test.rb`>
@Suite("SendNewsletterJob")
struct SendNewsletterJobTests {
    @Test("is registered and performs")
    func performs() async throws {
        try await withApp(configure: configure) { app in
            try await app.cumulus.queue.enqueue(SendNewsletterJob(newsletterID: ObjectID()))
            try await app.cumulus.queue.performEnqueued()
            #expect(try await app.cumulus.queue.enqueued(SendNewsletterJob.self).isEmpty)
        }
    }
}
```

- Sample argument per type: `string`/`text` `"value"`, `int` `1`, `double`
  `1.5`, `bool` `true`, `datetime` `Date(timeIntervalSince1970: 0)` (adds
  `import Foundation`), `references` `ObjectID()` (adds `import
  CumulusData`). An optional field gets the same value as a required one.
  Every field is passed, in declaration order.
- The `enqueue(` call must stay within 110 columns for any field list: lay
  the initializer out with `SwiftLayout.call`/`callPerLine` (the helpers in
  `ModelEmitter.swift`), as the scaffold emitter does for its fixtures.
- Do **not** call `app.cumulus.queue.reset()`: its doc comment forbids it in
  tests that run in parallel on one database, and every generated suite
  shares the app's test database.

Printed step (one step, always; `GenerateJob.jobsLine(type)` is
`app.cumulus.queue.jobs = [SendNewsletterJob.self]`):

```
create  app/jobs/SendNewsletterJob.swift
create  Tests/AppTests/SendNewsletterJobTests.swift

Next steps:

1. In app/config/configure.swift, add `import CumulusQueue` if it is missing, and add SendNewsletterJob.self to `app.cumulus.queue.jobs`. An app that lists no jobs yet adds this line to `configure(_:)`:

        app.cumulus.queue.jobs = [SendNewsletterJob.self]

```

Every clause must be true: the file is named, the line is exact, and the
line works anywhere in `configure(_:)` (the setter only stores the list and
installs the boot handler). Probed: the line compiles in the stock
`configure.swift` even without the import, because the job file imports
CumulusQueue; the import is printed anyway, since that leak is not something
to depend on (prose-swift's `configure.swift` imports it).

**4. `g mailer`: names and refusals** (`GenerateMailer.swift`).

Command: `commandName: "mailer"`, abstract `Generate a mailer, its views
and its test.`; the discussion says the text part is `<action>.text.txt`,
and that `app/views/layouts/mailer.html` is created when missing and
otherwise kept, `--force` included (as `g auth --help` says of
`Current.swift`).

`parsed()` refuses, as `ValidationError` (exit 64, usage printed, nothing
written):

- a bad mailer name (`suffixedType`'s errors);
- no action: `name at least one action, such as welcome`;
- an action that is not a lower-case-first ASCII identifier or is a Swift
  keyword (`FieldSpec.keywords`): `'<action>' is not an action name: use a
  lower-case Swift identifier` (the `g controller` rule and wording; unlike
  `g controller`, `create`/`update`/`destroy` are ordinary mail actions);
- two actions with one method name after `FieldSpec.camelCased`
  (`magic_link` and `magicLink`): name both as typed;
- two planned views whose type names are equal **ignoring case**: for each
  action the types are `<Mailer><Action>` and `<Mailer><Action>Text`
  (`Action` = `upperFirst(camelCased(action))`), so `magicLink` with
  `magiclink`, or `digest` with `digestText`, collide. Name both actions and
  the shared type. Probed: the build plugin refuses such a pair with "two
  views may not name one type, and names must also differ ignoring case";
  the generator refuses first so it never writes an app that cannot build.

Per action: method `camelCased(action)` (`magicLink`), view stem
`underscore(method)` (`magic_link`), subject `humanize(method)` (`Magic
link`).

**5. `g mailer`: files** (`MailerEmitter.swift`), in this order:

1. `app/mailers/SubscriberMailer.swift` (**probed**; a method named
   `baseURL` or `to` compiles beside the property and the label):

   ```swift
   import CumulusCore
   import CumulusMail

   /// <the mails this mailer builds; Rails analogue
   /// `app/mailers/subscriber_mailer.rb`; how one is sent, using only
   /// spellings in `Sources/CumulusMail/Mail.swift`'s doc comment
   /// (`deliverNow(on: req.mail)`, `deliverLater(on: req.queue)`)>
   struct SubscriberMailer: Sendable {
       /// `app.cumulus.baseURL`, for absolute links. Rails:
       /// `default_url_options`.
       var baseURL: BaseURL

       /// Rails analogue: `confirmation`.
       func confirmation(to: EmailAddress) -> Mail {
           Mail(
               to: to,
               subject: "Confirmation",
               html: SubscriberMailerConfirmation(),
               text: SubscriberMailerConfirmationText())
       }

       /// Rails analogue: `magic_link`.
       func magicLink(to: EmailAddress) -> Mail { … SubscriberMailerMagicLink / …Text … }
   }
   ```

   One argument per line in `Mail(` always (`SwiftLayout.callPerLine`): the
   app's `.swift-format` respects existing line breaks, and a fixed layout
   needs no width arithmetic.

2. Per action, `app/views/subscriber_mailer/<stem>.html` then
   `<stem>.text.txt` (**probed**, both with the `@template()` line):

   ```
   @template()
   @layout(Layouts.Mailer())
   <h1>SubscriberMailer#magicLink</h1>
   <p>Find me in app/views/subscriber_mailer/magic_link.html</p>
   ```

   ```
   @template()
   SubscriberMailer#magicLink

   Find me in app/views/subscriber_mailer/magic_link.text.txt
   ```

3. `app/views/layouts/mailer.html`, as `GeneratedFile(…, createIfMissing:
   true)` (**probed** content; no `{ }` in it, so it is a plain string
   literal in the emitter):

   ```html
   @template(children: Slot)
   <!DOCTYPE html>
   <html>
     <head>
       <meta http-equiv="Content-Type" content="text/html; charset=utf-8">
       <meta name="viewport" content="width=device-width, initial-scale=1.0">
     </head>
     <body style="margin: 0; padding: 0; background-color: #f4f4f5;">
       <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
         <tr>
           <td align="center" style="padding: 24px 16px;">
             <table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width: 600px; width: 100%;">
               <tr>
                 <td style="background-color: #ffffff; border-radius: 8px; padding: 32px; border: 1px solid #e4e4e7;">
                   @children
                 </td>
               </tr>
             </table>
           </td>
         </tr>
       </table>
     </body>
   </html>
   ```

   The body is `@children`, not `{ children }` (the latter only warns and
   renders nothing useful). The writer's existing create-if-missing rule
   gives the criterion's behaviour with no writer change: absent → `create`;
   same bytes → `identical`; other bytes → `skip` under every policy,
   `--force` included, and never a conflict.

4. `Tests/AppTests/SubscriberMailerTests.swift` (**probed**; passes with no
   MongoDB reachable):

   ```swift
   import CumulusCore
   import CumulusMail
   import Testing

   @testable import App

   /// <builds each mail and checks who it is for and its subject; no
   /// database; Rails analogue `test/mailers/subscriber_mailer_test.rb`>
   @Suite("SubscriberMailer")
   struct SubscriberMailerTests {
       @Test("confirmation is addressed and has its subject")
       func confirmation() throws {
           let mailer = SubscriberMailer(baseURL: try BaseURL("http://localhost:8080"))
           let mail = mailer.confirmation(to: EmailAddress("reader@example.com"))
           #expect(mail.to == EmailAddress("reader@example.com"))
           #expect(mail.subject == "Confirmation")
       }
       // one per action; the function is named for the method
   }
   ```

   `Mail.init` renders both parts when the mail is built, so each test also
   runs both templates and the layout.

`steps` is empty: the report is the status lines only.

**6. Unit tests and goldens** (Test Strategy lists the cases). Bless the two
golden sets with
`CUMULUS_UPDATE_GOLDENS=1 swift test --filter "GenerateJobCommandTests|GenerateMailerCommandTests"`
(the variable is read by every golden suite in the repo, so the filter is
mandatory), then `git status --short Tests/` must show only the two new
directories under `Goldens/` plus the new test files. Read every golden
file: goldens are the review surface. The golden `.swift` files are linted
by `bin/check` (`swift format lint --recursive Sources Tests Plugins`).

**7. Nested build** (`GeneratedJobAndMailerBuildTests.swift`), then run it:
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_303 CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

**8. Wire and document.** `CLI.swift`, the `GenerateAuthCommandTests` pin,
`SKILL.md`, tick the ledger box.

**9. Gate.** `swift format` the changed files (do not hand-align), then
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_303 bin/check`
and the step 7 command. State both results in the PR body, with the
discrepancy table, the three interpretations, and that Linux was not run
(or the container result if it was; see Risks).

## Test Strategy

Swift Testing throughout; `@testable import cumulus_cli`; helpers from
`GeneratorTestSupport` (`withApp`, `runCommand`, `snapshot`, `expectGolden`,
`run`, `generatedDatabaseURL`, `dropDatabase`). No mocked driver anywhere:
the only database use is the generated app's own tests in the nested build.

**`GenerateJobCommandTests` — `@Suite("cumulus g job")`**

- `parsesTheCommand`: `["g", "job", "SendNewsletter", "newsletter:references"]`
  and `["generate", "job", …, "--directory", "app", "--force"]` parse as
  `GenerateJob` with the fields, directory and policy; `--skip` gives
  `.skip`; `--skip --force` is a usage error.
- `suffixIsOptional` (arguments: `SendNewsletter`, `SendNewsletterJob`,
  `send_newsletter`, `send_newsletter_job`): `GenerateJob.files` is equal
  for all four (paths and bytes).
- `writesTheSampleJob`: runs the command into `withApp`, compares the bytes
  on disk with `files`, and `expectGolden("job-send-newsletter", …)` with
  the report built from `.create` outcomes and `GenerateJob.steps` (the
  `writesTheSampleModel` pattern). Golden arguments: `SendNewsletter
  newsletter:references subject 'send_at:datetime?' urgent:bool`, so the
  golden shows all three imports, an optional and the wrapped initializer.
- `noFields`: `g job Cleanup` gives a struct with only `perform`, imports
  only `CumulusQueue`, and the test calls `CleanupJob()`.
- `importsFollowTheFields` (parameterised): `count:int` → no `Foundation`,
  no `CumulusData`; `at:datetime` → `Foundation`; `post:references` →
  `CumulusData`.
- `printsTheRegistrationStep`: `steps` has exactly one element; it contains
  `app/config/configure.swift`, `` `app.cumulus.queue.jobs` ``, `import
  CumulusQueue` and ends with the indented `GenerateJob.jobsLine` text.
- `unknownTypeIsRefusedNamingTheField` (arguments: `newsletterID:ObjectID`,
  `status:Post.Status`, `at:date`, `x:uuid`): `parseAsRoot` throws with
  `exitCode == .validationFailure`; the message contains the spec and every
  `FieldType.accepted` entry; for `ObjectID` it contains `:references` and
  not `enums are written by hand`. Then the same through `runCommand` in
  `withApp`: `snapshot` before == after (**writes nothing**).
- `modifiersAreRefused` (arguments: `slug:string:unique`, `n:int:index`,
  `a:int:nope`, `a:b:c:d`): validation failure naming the spec.
- `jobFieldsMayUseModelOnlyNames`: `id`, `created_at`, `urgent:bool?` parse
  under `.job` and appear as `var id: String`, `var createdAt: String`,
  `var urgent: Bool?`; the same three still throw through `g model` (the
  default owner is unchanged).
- `bareSuffixIsRefused` (arguments: `Job`, `job`): validation failure;
  message contains `names no job`.
- `refusesToOverwrite`: run once, edit `app/jobs/SendNewsletterJob.swift`
  and the test file, run again: throws with `exitCode == .failure`, the
  message names **both** paths, snapshot unchanged. With `--skip` both are
  kept (`skip` lines); with `--force` both are overwritten. A re-run over
  unchanged files succeeds with all `identical` (so this test must edit the
  files first; that is the shared writer's documented behaviour).
- `refusesANonApplication`: as the model suite's.
- `lineLength`: a 60-character job name with every field type: no generated
  line over `SwiftLayout.lineLength`.
- `everyEmittedTypeIsReserved`: every capitalised type the job file spells
  (the regex and comment-line rule of
  `GeneratorNamesTests.everyEmittedTypeIsReserved`, copied locally; do not
  edit that file) is the job's own type or in `GeneratorNames.reservedTypes`;
  `spelled.contains("JobContext")` as the positive control.

**`GenerateMailerCommandTests` — `@Suite("cumulus g mailer")`**

- `parsesTheCommand`, `suffixIsOptional` (`Subscriber`, `SubscriberMailer`,
  `subscriber`, `subscriber_mailer`), `bareSuffixIsRefused`,
  `refusesANonApplication`: as above.
- `fileList`: for `Subscriber confirmation magicLink` the paths are exactly,
  in order: the mailer, `confirmation.html`, `confirmation.text.txt`,
  `magic_link.html`, `magic_link.text.txt`, `app/views/layouts/mailer.html`,
  the test. No path ends in a bare `.txt` without `.text` before it, and
  there is no `layouts/mailer.txt` (rows 1 and 2 of the discrepancy table).
- `writesTheSampleMailer`: golden `mailer-subscriber`; `stdout.txt` has
  seven `create` lines and no "Next steps".
- `viewTypesMatchTheCompiler`: for every planned view,
  `TemplateTypeName.derive(fromViewPath:)` (CumulusTemplates, the real
  rule) of the path under `app/views/` gives the type the mailer file
  spells for that part, for actions `confirmation`, `magicLink`,
  `magic_link`, `sendHTML`, `step2`; and the layout derives
  `Layouts.Mailer`. This is the agreement pin between the CLI's copy of the
  naming rule and the framework's.
- `snakeAndCamelActionsAgree`: `magic_link` and `magicLink` plan the same
  files.
- `noActionIsAUsageError`: `["g", "mailer", "Subscriber"]` → validation
  failure whose full message contains `USAGE:` and `at least one action`.
- `badActionIsRefusedNamingIt` (arguments: `Magic`, `magic-link`, `1st`,
  `class`, `_x`): validation failure; the message contains the action in
  quotes; nothing written (snapshot).
- `duplicateAndCollidingActionsAreRefused` (argument pairs: `welcome
  welcome`; `magic_link magicLink`; `magicLink magiclink`; `digest
  digestText`): validation failure naming both actions.
- `namespaceIsRefused` (`Admin::Subscriber`, `admin/subscriber`).
- `layoutIsCreatedOnceThenKept`, in one `withApp`: (a) first run: the
  layout outcome is `.create`; (b) a second mailer (`g mailer Digest
  weekly`): the layout outcome is `.identical`, exit 0, no flag needed;
  (c) edit the layout, run a third mailer with no flag: outcome `.skip`,
  the edited bytes kept, the run succeeds; (d) the same with `--force`:
  still `.skip` and still the edited bytes. Reading outcomes needs the
  command's work in a returning method (`report()` or `outcomes()` that
  `run()` prints), since `runCommand` does not capture stdout; plan
  `run()` as `print(try report(), terminator: "")`.
- `refusesToOverwrite`: edit the mailer and one view, re-run: failure
  naming both; `--skip` keeps, `--force` overwrites them (and not the
  layout).
- `lineLength` and `everyEmittedTypeIsReserved` (positive control
  `EmailAddress`; own types: the mailer and its view types).

**Help and placeholder** (in `GenerateJobCommandTests`, to stay out of
`GenerateAuthCommandTests`): `generateHelpListsBoth`: `CumulusCLI.helpMessage(for:
Generate.self, columns: 1000)` contains `GenerateJob.configuration.abstract`
and `GenerateMailer.configuration.abstract`. Do not assert on the bare
words `job` / `mailer`: `Generate`'s own abstract already contains "jobs,
mailers", so that check passes on master. Plus `migrationStillReachesPending`.

**`GeneratedJobAndMailerBuildTests` — the generator-builds-output tests**

Both `@Test`s are `.enabled(if: CUMULUS_GENERATOR_BUILD == "1")`,
`.timeLimit(.minutes(30))`, and share **one** nested app through a `static
let` holding a `Task` (generate, lint, build once; a second cold build would
add about three minutes for nothing). The task:

1. `AppGenerator` into a temp dir with a relative path dependency on the
   repo root (the scaffold nested build's four lines).
2. `runCommand`: `g job SendNewsletter newsletter:references subject body:text
   count:int ratio:double urgent:bool 'send_at:datetime?' 'flag:bool?' id`,
   `g job Cleanup`, `g mailer Subscriber confirmation magicLink`,
   `g mailer Digest weekly` (each with `--directory`).
3. Apply the printed step from the command's own strings: in
   `app/config/configure.swift` replace `import Vapor\n` with `import
   CumulusQueue\nimport Vapor\n` (`#require` it; the import must land in
   sorted position or step 4's `OrderedImports` lint fails) and insert
   `    app.cumulus.queue.jobs = [SendNewsletterJob.self, CleanupJob.self]`
   before the anchor `    try app.cumulus.routes(Routes.self)\n`
   (`#require` the anchor). Build the inserted line from
   `GenerateJob.jobsLine` so the test and the printed text cannot drift.
4. `swift format lint --strict --configuration <app>/.swift-format
   --recursive app Tests` → status 0.
5. `swift build --build-tests --package-path <app>` → status 0.
6. `swift test --skip-build --package-path <app> --filter
   "SubscriberMailerTests|DigestMailerTests"` → status 0. No database.
7. When `TestDatabase.isReachable()`: `swift test --skip-build` (whole app)
   with `CUMULUS_TEST_MONGO_URL` = `generatedDatabaseURL(named:
   "cumulus_generated_303")`; drop that database afterwards on every path.

- `generatedMailerBuilds` asserts 4, 5, 6 and `Suite "SubscriberMailer"
  passed`, `Suite "DigestMailer" passed`.
- `generatedJobBuilds` asserts 4, 5 and, when the database is reachable, 7
  with `Suite "SendNewsletterJob" passed`, `Suite "CleanupJob" passed` and
  `Suite "App" passed` (the stock tests still pass with the queue
  installed; probed).

Strip ANSI codes before matching build output (macOS colours it through a
pipe).

**Existing tests and goldens.** No existing golden changes. One existing
pin changes (`GenerateAuthCommandTests.parsesTheCommand`, `g job` →
`g migration`), for the reason given in Files to Touch.
`GeneratorNamesTests.everyTemplateTypeIsReserved` and
`everyEmittedTypeIsReserved` only subtract `reservedTypes`, so growing the
set cannot fail them. `FieldSpecTests` is untouched and must stay green.

## Non-Goals

- **No change to `cumulus new`'s template**: no mailer layout there, no
  `app.cumulus.queue.jobs` line or `import CumulusQueue` in
  `configure.swift`, no README text. (#324 owns those files right now, and
  ADR 0042 decision 10 puts the layout in the generator.)
- **No editing of the app's `configure.swift` by the generator**, and no
  scanning of it to decide whether to print the step (the scaffold's
  comment-aware scan exists for a step that would otherwise be wrong; this
  step's text is true in both cases).
- No `db prepare` step after `g job`: the entrypoint runs it on deploy, and
  an unindexed `cumulus_jobs` in development is only slower.
- No `layouts/mailer.txt`, no bare `<action>.txt`.
- No namespaced mailers or jobs, no `--queue`, `--parent`, `--recurring`
  flags; no recurring-schedule scaffolding, mailer preview generator or
  `g migration` (the issue's out-of-scope list).
- No mailer props, branding type, footer or button components, or
  `Mail?`-returning actions in the generated output: those are the port's
  edits.
- No delivery in the generated mailer test (`recording()`, `Outbox`,
  `linkPaths`), and no `reset()` in the generated job test.
- No new job field types (`Mail`, enums, arrays): a field outside ADR 0033's
  set is written by hand.
- No refactor of `GeneratorNames` into per-generator types, no move of the
  `SwiftLayout` helpers, no edits to `GeneratorNamesTests`,
  `GenerateScaffoldCommandTests`, `NewCommandTests` or
  `GeneratorTestSupport`. If a shared helper would be convenient, copy the
  few lines into the new test file.
- No edit to ADR 0040 or 0042 (accepted records are not edited); the sample
  mismatch goes in the PR body.
- No framework target changes. If the build seems to need one, stop: that is
  a gap to file, not something to add here.

## Risks

- **Parallel session (#324).** It edits `AppTemplate/app/Entrypoint.swift`,
  `AppTemplate/app/config/configure.swift` and CLI tests. This plan touches
  none of the template, and one line of one existing test file. The nested
  build reads `configure.swift` only through the anchor
  `    try app.cumulus.routes(Routes.self)\n` and `import Vapor\n`; if #324
  moves or rewrites the first the `#require` fails loudly, and the scaffold nested build fails
  with it. Rebase before the gate and again before opening the PR.
- **The generated job test depends on the printed step.** That is intended
  (interpretation 3), but a reviewer reading "its generated tests pass in a
  fresh app" literally may object. The alternative, a test that sets
  `app.cumulus.queue.jobs` itself, would pass while the app never runs the
  job. Say so in the PR body.
- **Shared test database in generated apps.** `performEnqueued()` drains
  every claimable job in the collection, so one generated job suite can run
  another suite's job. With empty `perform`s this is harmless (probed over
  twelve runs with two suites), and `enqueued(X.self).isEmpty` holds either
  way. Once a developer writes a `perform` that throws, another suite's
  drain can surface it; that is ADR 0047's documented behaviour, not
  something to engineer around here.
- **Growing `reservedTypes`** makes `g model Job`, `g model Mail`,
  `g scaffold EmailAddress`, `g scaffold JobContext` usage errors. `Job` is
  a plausible model name. It is refused for the reason the set exists: in
  an app that has a generated job, a `Job` model turns `struct XJob: Job`
  into a conformance to the model. Call it out in the PR body.
- **Line length.** One argument per line keeps the mailer file inside 110
  columns for ordinary names, but a single unbreakable token (`html:` plus a
  mailer and action name past about 90 characters together) cannot be
  wrapped, and the app's `lint --strict` would flag it. The `lineLength`
  tests pin long-but-plausible names only; do not add name-length refusals.
- **Linux.** Not probed. The output is plain structs and static files, the
  CLI tests run on Linux, and paths are lower-case by construction, so the
  exposure is small; the one toolchain-sensitive point (`app.cumulus.queue`
  in a file that does not import CumulusQueue) is avoided by printing the
  import. If a container is at hand, the recipe in
  `.claude/agent-memory/issue-planner/project_scaffold_generator_facts.md`
  ("Probe recipe and timings") builds a generated app on `swift:6.2-noble`
  in about three minutes; otherwise the PR body says Linux was not run.
- **Nested build cost.** One more cold app build (156 s here) on the gated
  command, running beside the scaffold's. Both tests share it; do not split
  them into two apps.
- **Update mode blesses everything.** `CUMULUS_UPDATE_GOLDENS=1` without the
  filter rewrites every golden set in the repo, templates included. Use the
  filter and check `git status`.
- **Doc comments in generated files are API claims.** Each spelling in them
  (`req.queue.enqueue`, `deliverNow(on: req.mail)`, `app.cumulus.baseURL`)
  must be grepped in `Sources/` before it is emitted; the nested build
  compiles code, not comments.

## Complexity Assessment

**medium** — the label is right. Two emitters and two commands on a writer,
golden harness and nested-build pattern that already exist, with every
output shape probed in a real generated app; no framework change, no ADR,
no template change. It is not low: there are about thirty test cases, two
golden sets, a shared-build test design, two small edits to shared parsing
code (`FieldSpec`, `GeneratorNames`), and five places where the issue text
must be overridden by the ADRs.
