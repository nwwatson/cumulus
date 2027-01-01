# The command line

This guide describes the `cumulus` command, which makes apps, writes code and
runs your app while you work on it, and the commands of the app itself.

After reading this guide, you will know:

- what each `cumulus` command does
- how to describe the fields of a model to a generator
- what a generator does when a file is already there
- which commands work on a server, where there is no `cumulus`
- how to add a command of your own

## Before you start

You need the `cumulus` command and a Cumulus app. [Installing
Cumulus](installing-cumulus.md#install-the-cumulus-command) shows how to get the
first, and [Getting Started](getting-started.md) builds the second. MongoDB has
to be running for the commands that start your app or use its database.

Run the commands in the directory of the app. `--help` after any of them prints
what it takes:

```bash
cumulus g scaffold --help
```

## Find a command

- `cumulus new blog` makes a new app in the directory `blog`.
- `cumulus dev` runs the app, and builds it again when you save a file.
- `cumulus g …` writes code: a model, pages, sign-in, a job or an email.
- `cumulus routes` lists the addresses of the app.
- `cumulus db prepare` runs your migrations and creates the indexes that your
  models declare.
- `cumulus db seed` fills the database with example data.

`cumulus g` is short for `cumulus generate`.

> **Coming from Rails:** there is no console, no `test` command and no
> `db:migrate`. Tests run with `swift test`. MongoDB needs no migration to add a
> field, and [Indexes, migrations and seeds](indexes-migrations-and-seeds.md)
> shows how to change documents that are already stored.

## Make an app

```bash
cumulus new blog
cd blog
bin/setup
```

`cumulus new` writes the files and nothing else. `bin/setup` checks that Swift,
MongoDB and Tailwind are there, builds the app, runs its tests, creates the
indexes and writes the example data. Run it again on each computer where someone
starts to work on the app.

The app also has an `AGENTS.md`, which tells a coding agent to read these guides
before it writes code. Add your own rules for agents there. `CLAUDE.md` makes
Claude Code read the same file.

`--path` is for people who work on Cumulus itself. It makes an app that uses
your own copy of Cumulus instead of the published one:
`cumulus new blog --path ../cumulus`.

## Run the app while you work

```bash
cumulus dev
```

It builds the app, starts it on [localhost:8080](http://localhost:8080) and
waits. When you save a file, it builds again and starts the new version:

```text
building App…
built in 84.2s
rebuilt in 4.1s
build failed after 2.3s — still serving the previous build
```

After an error, the last version that worked keeps running. Fix the file and
save it. If the very first build fails, there is nothing to run yet.

`cumulus dev` also starts Tailwind when `app/assets/tailwind/application.css` is
there, so the styles follow your changes. Stop it with Control-C.

If another program already uses port 8080, the app cannot start, and
`cumulus dev` says so. That program is often a second `cumulus dev` or the app's
own containers. Stop it, then run `cumulus dev` again.

> **Note:** every build makes the whole app again from the files that changed.
> The browser does not reload by itself. Reload the page to see the new version.

## Write code with a generator

A generator writes the first version of some files. After that, the files are
yours to change. There are six:

- `cumulus g model Tag name` writes a model.
- `cumulus g scaffold Post title body:text` writes a model, a controller with
  seven actions, its routes, its pages and tests.
- `cumulus g controller Reports index weekly` writes a controller with pages that
  only show something, its routes and tests.
- `cumulus g auth` writes users, sign-in and a small admin page.
- `cumulus g job SendNewsletter subject` writes a job that runs in the
  background, and its test.
- `cumulus g migration AddSlugs` writes a change to the documents you have stored.
- `cumulus g mailer Subscriber welcome` writes an email, as HTML and as text, and
  its test.

A model has a name in the singular, `Post`. A controller has one in the plural,
`Reports`.

### Do the steps it prints

A generator never changes a file that you wrote. It prints what is left to do:

```text
$ cumulus g model Tag name:string:unique
create  app/models/Tag.swift

Next steps:

1. In app/config/configure.swift, add Tag.self to `app.cumulus.models`.

2. Create the indexes: cumulus db prepare
```

Until you do these steps, the new pages have no address and the new model has no
indexes.

> **Coming from Rails:** Rails adds the line to `config/routes.rb` for you.
> There is also no `bin/rails destroy`. To undo a generator, delete the files on
> its list. With Git, commit before you run one.

### Describe the fields

Give each field as `name:type`. Without a type, it is a `string`:

```bash
cumulus g scaffold Post title body:text author:references 'published_at:datetime?'
```

There are seven types:

- `string` is a `String`. A form has one line for it.
- `text` is a `String` too, with several lines in a form.
- `int` is an `Int`, and `double` is a `Double`.
- `bool` is a `Bool`, with a checkbox in a form.
- `datetime` is a `Date`, with a day and a time.
- `references` is an `ObjectID`, the id of another document. The form has a line
  for the id, which you will want to replace with something better.

You can add to a type:

- `?` after the type makes the field optional. Put quotes around it, because the
  shell reads `?` as something else.
- `:unique` or `:index` at the end adds an index, as in `slug:string:unique`.
  `unique` also adds a rule, so a visitor sees a message when the value is
  taken.

The names become Swift names: `published_at` is `publishedAt`, and
`author:references` is `authorID`.

For anything else, such as an enum or a list, write the field in the model
yourself. The generator refuses a type it does not know and lists the ones it
does.

### Put the pages in a part of the site

`--namespace` puts the controller, the addresses and the pages under a word of
your choice. This makes `/admin/posts`:

```bash
cumulus g scaffold Post title body:text --namespace admin
```

For `cumulus g controller`, write it in the name: `Admin::Reports`.

### Run a generator again

If a file exists with other contents, the generator stops and writes nothing:

```text
Error: these files already exist with different contents (pass --skip to keep
them or --force to overwrite): app/models/Tag.swift
```

- `--skip` keeps the files you have and writes only the ones that are missing.
- `--force` replaces them.

> **Warning:** `--force` also replaces the changes you made by hand. Commit
> them first, and compare afterwards.

## Look at the routes

```bash
cumulus routes
```

It prints the method, the address, the action and the filters of each route.
[Routing](routing.md#see-every-route) explains the output. Look here when a page
is a 404, or to check that a page is behind sign-in.

## Prepare the database

`cumulus db prepare` runs the migrations that this database has not had, and then
creates the indexes that your models declare and the database does not have. Run
it after you add either. It never removes or changes an index, unless you ask for
that with `--prune` or `--force`. `--check` only prints what it would do.

`cumulus db migrate` runs only the migrations. You need it when one is slow, to
run it before you deploy.

`cumulus db seed` runs the function in `app/config/seeds.swift`. It refuses to do
so in production.

[Indexes, migrations and seeds](indexes-migrations-and-seeds.md) explains them,
and what to do when an index cannot be created.

## Run commands without `cumulus`

The `cumulus db` commands and `cumulus routes` build your app and then ask it to
do the work. The app is a program with commands of its own:

- `App serve` starts the server.
- `App routes` lists the addresses.
- `App db prepare` runs the migrations and creates the indexes.
- `App db migrate` runs only the migrations.
- `App db seed` writes the example data.
- `App assets build` prepares the styles, scripts and pictures for production.

On your computer, put `swift run` in front. On a server, there is only the
finished program, called `./App`. [Deploying](deploying.md) shows how it gets
there:

```bash
swift run App routes
```

All of them take `--env`, which chooses the environment. This prepares the
database that the tests use:

```bash
swift run App db prepare --env testing
```

## Add a command of your own

Some work is started by hand, and from no page: to import old posts, or to send
a report. Make it a command of the app. It then has the same models, database
and settings as your pages:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
# @Model("posts")
# struct Post {
#     enum Status: String, Codable, Sendable {
#         case draft, published
#     }
#
#     var id: ObjectID
#     var title: String
#     var status: Status
#     var createdAt: Date
# }
```

```swift app/commands/CountPostsCommand.swift
import CumulusCore
import CumulusData
import Vapor

struct CountPostsCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Flag(name: "drafts", help: "Count the drafts instead of the published posts.")
        var drafts: Bool
    }

    let help = "Print how many posts there are."

    func run(using context: CommandContext, signature: Signature) async throws {
        let status: Post.Status = signature.drafts ? .draft : .published
        guard let db = context.application.cumulus.database.current else { return }
        let count = try await Post.where(\.status == status).count(on: db)
        context.console.print("\(count) posts")
    }
}
```

`Signature` lists what the command takes. `@Flag` is on or off, `@Option` has a
value, as in `--limit 10`, and `@Argument` is a word without dashes.

Give it a name in `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
    app.asyncCommands.use(CountPostsCommand(), as: "count-posts")
# }
```

Then run it:

```bash
swift run App count-posts --drafts
```

The command is part of Vapor, and so are `AsyncCommand` and `CommandSignature`.

> **Coming from Rails:** this takes the place of a Rake task. There is no
> `bin/rails runner` for a line of code: write a command, or a test.

## Check your work

`bin/check` is a script in your app. It checks the formatting, builds everything
and runs the tests:

```bash
bin/check
```

If only the formatting is wrong, this repairs it:

```bash
swift format --in-place --recursive app Tests
```

## What's next

- [Installing Cumulus](installing-cumulus.md#update-cumulus) shows how to update
  the command and your app.
- [Indexes, migrations and seeds](indexes-migrations-and-seeds.md) explains what
  the `db` commands change.
- [Testing](testing.md) shows how to write tests and run them.
