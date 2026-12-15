---
title: "Port: the subscribe form answers with a Turbo Stream"
labels: [complexity:low, area:port, kind:feature]
depends_on: [06-core-turbo-stream-responses]
---
## Milestone & why now
M4. ADR 0041's table fenced "Turbo-stream reply to subscribe" to M4
(#307 decision 1). In Prose, `subscriptions_controller.rb:6`
renders `subscriptions/create.turbo_stream.erb`, which replaces
`subscription_form` with a "check your inbox" message. Line 11 replaces
it with the errors. prose-swift redirects instead
(`SubscriptionsController.swift:12-14` carries the TODO). The subscribe
form is also the guest prompt inside the comment form (draft 11), so
subscribing from a post page must not reload it.

## App-developer API
App code, using the outcome from draft 06:
```swift
return .stream({ $0.replace("subscription_form", with: SubscriptionSent(email: email)) },
               orRedirect: …)
```

## Rails analogue / deliberate divergence
`format.turbo_stream` with an implicit `create.turbo_stream.erb`.
The divergence is the explicit typed component.

## Acceptance Criteria
- [ ] The form is wrapped in `id="subscription_form"` on every page that
      shows it (home, post page guest prompt).
- [ ] A stream request with a valid address answers 200 with one
      `replace` of `subscription_form`. A request with an invalid address
      answers 422 with the form and its error. Tests in `AppTests`.
- [ ] A non-Turbo request keeps today's redirect, and the existing #307
      tests still pass.
- [ ] The TODO at `SubscriptionsController.swift:12-14` is removed.

## Tests
prose-swift `AppTests` through `TestBrowser`.

## Out of scope
- The handle claim streams (`handles_controller.rb`). Handles are M5.
