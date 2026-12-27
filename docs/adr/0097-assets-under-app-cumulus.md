# 0097 — `app.cumulus.assets`: the asset pipeline joins the `app.cumulus` namespace

**Status:** accepted · 2026-12-26 · extends 0011 (the `app.assets`
spelling only)

Issue #156, a follow-up from #116. It serves M6: the guides would
otherwise repeat the old name, or have to teach the exception.

## The need

ADR 0011 spells the asset pipeline's entry point `app.assets`. The
`app.cumulus` namespace came a day after it was accepted (#103). Every
subsystem added since hangs off that namespace: `database`, `routes`,
`secrets`, `mail`, `queue`, `streams`, `attachments` and others. Assets is
the only one configured outside it, and no recorded design reason explains
the difference.

A new app's `configure.swift` shows both spellings within a few lines, so
an app developer has to remember which subsystem is the exception.

## The app developer's code

```swift
// app/config/configure.swift
func configure(_ app: Application) async throws {
    try await app.cumulus.database.connect()
    app.cumulus.models = [Note.self]

    try app.cumulus.assets.configure(importmap: importmap)
    app.middleware.use(
        FileMiddleware(
            publicDirectory: app.directory.workingDirectory + "public/",
            cachePolicy: .noCache))

    try app.cumulus.routes(Routes.self)
}
```

An app without JavaScript calls `app.cumulus.assets.configure()`.

Rails analogue: `config.assets`, which hangs off the one
`Rails.application.config` that every other framework setting uses.

Where Swift differs: Rails' `config` accepts any name at runtime. Here the
namespace is the struct `Application.Cumulus`, and each subsystem adds a
typed property to it in an extension, so a wrong name does not compile.

## Decision

1. **The asset pipeline's entry point is `app.cumulus.assets`.** Its type is
   `Application.Cumulus.Assets`. `configure()` and `configure(importmap:)`
   keep their signatures and behaviour.
2. **`app.assets` is removed, with no deprecated alias.** Cumulus is
   pre-1.0. An app that still uses the old name gets a compile error at the
   one line to change.
3. **The rule for later subsystems:** application-level Cumulus
   configuration goes under `app.cumulus`, never directly on `Application`.

Everything else in ADR 0011 and ADR 0018 stands. Their text keeps the old
spelling, because accepted ADRs are not edited.

## Rejected

- **Keep `app.assets` and record the exception.** It is shorter and needs
  no code change, but every guide that shows `configure.swift` would have
  to explain it.
- **Both names, one deprecated.** Warnings are errors in this package, and
  two spellings of one call is the confusion this record removes.

## Consequences

- prose-swift builds against the cumulus checkout beside it, so its
  one-line change in `app/config/configure.swift` merges together with this
  one.
- An app made earlier by `cumulus new` changes the same line when it
  updates Cumulus.
