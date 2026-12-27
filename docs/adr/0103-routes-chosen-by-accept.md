# 0103 — `Get(…, accepts:)`: two GET routes on one path, chosen by the `Accept` header

**Status:** accepted · 2026-12-27 · extends 0010 (the route table)

Issue #550, milestone M5.

## The need

`GET /posts/:slug` answers a browser with a page and a fediverse server with
an ActivityPub `Article`. Rails Prose routes them apart:

```ruby
get "posts/:slug", to: "activity_pub/objects#show",
  constraints: ->(request) { ActivityPub::Negotiation.matches?(request) }
```

Cumulus routes match on method and path only, and a second route on one pair
is `RouteError.duplicate`. prose-swift therefore branches inside
`PostsController.show`, returns an enum of both answers, and wraps
`StartFormToken` so that the cacheable JSON answer carries no cookie. The
JSON answer still loads the page's navigation, which it does not use.

## The code an app developer writes

```swift
extension HTTPMediaType {
    static let activityJSON = HTTPMediaType(type: "application", subType: "activity+json")
    static let ldJSON = HTTPMediaType(type: "application", subType: "ld+json")
}

static let postObject = Get(
    "posts/:slug", ActivityPub.ObjectsController.show, accepts: [.activityJSON, .ldJSON])

Group(before: RequireFederation(), errors: .json) { postObject }
Group(before: LoadSiteContext(), StartFormToken()) { posts }
```

## Decision

### 1. `Get` takes `accepts:`, a list of media types

It is chosen when the request's `Accept` **names** one of the types. The
plain route on the same path answers everything else, wherever either is
declared.

- **Wildcards never choose it.** `*/*`, `application/*` and a missing header
  go to the plain route. The implementation compares type and subtype itself:
  Vapor's `HTTPMediaType ==` treats a wildcard as equal to anything.
- **Parameters and `q` are ignored,** as Prose's pattern ignores them. A
  request that names both HTML and an ActivityPub type gets the `Article`.
- With no plain route on the path, a request that names none of the types is
  a 404, as an unmatched Rails constraint is.
- **Only `Get`.** Nothing in Prose chooses a write by header.

### 2. The choice comes before everything else

The chosen route runs its own param check, filters, error format and action,
and nothing of the other's. If it then answers 404, that is the answer. It
does not fall through to the plain route.

### 3. `Vary: Accept` is added to both answers

The router knows that the answer depends on the header, so it adds the value
to any `Vary` the action set. An error that Vapor's `ErrorMiddleware`
renders is outside the route and does not carry it.

### 4. Duplicates are still refused at boot

Two plain routes on one method and path throw `RouteError.duplicate`, as
before. So do two `accepts:` routes there that share a type. Routes that share a
path must be in one `routes(_:)` table; across two calls they are duplicates.
`App routes` prints the types on the route's row.

### 5. Prose's second condition becomes a filter, and one behaviour changes

Prose's constraint also asks whether federation is on, which is a database
read. Here `RequireFederation` asks it. With federation off, a request naming
an ActivityPub type gets a 404. Today, as in Rails Prose, it gets the HTML
page. Every other ActivityPub address already answers 404 then.
prose-swift's `postURLServesHTMLToActivityClientsWhileDisabled` changes to
expect this.

## Rails analogue and the divergence

A route's `constraints: ->(request) { … }`. Cumulus takes data, not a closure,
so it can refuse overlaps at boot, print the condition and set `Vary`. A
closure allows none of these.

## Alternatives rejected

- **A closure over the request.** See above.
- **`accepts:` plus an async check on the route.** It keeps the federation-off
  page, but puts a database read into routing for one rare case.
- **`.accepting(_:_:)` chained on the page's route.** Both answers would sit in
  one group and share its filters, which is the problem.
- **Keep the workaround.** It works, but each such URL needs a wrapped filter
  and a two-case response type.

## Consequences

- **CumulusCore:** `Get`, `PendingRoute`, `RouteEntry`, validation, and one
  Vapor handler per shared path that picks the route.
- **Tests:** each answer runs only its group's filters; the JSON answer sets
  no cookie; wildcards and a missing header get the plain route; `Vary` on
  both, kept beside an existing value; HEAD follows GET; no plain route is a
  404; both kinds of duplicate are refused; the route table row.
- **prose-swift:** drops `StartFormTokenUnlessActivityPub`,
  `PostsShowResponse` and the branch in `PostsController.show`, and gains
  `ActivityPub.ObjectsController`.
- **M6:** the Routing guide documents it.
- No new dependency and no migration.
