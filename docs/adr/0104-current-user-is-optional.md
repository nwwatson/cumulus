# 0104 — `Current.user` is optional and safe to read on any page; `RequestLocal` takes a default

**Status:** accepted · 2026-12-26 · amends 0029 decision 3 and 0041
decision 5; extends 0010 §4, 0029 decision 5 and 0035

Issue #653.

## Pulling need (M6)

The Getting Started guide builds a blog whose layout says "Sign out" to a
signed-in visitor and "Sign in" to everyone else. A newcomer writes
`Current.user.value` in the layout, because that is what Rails calls it. It
compiled, and the first signed-out request to a public page ended the
process, for every visitor. `fatalError` stops an optimized build too
(probed), and Swift has no way to catch it.

`g auth` set `Current.user` only behind `RequireAuthentication`, and
generated nothing for a page that works signed in or out.

## The app developer's code

```html
@if let user = Current.user.value {
  <form action={ Routes.adminSession.path() } method="post">
    { context.csrfTokenField }
    <input type="hidden" name="_method" value="delete">
    <button>Sign out { user.displayName }</button>
  </form>
} @else {
  <a href={ Routes.adminSession.newPath() }>Sign in</a>
}
```

```swift
// app/config/routes.swift, the block `g auth` prints
Group(before: StartFormToken(), ResumeSession()) {
    adminSetup
    adminSession
    // Move the public pages that show who is signed in here, such as
    // Root(PagesController.home).
    Group(before: RequireAuthentication()) { adminRoot }
}
```

```swift
// An action behind RequireAuthentication
let post = Post(author: Current.signedInUser.value)
```

```swift
// Current+Authentication.swift, generated
extension Current {
    static let session = RequestLocal<Session?>(default: nil)
    static let user = RequestLocal<User?>(default: nil)
    static let signedInUser = RequestLocal<User>()
}
```

## Decisions

### 1. A `RequestLocal` can have a default

`RequestLocal(default:)` gives the value an unset local reads as. Such a
read never traps: not before a filter ran, and not outside a request scope
(a mail template, a job, a test that renders a page by itself). Setting any
local outside a scope still traps, because the value would be lost.

A local declared without a default is unchanged: reading it unset traps, in
every build. There is no value it could return.

### 2. The obvious name is the safe one

`Current.user` and `Current.session` are optional and default to `nil`, as
in Rails. Forgetting the signed-out case is a compile error at the reader
(`value of optional type 'User?' must be unwrapped`), not a crash.

`Current.signedInUser` is the user with no optional to unwrap. Only
`RequireAuthentication` sets it, and reading it anywhere else traps. The
name says when it may be read.

### 3. `ResumeSession` sets them for pages open to everyone

It calls `Session.resume` and sets `Current.session` and `Current.user` when
there is a live session. It never redirects. A visitor with no session
cookie costs no query.

`RequireAuthentication` uses what `ResumeSession` already found, so nesting
the two looks the session up once. By itself it looks the session up as
before, so an app's existing group keeps working.

A page outside `ResumeSession` reads `nil`, and its layout offers "Sign in"
to somebody who is signed in. That is wrong but harmless, and it is the
price of not stopping the process.

## Rails analogue and the divergence

`attribute :user` on `ActiveSupport::CurrentAttributes` reads `nil` when
unset, and `attribute :user, default:` gives another value. Rails 8's
generated `Authentication` concern resumes the session on demand in
`authenticated?`. Here a template cannot run a query, so a filter resumes it
before the action. The non-optional `signedInUser` has no Rails name: Ruby
has no type to state it in.

## What this changes in earlier records

- **ADR 0029 decision 3** said reading `Current.user` on a public page
  traps. It reads `nil` now; `Current.signedInUser` has the trap.
- **ADR 0041 decision 5** rejected an optional read in the framework as "a
  new API to save one `= nil` line". The crash is what that line cost a
  newcomer who did not know to write it. Its `Current.subscriber` pattern
  still works.

## Rejected

- **Keep `Current.user` and add an optional local beside it.** The crash
  stays under the name everybody tries first.
- **Turn an unset read into a 500 by throwing.** Templates render without
  throwing, so every generated template and every reader would change.
- **An unset `RequestLocal<T?>` reads `nil` without saying so.** An app that
  forgot its filter would never hear of it. `default:` is a visible choice.

## Consequences

- An app that ran `g auth` before keeps its files. Running it again with
  `--force` changes `Current.user`'s type, and the compiler lists each reader
  to change. prose-swift declares its own `Current` and is not affected.
- CumulusCore and the CLI's auth template. No new dependency.
