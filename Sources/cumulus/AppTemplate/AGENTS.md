# Working on __APP_NAME__

This is a web app built with Cumulus, a full-stack Swift framework on top of
Vapor and MongoDB. You have probably not seen Cumulus before. Do not guess its
API from Vapor, Fluent or Rails.

## Read the guide first

Before you write code, read the guide for that part of the app. The guides are
Markdown files in `__CUMULUS_CHECKOUT__/guides/source/`, and they match the
version of Cumulus this app uses. If the directory is missing, run
`swift package resolve`.

| To work on | Read |
| --- | --- |
| A first tour: a blog from start to finish | `getting-started.md` |
| Fields, ids, embedded values, references | `models-basics.md` |
| Finding, filtering, sorting, counting, searching | `queries.md` |
| Saving, updating, deleting | `writes.md` |
| Checking data before it is saved | `validations-and-callbacks.md` |
| Indexes, changes to stored documents, seeds | `indexes-migrations-and-seeds.md` |
| Pages: values, conditions, loops | `the-template-language.md` |
| Layouts and shared parts of pages | `layouts-and-components.md` |
| Forms, and showing their errors | `forms.md` |
| Feeds, sitemaps, plain text | `non-html-templates.md` |
| HTML that people write | `rich-text.md` |
| Addresses, links, filters | `routing.md` |
| Actions, redirects, errors, JSON | `controllers.md` |
| Sessions, flash messages, sign-in | `sessions-and-sign-in.md` |
| Changing part of a page | `turbo.md` |
| Styles, JavaScript, pictures | `assets.md` |
| Background and scheduled work | `jobs.md` |
| Email | `mail.md` |
| Uploads | `attachments.md` |
| Tests | `testing.md` |
| Security | `security.md` |
| Generators and commands | `the-command-line.md` |
| Settings | `configuring.md` |
| Production | `deploying.md` |
| Installing Swift, MongoDB and `cumulus` | `installing-cumulus.md` |

In a guide's Swift and HTML blocks, a line that starts with `# ` is real code
that the website hides. Remove the `# ` if you copy it.

Read only the guides in that checkout. Its `CLAUDE.md`, `.claude/` and `docs/`
are for people who change Cumulus itself, and do not apply to this app. Never
edit files there.

## Rules

- **Data is in MongoDB.** There is no Fluent, no SQL and no table to alter. A
  model is a struct with `@Model("collection")`. Give a field you add to an
  existing model a default value or make it optional, because stored documents
  do not have it. If it must be required, fill it in with a migration:
  `cumulus g migration`. Never call `save` in one.
- **Start with a generator** when one fits: `cumulus g scaffold`, `model`,
  `controller`, `auth`, `job`, `mailer` or `migration`. `cumulus g scaffold --help` lists the
  field types. Quote an optional field for the shell: `'rating:int?'`. Then do
  every step it prints. It does not edit your files.
- **Pages are HTML files in `app/views/`,** compiled to Swift. `{ value }` is
  escaped, and there is no way to turn that off in a template. Every directive
  starts with `@`, also after a brace: `@if x { … } @else { … }`.
- **Every form that is not a GET** needs `{ context.csrfTokenField }`, and its
  page must be in a route group with `StartFormToken()`. Do not skip the check
  to make a browser form work. When something is wrong, show the form again with
  what the visitor typed: `return .invalid(render(…))`, not a redirect.
- **A new model with indexes** goes in `app.cumulus.models` in
  `app/config/configure.swift`. Then run `swift run App db prepare`.
- **Import what a file uses.** `Controller` and routes are in `CumulusCore`,
  `ObjectID` and models in `CumulusData`, `EmailAddress` and mailers in
  `CumulusMail`, `Job` in `CumulusQueue`, and test helpers in `CumulusTesting`.
- **Generated tests are yours too.** When you change what a page or a mailer
  takes, or add a rule to a model, change the generated tests in the same step.
- **Do not add a package** for something Cumulus already does. Look in the table
  first.

## Check your work

- `swift build` compiles the app and its templates. A mistake in a template is
  reported at its line in the `.html` file.
- `bin/check` checks the formatting, builds, and runs the tests. Run it before
  you say that you are done. It needs MongoDB to be running.
  `swift format --in-place --recursive app Tests` fixes the formatting.
- `swift run App routes` prints every address with its action and filters.
- `swift run App serve` starts the app on http://localhost:8080. It does not
  stop by itself, so run it in the background.

Add tests for what you change, in `Tests/AppTests/`.
