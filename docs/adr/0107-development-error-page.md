# 0107 — In development, a 500 or a 400 shows its cause

**Status:** accepted · 2026-12-26 · amends 0039 decision 3

Issue #665.

## Pulling need (M6)

A newcomer following Getting Started makes a mistake, and the browser says
"Something went wrong". The cause is in the terminal, logged as a warning.
ADR 0039 decision 3 served the same page everywhere because no Prose need
pulled a debug page. The guides pull M6, and this is one.

## What the developer sees

```text
500 Internal Server Error
MissingAuthor: post 42 has no author

GET /posts/42
App/PostsController.swift:18

The full log entry is in the terminal running the app.
This page appears only in development. Visitors see public/500.html.
```

No app code changes: `app.cumulus.errorPages(in:)` serves it.

## Decision

- **Which errors:** a 500 and a 400. A 400 is usually a mistake in the code,
  such as a misspelt form field. Every other status keeps its page, so an app
  can still see its own `404.html` and `422.html`.
- **Where:** only when the environment is `development` **and** the build is a
  debug build. A release build never shows it, even if it is started in
  development. Testing keeps today's pages, so a test sees what a visitor
  does.
- **What:** the status, the error's type and text, the request's method and
  URL, and the file and line when the error carries them. Vapor's `Abort`
  does, as module and file name; a plain Swift error does not, and the page
  then leaves the line out.
  Everything is HTML-escaped.
- A client that ranks JSON above HTML gets the JSON body as before. The log
  entry is unchanged.

To see `public/500.html` in development, open the file.

## Rails analogue and the divergence

`ActionDispatch::DebugExceptions`. It shows a source excerpt, a backtrace and
a console. A thrown Swift error records no backtrace, so there is none to
show.

## Rejected

- **Leave it to the guide** ("look in the terminal"). Every newcomer meets
  the blank page before remembering that.
- **A full page like Rails'.** Much more work, without the part that makes it
  useful.
- **A setting to turn it on or off.** Nobody has needed one.

## Consequences

- `ErrorPagesMiddleware` in CumulusCore. No new dependency and no change to
  generated apps.
