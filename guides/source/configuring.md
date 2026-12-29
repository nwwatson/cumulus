# Configuring Cumulus apps

This guide shows how to change the settings of an app, and how to give it other
settings on a server than on your own computer.

After reading this guide, you will know:

- where the settings of an app are
- how an app knows if it runs in development, in tests or in production
- which environment variables an app reads
- how to add a setting of your own
- what to do when an app does not start because a setting is missing

## Before you start

You need a Cumulus app. [Getting Started](getting-started.md) builds one. You
also need to know how to set an environment variable. It is a name with a value
that a program gets when it starts. In a shell, write it in front of the
command:

```bash
LOG_LEVEL=debug swift run App serve
```

## Know where settings are

A Cumulus app has two places for settings:

- **`app/config/configure.swift`** has what is the same everywhere, such as the
  list of your models. It is Swift, so a wrong name does not compile.
- **Environment variables** have what is different on each machine or must stay
  secret, such as the address of the database.

`configure` runs once, when the app starts, for every command and in every test.
A change to a setting needs a new start.

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
# @Model("posts")
# struct Post {
#     var id: ObjectID
#     var title: String
#     var createdAt: Date
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
# }
#
# enum Routes: RouteDefinition {
#     static var body: some RouteContent {
#         Root(PagesController.home)
#     }
# }
```

```swift app/config/importmap.swift
# import CumulusAssets
#
# let importmap: Importmap = []
```

This is the `configure` of a small app:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
func configure(_ app: Application) async throws {
    try await app.cumulus.database.connect()
    app.cumulus.models = [Post.self]
    try app.cumulus.assets.configure(importmap: importmap)
    app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
    if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
    try app.cumulus.secrets.configure()
    try app.cumulus.routes(Routes.self)
}
```

The settings of Cumulus begin with `app.cumulus`. The others belong to Vapor.
Write yours before the last line, because `routes` uses what is set above it.

> **Coming from Rails:** `configure.swift` takes the place of
> `config/application.rb`, `config/environments/` and `config/initializers/`.
> There is no `database.yml` and no file of encrypted credentials.

## Know the environments

An app runs in an environment, which is a word that says what it is used for:

- **development** is what you get when you choose nothing.
- **testing** is what `swift test` uses.
- **production** is for the app that your visitors use. The `Dockerfile` of a
  new app sets it.

Choose one with the variable `VAPOR_ENV`, or with `--env`, which wins if both
are there:

```bash
swift run App routes --env production
```

In production, Cumulus is stricter:

- The settings that are optional in development are required.
- Browsers send the app's cookies only over HTTPS.
- Styles and scripts come from the files that `App assets build` made.
- An error page never shows the cause.
- `cumulus db seed` refuses to run.
- The log has only notices, warnings and errors.

To do something in one environment only, ask for it:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# func configure(_ app: Application) async throws {
    if app.environment == .development {
        app.cumulus.mail.delivery = .file(directory: "tmp/mail")
    }
#     try app.cumulus.routes(Routes.self)
# }
```

### Add a server for trying things out

Any other word is an environment too, for example `staging`. It needs all the
settings that production needs, and its cookies need HTTPS as well. Two things
are as in development: styles and scripts come straight from your source files,
and `cumulus db seed` runs.

If you want a server that is like the real one, use `production` there, with
another database and other keys.

## Set the environment variables

These are the variables that a new app knows:

- **`MONGO_URL`** is the address of the database, with its name at the end:
  `mongodb://localhost:27017/blog_production`. In development, it is
  `blog_development` on your own computer if you do not set it.
- **`APP_URL`** is the address of your site, such as `https://example.com`,
  without a path. Links in emails start with it. In development, it is
  `http://localhost:8080`.
- **`SECRET_KEY_BASE`** signs the cookies. It needs at least 32 characters.
  Development and tests do not read it.
