# Issue #620: rate-limit the Stripe-calling membership routes

## Milestone
M5, track D (money). Built with #539 and four small prose-swift follow-ups
in one PR, because each is a few lines.

## ADR Coverage
ADR 0070 decision 6 (`RateLimit`) and ADR 0090 (its test support). No new API.

## Decisions
- **Limit: 10 requests per 60 seconds per client.** One every six seconds is
  far more than a real reader makes, and leaves room for a few retries after a
  502. It is well under Stripe's per-account budget.
- **Key: one name, `stripe_sessions`, for both routes.** The limit protects
  one budget, Stripe's, so checkout and the portal share one count.
- **Client: `req.clientIP`**, as every `RateLimit`. Behind a proxy it needs
  `TRUSTED_PROXIES`, which `config/deploy.yml` sets.
- **Inside `RequirePaymentsConfigured`.** With payments off, nothing calls
  Stripe, so nothing is counted.
- **Every request counts**, also one refused before Stripe is called. The
  filter runs before the action and cannot know.

## Files to Touch
In prose-swift: `app/config/routes.swift`, `README.md`,
`Tests/AppTests/MembershipsTests.swift`,
`Tests/AppTests/Support/MembershipsTestDatabase.swift`.

## Order of Operations
1. Move the two routes into a `Group(before: RateLimit(...))`.
2. Reset the `stripe_sessions` windows in the suite's setup: the in-memory
   tester has no client address, so every test counts in one bucket.
3. Add the limit test and extend the route-table test.

## Test Strategy
`MembershipsTests.rateLimit`, with the limiter's clock set: ten requests
across both routes reach the Stripe stub; the next checkout and portal are
429 and the stub sees no more requests; the pricing and success pages still
answer; the next minute answers again.

## Non-Goals
Limits on the tier sync and the webhook. A styled 429 page.

## Complexity Assessment
Low, as labelled.
