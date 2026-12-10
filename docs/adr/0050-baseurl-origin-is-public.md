# 0050 — `BaseURL.origin` is public

**Status:** accepted · 2026-12-10 · extends 0042 decision 4

Issue #347. Found while porting #307.

## Pulling need (M3)

ADR 0042 decision 4 moved prose-swift's absolute URLs off the request's `Host`
header and onto `app.cumulus.baseURL`. It called that "one line of
prose-swift, made by #307", and #195 closed on that promise. But
`Current.baseURL` in prose-swift is a `String` origin, and its templates and
helpers join it to paths that are not routes:

- `/uploads/…` images in OpenGraph tags and JSON-LD;
- `Organization(site:baseURL:)`, the share links and the feed and sitemap
  entries, which take the origin as a value.

`BaseURL` kept its origin `package`, so CumulusTesting could compare mail links
against it. The only public reader was `absolute(_ path: RoutePath)`. The app's
only way to get the origin was
`String(baseURL.absolute(Routes.root.path()).dropLast())`, which is app code
working around the framework.

## The surface

```swift
// prose-swift: app/filters/LoadSiteContext.swift (#307)
Current.baseURL.value = req.application.cumulus.baseURL.origin   // "https://example.com"

// any string context
"\(baseURL)/uploads/cover.png"
```

```swift
// CumulusCore
public struct BaseURL: Sendable, Equatable, CustomStringConvertible {
    /// `https://example.com`: lower-case scheme and host, the port if one was
    /// given, no trailing `/`.
    public let origin: String
    /// The same string as `origin`.
    public var description: String { origin }
}
```

## Decisions

1. **`origin` becomes `public let`.** It is read-only, and the only way to set
   it is still the validating `init(_:)`, so the invariant ADR 0042 decision 4
   relies on (an http or https origin, nothing else) still holds.
2. **`description` returns the origin.** It interpolates the way the app's
   `String` origin did. `BaseURL` holds no secret, so printing it leaks
   nothing.
3. **Routes still go through `absolute(_:)`.** The docs on `origin` say so.
   Its readers are paths that are not routes, and APIs that want an origin
   value.

*Rejected:* `BaseURL.absolute(_ path: String)`, which takes any string as a
path. It would let routes skip the `RoutePath` check, and that check is the
reason `absolute(_:)` takes a `RoutePath`.

*Rejected:* changing every prose-swift reader to take a `BaseURL` and call
`absolute(_:)`. The non-route paths would still need the origin.

## Rails analogue

`request.base_url`, or `root_url` without its trailing slash. In Rails both
are strings built from `default_url_options` or the request. Here the origin
is validated once, at configuration.

## Consequences

- ADR 0042 decision 4's "one line of prose-swift" is now true:
  `LoadSiteContext` reads `app.cumulus.baseURL.origin`.
- Adding API is non-breaking. CumulusTesting keeps reading the same property.
