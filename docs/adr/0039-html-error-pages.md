# 0039 — Error pages: `public/<status>.html` for browsers, JSON on request

**Status:** accepted · 2026-12-08 · extends 0010 (the `app.cumulus`
namespace), 0011 (lowercase `public/`); leaves 0032 decision 2 (the
form-token 422 page) unchanged

Issue #262. Found by the M2 demo (#219).

## Pulling need (M2)

An anonymous reader who asks Prose for a draft, an unpublished post or a stale
URL gets the right status, 404, with Vapor's default body:
`{"error":true,"reason":"Not Found"}` as `application/json`. Every public page
of Prose is HTML, so the browser shows a JSON blob. The M1 and M2 demo
transcripts both record it.

prose-rails never handles this in code. It ships `public/400.html`,
`404.html`, `422.html` and `500.html`, and Rails serves them. Its only
`rescue_from`s are in the JSON API and ActivityPub controllers, which answer
JSON or an empty body on purpose. The port's requirement is the convention,
not a hook.

## Decision

### The developer surface

One line in `app/config/configure.swift`, which `cumulus new` writes:

```swift
// Errors answer public/<status>.html (404.html, 422.html, 500.html) to
// browsers, and JSON to clients that ask for JSON (ADR 0039).
// Rails analogue: ActionDispatch::PublicExceptions.
app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
```

Controllers do not change. `throw Abort(.notFound)`, a `ModelNotFound`, or a
URL no route matches answers `public/404.html`:

```swift
guard let post = try await Post.live.first(where: \.slug == slug) else {
    throw Abort(.notFound)
}
```

```swift
let response = try await app.sendRequest(.GET, "/posts/a-draft")
#expect(response.status == .notFound)
#expect(response.headers.contentType == .html)
```

### 1. HTML unless the request asks for JSON

A request gets JSON only when its `Accept` header ranks `application/json`
above `text/html` (by q-value, counting `application/*`, `text/*` and `*/*`).
No `Accept` header, `*/*`, a browser's header and Turbo's header all get HTML.
The JSON body is exactly what Vapor's `ErrorMiddleware` writes today.

### 2. Which page

The body is the file `<directory>/<status code>.html` when it exists, read on
each error so an edit shows without a restart. When it does not, a small
built-in page names the status and its reason phrase
(`<h1>404 Not Found</h1>`). The status code and the error's headers (a
`Location`, a `Retry-After`) are kept either way. `Content-Type` becomes
`text/html; charset=utf-8`.

Only error statuses (400 and above) get a page. A thrown redirect
(`Abort.redirect`) keeps its status and empty body.

### 3. The same in every environment

The page never shows the error's message. The error is logged exactly as
Vapor's `ErrorMiddleware` logs it, so development reads the message in the
log. There is no development-only debug page (Rails' `DebugExceptions`); that
would be a feature no Prose need pulls. *(Amended by ADR 0107: a debug build
in development shows the cause of a 500 or a 400.)*

### 4. It replaces Vapor's `ErrorMiddleware` in place

`errorPages(in:)` swaps each `ErrorMiddleware` in `app.middleware` for the
error-page middleware at the same position. Middleware already outside it
stays outside it: `SignedCookiesMiddleware` (ADR 0029) still writes cookies on
an error response. If `app.middleware` holds no `ErrorMiddleware` (an app
replaced the list wholesale), it is inserted at `.beginning`. Calling it twice
replaces the first one; the last directory wins.

### 5. Generated apps ship the pages

`cumulus new` writes `public/404.html`, `public/422.html` and
`public/500.html`: self-contained pages with inline styles and no assets, so
they render when the asset pipeline is what failed. Prose keeps its own.

### 6. The form-token 422 stays as ADR 0032 decided

A failed form-token check returns its fixed page as a response; it is not a
thrown error, so it never reaches this middleware. A validation failure that
re-renders a form (ADR 0027) is also a response and is unchanged.

## Rails analogue and where Cumulus differs

| Rails | Cumulus | Why |
|---|---|---|
| `ShowExceptions` + `PublicExceptions` serve `public/<status>.html` for HTML requests, a body in the requested format otherwise | `errorPages(in:)` serves `<directory>/<status>.html`, JSON otherwise | The same convention; Prose already has the files |
| On by default; `config.exceptions_app` swaps it | One explicit line in configure | Every middleware in a Cumulus app is visible in `configure.swift` (assets, `FileMiddleware`); a hidden swap of Vapor's error handling would be the only exception |
| `rescue_from` per controller | none | Swift has no runtime hook to install one; a controller that wants a different answer catches and returns it |
| `DebugExceptions` in development | the log | No Prose need |

## Rejected

- **Error pages as templates rendered in the layout.** The middleware would
  need the render pipeline and the request's user and flash, which a failed
  request may never have set. More magic than it's worth, and Prose does not
  do it.
- **Turning it on implicitly** (Rails' default). It hides a replacement of
  Vapor's error handling, and an app that read `configure.swift` could not
  tell why errors stopped being JSON.
- **A documented pattern only, each app writing its own middleware.** Every
  app would write the same forty lines, and one that forgot would answer JSON
  again: the gap as it stands.

## Consequences

- prose-swift adds the configure line; its existing `public/*.html` start
  being served.
- A client that wants JSON errors must say so in `Accept`. Prose's JSON
  endpoints are M5 (API tokens); its ActivityPub endpoints (M3) answer empty
  bodies on purpose and are unaffected by the body choice.
- The demo transcripts' `404 (application/json)` lines become
  `404 (text/html; charset=utf-8)` the next time a demo runs.
