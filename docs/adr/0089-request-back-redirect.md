# 0089 — `req.back(or:)`: redirect back to a same-origin `Referer`, as a path only

**Status:** accepted · 2026-12-17 · extends 0027 and 0063; narrows 0032's "redirect back" rejection to the form-token failure page (supersedes none)

Issue #548. Found planning #471.

## Pulling need (M5)

#471 ports Prose's `HandlesController#update`. Without JavaScript it answers
`redirect_back fallback_location: root_path, notice: "Handle updated."`
(and `alert:` on failure) — `handles_controller.rb:8,13`, the only
`redirect_back` in Prose. Cumulus cannot say that:

- `FormOutcome.redirect(to:…)` and `.stream(_:orRedirect:…)` take a
  `RoutePath`, and `RoutePath.init` is internal, so app code cannot build
  one from the `Referer`.
- `FormOutcome.redirect(toExternal:)` (ADR 0077) carries no flash and has no
  stream twin, and it is for URLs the app built — never request input.
- `Request.acceptsTurboStream` is internal (ADR 0063), so an action cannot
  branch and throw its own redirect.

The port rules forbid the app reading `Referer` itself.

## Decision

### 1. One method on `Request`

```swift
extension Request {
    /// The page this request came from, as a same-origin path, or `fallback`.
    public func back(or fallback: RoutePath) -> RoutePath
}
```

App code (the #471 port):

```swift
return .stream(
    .replace("handle_form", HandleDisplay(identity: identity)),
    orRedirect: req.back(or: Routes.root.path()), notice: "Handle updated.")
```

Because it returns a `RoutePath`, it composes with every existing outcome —
`.redirect(to:notice:alert:)` and its JSON twin, and
`.stream(_:orRedirect:notice:alert:)` — and with Vapor's `req.redirect(to:)`
in a GET action. No `FormOutcome` case is added.

Rails analogue: `redirect_back fallback_location:` / `redirect_back_or_to`
becomes `.redirect(to: req.back(or: fallback))`.

### 2. When the `Referer` is followed

`back(or:)` returns the `Referer`'s path when all hold, else `fallback`:

1. There is exactly one usable `Referer` header and it parses as an absolute
   URL whose scheme, without case, is `http` or `https`.
2. Its host equals the host of the request's `Host` header, compared without
   case and ignoring any port — Rails' `_url_host_allowed?` rule. No `Host`
   header means the fallback.
3. Its path starts with `/` and the second character is neither `/` nor `\`
   (an empty path is `/`).

### 3. Path only, never the URL

The result is the `Referer`'s percent-encoded path plus `?query` when there is
one; the fragment (browsers do not send one) is dropped. The `Location` is
therefore always origin-relative. **Divergence from Rails**, which sends the
whole `Referer`: here a forged `Host` header or a hostile `Referer` cannot
produce an off-site redirect, which is what ADR 0032 feared when it rejected
redirect-back. ADR 0032's rejection still stands for the form-token failure
page: that page answers a request that failed the token check, and no
destination is wanted there.

### 4. Status stays 303

The outcome decides the status, as for every `FormOutcome` redirect (ADR 0027
decision 4); Rails' `redirect_back` defaults to 302.

### 5. `RoutePath`'s contract

A `RoutePath` is still always an origin-relative path; it may now also come
from `back(or:)`, which upholds that. Its doc comment says so.

## Behind a proxy

A proxy that rewrites `Host` (to an internal name) makes every `Referer`
look off-site, so readers land on the fallback. That is safe, only less
helpful; the doc comment says so. Accepting `app.cumulus.baseURL`'s host too
is deferred until a deployment needs it.

## Alternatives rejected

- **`FormOutcome.redirectBack(or:)` plus `.stream(_:orRedirectBack:)`.**
  Closest to Rails' spelling, but two new cases that duplicate every outcome,
  the JSON twin included, for what one `RoutePath` already carries.
- **A public `RoutePath.init`, or `RoutePath(referer:)`.** Gives up the
  guarantee that a `RoutePath` is a safe path, and leaves each app to
  re-write the same-origin check.
- **Also accepting `app.cumulus.baseURL`'s host.** Helps only behind a
  `Host`-rewriting proxy, and no Prose need asks for it. More magic than it's
  worth today.

## Consequences

- #548 implements decisions 1–5 in CumulusCore, with tests: a same-origin
  `Referer` followed with its query; fallback for absent, malformed,
  other-host, `//evil.example`, `/\evil` and `javascript:` values; the flash
  surviving the redirect; a Turbo Stream request getting the stream.
- #471's HTML fallback uses it instead of redirecting to the root.
