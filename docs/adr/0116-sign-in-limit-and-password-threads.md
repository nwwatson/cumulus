# 0116 — Sign-in is limited by default, and passwords are hashed on threads of their own

**Status:** accepted · 2026-12-28 (owner) · amends 0029 §4 and its known gaps, and
0108

It serves M6: every guide that adds sign-in uses this code, and an app should
have the limit without its developer having to think of it.

## The app developer's code

`cumulus g auth` writes the limit where the route is declared:

```swift
// app/config/auth_routes.swift, generated
static let adminSession = Resource(
    "session", in: admin,
    new: Admin.SessionsController.new, create: Admin.SessionsController.create,
    destroy: Admin.SessionsController.destroy
).before(RateLimit(10, per: .seconds(180), name: "sign-in"), only: .create)
```

and hashes with `req.passwordHasher`:

```swift
try await user.setPassword(password, confirmation: password, using: req.passwordHasher)
```

Rails 8's generated `SessionsController` has the same limit:

```ruby
rate_limit to: 10, within: 3.minutes, only: :create
```

## Decision

1. **The generated sign-in allows 10 attempts in 3 minutes from one address**,
   the numbers Rails generates. Only sending the form counts; opening the page
   and signing out do not. The next attempt gets a 429.
2. **`Resource` gains `before(_:except:)` and `before(_:only:)`**, the same as
   `Resources` (ADR 0108). A singular resource is what a sign-in is, and the
   limit belongs to one of its actions.
3. **`req.passwordHasher` and `app.cumulus.passwordHasher`** give Vapor's
   `AsyncPasswordHasher` on threads that do nothing else. The hasher is
   still the one `app.passwords` names.
4. **Half the processor's cores, and at least one, hash passwords.** Hashing is
   pure computation, so more threads than cores would not finish sooner, and
   half leaves the rest of the processor to the app's other work.

## Where Swift makes it different

In Rails the limit is a class method of the controller. Here filters are
written with the routes (ADR 0010 §4), and the action's name is checked by the
compiler. Rails hashes on the request's own thread; here a request has none,
so hashing needs threads from somewhere.

## Consequences

- Apps that ran `cumulus g auth` before this keep their code. They add the
  limit and `req.passwordHasher` by hand.
- Behind a proxy the app must set `app.cumulus.trustedProxies`, or all visitors
  share one count. The generated comment and the guide say so.
- The limit needs MongoDB, which sign-in needs anyway. `db prepare` creates the
  index that removes old counts.
- Vapor's test client has no address, so all tests count as one visitor. The
  generated tests clear the count before each test (ADR 0090).

## Rejected

- **Printing the limit as a step for `Routes.body`.** A step can be skipped,
  and this one should not be.
- **A limit on the setup form.** It exists only until the first user does.
- **Making `req.password.async` use the new threads.** It takes
  Vapor's `app.threadPool`, which has other users, so replacing that pool would
  move them along.
- **A setting for the number of threads.** No app has asked for one.