- **`SENDGRID_API_KEY`** and **`MAIL_FROM`** are for sending email. The app reads
  them after you turn that on, as [Mail](mail.md#send-real-emails) shows.
- **`LOG_LEVEL`** says how much the app writes to its log: `debug`, `info`,
  `notice`, `warning` or `error`.
- **`VAPOR_ENV`** is the environment.
- **`CUMULUS_TEST_MONGO_URL`** is the address of the database for tests. Tests
  never use `MONGO_URL`.

The first two are required everywhere except in development and in tests.
`SECRET_KEY_BASE` is too, as soon as `configure` has the line
`app.cumulus.secrets.configure()`. An app that stores secrets in its database
needs `ENCRYPTION_KEY` as well, as
[Security](security.md#store-a-secret-in-the-database) explains.

Make a key with:

```bash
openssl rand -hex 64
```

> **Warning:** use a different key for each server, and keep them out of your
> repository. If you change `SECRET_KEY_BASE`, everyone is signed out.

### Keep them in a file

In development, write the variables in a file called `.env`, next to
`Package.swift`:

```text
MONGO_URL=mongodb://localhost:27017/blog_development
SENDGRID_API_KEY=SG.example
```

The app reads it when it starts. A variable that is set in the shell wins over
the file. Git ignores `.env`, so it stays on your computer. `.env.example` is in
the repository, and lists what the others in your team have to set. Add a line
there when you add a variable, without its value.

> **Note:** `LOG_LEVEL` and `VAPOR_ENV` do not work in this file, because the app
> needs them before it reads the file. Set them in the shell.

Docker Compose reads the same file, but only to fill in the places in
`compose.yaml` that ask for it, such as `${SECRET_KEY_BASE}`. The file itself is
not copied into the container.

## Add a setting of your own

Say a page shows ten posts, and you want to change that number without a new
build. Read the variables in one place, when the app starts, and give them
types:

```swift app/config/BlogSettings.swift
import CumulusCore
import Vapor

struct BlogSettings: Sendable {
    var postsPerPage = 10
    var analyticsKey: String?
}

extension BlogSettings {
    static func fromEnvironment() throws -> BlogSettings {
        var settings = BlogSettings()
        if let text = Environment.get("POSTS_PER_PAGE") {
            guard let number = Int(text), number > 0 else {
                throw WrongSetting(name: "POSTS_PER_PAGE", problem: "must be a number above 0")
            }
            settings.postsPerPage = number
        }
        settings.analyticsKey = Environment.get("ANALYTICS_KEY")
        return settings
    }
}

struct WrongSetting: Error, CustomStringConvertible {
    var name: String
    var problem: String
    var description: String { "\(name) \(problem)" }
}
```

An app that stops at once with a clear message is better than one that fails
later, on a page that somebody opens.

Keep the settings in the app's `storage`, which is a place in Vapor for values
of your own:

```swift app/config/BlogSettings+Application.swift
import Vapor

private struct BlogSettingsKey: StorageKey {
    typealias Value = BlogSettings
}

extension Application {
    var blog: BlogSettings {
        get { storage[BlogSettingsKey.self] ?? BlogSettings() }
        set { storage[BlogSettingsKey.self] = newValue }
    }
}
```

Fill them in `configure`:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
    app.blog = try BlogSettings.fromEnvironment()
#     try app.cumulus.routes(Routes.self)
# }
```

An action reads them from the request:

```swift app/controllers/settings_example.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func newest(_ req: Request) async throws -> [Post] {
    let count = req.application.blog.postsPerPage
    let posts = try await Post.where().sort(\.createdAt, .descending).limit(count).all(on: req.db)
#     return posts
# }
```

A test can set `app.blog.postsPerPage = 2` and needs no environment variable.

> **Coming from Rails:** this is `config.x`, with types.

## Change how much runs at once

Two settings of Cumulus depend on how busy your app is:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# func configure(_ app: Application) async throws {
    app.cumulus.database.maxConnections = 16
    try await app.cumulus.database.connect()
    app.cumulus.queue.concurrency = 20
#     try app.cumulus.routes(Routes.self)
# }
```

- `maxConnections` is how many connections to MongoDB the app opens at most. It
  is 8 if you do not set it. Set it before `connect()`. A hosted MongoDB has a
  limit of its own, and each running copy of your app counts.
- `concurrency` is how many jobs run at the same time. It is 10 if you do not
  set it. [Jobs](jobs.md#know-how-jobs-run-in-production) says more.

Leave both alone until you have measured that something waits.

## Choose the address and port

An app answers on port 8080, and only on the computer it runs on. To change
that, start it with other values:

```bash
swift run App serve --hostname 0.0.0.0 --port 3000
```

`0.0.0.0` lets other computers reach it. The `Dockerfile` of a new app does this,
because a container counts as another computer. `cumulus dev` starts it on port
8080.

If you change the port, change `APP_URL` too.

## Find out why an app does not start

An app that misses a setting stops, and the last line of its log names it:

```text
[ WARNING ] SECRET_KEY_BASE is not set; the production environment needs it to
sign cookies. Set it to a random value of at least 32 bytes, such as the output
of `openssl rand -hex 64`.
```

It names one at a time, so there may be another after you set the first. To
find them all before you deploy, start the app on your own computer with the
settings of the server and a database that you can throw away.

A variable with a wrong name says nothing. If a setting seems to have no effect,
compare its name with the one in `configure.swift`.

## What's next

- [Sessions and sign-in](sessions-and-sign-in.md#set-the-secret-key) explains what
  the secret key does.
- [Mail](mail.md#send-real-emails) sets up the sending of emails.
- [Deploying](deploying.md) puts the app on a server.
