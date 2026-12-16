# 0081 — JSON API spellings: `RouteEntry.bodyLimit` and `errorFormat`, the `acceptingBody` refusals, no `_method`, `TrustedProxiesError`, redirects in a JSON group

**Status:** accepted · 2026-12-16 · extends 0070 (and 0079 decision 2 for
`RouteEntry`)

Issue #439. ADR 0070 settles the design of JSON responses, JSON bodies,
bearer-token auth and rate limiting, but names six things without spelling
them. The plan for #439 (`docs/plans/issue-439.md`, "ADR Coverage", gaps
1-6) proposed a spelling for each; the owner accepted all six on
2026-12-16. None changes the design of 0070; each is a name or a reading
of it.

## Decisions

### 1. `RouteEntry.bodyLimit: Int?`, printed as `body: 16mb`

ADR 0070 decision 10 says `acceptingBody` "shares its limit field" with
`acceptingUploads`; ADR 0079 decision 2, written later, leaves the choice
to #439. It is a field of its own, `public let bodyLimit: Int?`: the
route's limit in bytes, `nil` for a route without `acceptingBody`.
Sharing `uploadLimit` would print `uploads: 16mb` on a route that refuses
multipart. `cumulus routes` prints `body: 16mb`, with ADR 0079's byte
count rule (`mb`, `kb`, or the byte count).

No Rails analogue: `rails routes` shows no body limit.

### 2. `RouteEntry.errorFormat: ErrorFormat?`, printed as `errors: .json`

A row declared inside `Group(errors: .json)` carries `.json`; every other
row `nil`. `cumulus routes` prints `errors: .json`, as the source spells
it (the ADR 0033 decision 7 rule). The filters cell ends in this order:
the filters, `formToken: .skip`, `errors: .json`, `body: 16mb`,
`uploads: 10mb`.

```
POST  /mcp  Mcp::SessionsController (App/routes.swift:7)  RateLimit, RequireAPIToken, formToken: .skip, errors: .json, body: 16mb
```

No Rails analogue: `rails routes` does not show `rescue_from`.

### 3. Two `RouteError` cases refuse `acceptingBody` at boot

ADR 0070 decision 10 says a deferred body outside `formToken: .skip` is
"refused with a `RouteError`". There are two cases:

```swift
case bodyChecksFormToken(path: String, file: String, line: Int)
case bodyAndUploads(path: String, file: String, line: Int)
```

- `bodyChecksFormToken`: the route checks the form token, which runs
  before the filters and may read a URL-encoded body, so it cannot wait
  for them.
- `bodyAndUploads`: one value declares both `acceptingBody(upTo:)` and
  `acceptingUploads(upTo:)`; one reads the body after the filters, the
  other before them.

Each description names the source line, the path and the fix, as the
other `RouteError` cases do.

### 4. No `_method` on an `acceptingBody` route

`MethodOverride` reads `_method` from the body before the filters; on a
deferred-body route the body is not collected yet. So `_method` is never
read there: a `Resources` or `Resource` with `acceptingBody` binds
`create` to POST directly and registers no hidden `_method` POST at the
member path. Such routes serve API clients, which send real PATCH, PUT
and DELETE.

### 5. `TrustedProxiesError` has one case

```swift
public enum TrustedProxiesError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalid(entry: String)
}
```

`TrustedProxies(_:)` throws it naming the first entry of the list that is
neither an address nor a CIDR range.

### 6. A thrown redirect inside `Group(errors: .json)` is rethrown untouched

An `AbortError` with a status below 400 (a thrown redirect) is not an
error answer: the group rethrows it unchanged, and Vapor answers it as
ADR 0039 leaves it.

## Consequences

- `cumulus_rate_limits` is registered with `registerFrameworkModel` when a
  route table containing a `RateLimit` is passed to `routes(_:)`, through
  a `package` hook (`RouteBootHook`), since a rate limit has no
  `configure` call; ADR 0070 decision 6's "as `cumulus_jobs` is" is met
  without public API.
- `RouteEntry` gains two public fields; its hash includes them.
