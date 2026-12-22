# Issue #619: prose-swift: memberships page offers Subscribe to past_due/canceled readers; checkout can open a second subscription

Planned 2026-12-21 against prose-swift `38c21cb` (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-619`, branch
`issue-619-double-billing`) and cumulus `91d2b0a4`. Nothing was built or
run for this plan. Stripe's behaviour is quoted from Stripe's public docs,
read on 2026-12-21; none of it was tried against Stripe.

## Understanding

`GET /memberships` picks each card's button from
`Current.viewer.value.isPaidMember` (`MembershipsController.swift:73-79`),
which is true only for an `active` or `trialing` membership
(`Membership.current`). Every other confirmed subscriber gets the
"Subscribe" form. `POST /memberships/checkout` (`:103-138`) checks only
that a subscriber is signed in, and its doc comment says "A paid member is
not stopped from buying a second tier, as in Prose" (`:101-102`). The test
`checkoutPaidMember` (`MembershipsTests.swift:499`) pins that.

Prose does the same (`memberships_controller.rb#checkout`,
`memberships/index.html.erb:20-26`, `subscriber/billable.rb`). So this
issue is a **deliberate divergence from Prose**, not a port. There is no
Prose behaviour to copy; the reference is Stripe's meaning of each status.

The issue asks for three things:

1. A recorded decision on what the page offers per status.
2. A server-side refusal at checkout, before any Stripe call, that holds
   for a crafted request.
3. Tests on the stubbed client for each status.

**The rule this plan uses.** A subscriber who holds any membership whose
status is not `canceled` is not offered "Subscribe" and cannot open a
Checkout Session. The page and the POST ask the same question through the
same query, so they cannot disagree. The stored status decides; checkout
does not call Stripe to decide.

**The rule needs two small edits in #460's files to be safe** (see
"Changes outside #619's own files"). Without them, a reader can be locked
out of subscribing with no way back. They are flagged for the coordinator
and are part of the conditions for live keys.

### Why stored `canceled` is the only "ended" status

Stripe's subscription statuses (docs.stripe.com,
`billing/subscriptions/overview.md`, status table):

| Stripe status | Stripe says | Ended? | Stored by the app as |
| --- | --- | --- | --- |
| `active` | in good standing | no | `active` |
| `trialing` | in trial | no | `trialing` |
| `past_due` | "The subscription continues to create invoices"; Stripe may retry | no | `past_due` |
| `incomplete` | first payment not made; the customer has 23 hours | no | `incomplete` |
| `incomplete_expired` | not paid within 23 hours; "These subscriptions don't bill customers"; "To reactivate their access, create a new subscription" | **yes** | `incomplete` under #460's plan (**this plan asks for `canceled`**) |
| `canceled` | "This is a terminal state that can't be updated" | **yes** | `canceled` |
| `unpaid` | "the subscription remains in place"; it keeps making draft invoices; paying revives it | no | `incomplete` (unknown status) |
| `paused` | trial ended with no payment method; resumes when one is attached | no | `incomplete` (unknown status) |

Stripe's own "Limit customers to one subscription" setting
(`payments/checkout/limit-subscriptions.md`) lists `Active`, `PastDue`,
`Unpaid` and `Paused` under "Active subscription statuses". That matches
the "not ended" column.

`Membership.Status` has five cases (`Membership.swift:35-41`) and this
plan adds none. #460's `status(fromStripe:)` is planned as
`Status(rawValue:) ?? .incomplete`, as Prose's map is. So stored
`incomplete` means one of Stripe's `incomplete`, `incomplete_expired`,
`unpaid`, `paused`, or a status Stripe adds later. One of those is ended
and three are not. The stored value alone cannot tell them apart, which is
the lock-out the issue names.

Two facts make stored `canceled` safe to trust as "ended":

- At Stripe `canceled` is terminal, so a stored `canceled` can never be
  stale in the dangerous direction (Stripe says alive, the app says
  ended), provided the app writes `canceled` only from what Stripe said.
  #460's webhook does (`deleted`, and a re-read under its OD1-C).
- Every other stale state is "the app says not ended, Stripe says ended".
  That direction locks a reader out for a while. It never bills twice.

So the rule fails closed on money and open to repair on access.

### The lock-outs, and how each is closed

| How a "not ended" status goes stale | Without the two #460 edits | With them |
| --- | --- | --- |
| Stripe moves `incomplete` to `incomplete_expired` | stored `incomplete` for ever; the reader sees "Manage subscription", the portal has nothing to manage, and checkout refuses. **Permanent** | the `updated` event (or the next daily sync, if the event is lost) stores `canceled`; "Subscribe" returns |
| A `deleted` event is lost while the membership is `past_due` or `incomplete` (#460's case 9) | stored `past_due` for ever, because the daily sync reads only current memberships. **Permanent** | the widened daily sync stores `canceled` within 24 hours |
| `invoice.payment_failed` arrives after the payment recovered (#460's case 2) | closed already by #460's OD1-C (the handler re-reads Stripe) | the same |
| A `deleted` event is lost while the membership is `active` or `trialing` | the daily sync already reads current memberships: healed within 24 hours | the same |

**An abandoned Checkout stores nothing.** The issue worries that an
abandoned `incomplete` checkout locks the reader out. Under #460's plan a
membership is created only by `checkout.session.completed`, which Stripe
sends when the checkout completes, and an `updated` or `deleted` event for
a subscription the app does not know "changes nothing". A reader who opens
Checkout and leaves has no membership and still sees "Subscribe". The
first row of the table is reachable only when a completed checkout's
subscription is `incomplete` at the moment the job reads it and then
expires. That is rare, and it must still not be permanent.

### What this does not close

- **The window before the membership exists.** A reader who pays, then
  goes back and presses "Subscribe" again before #460's job has stored the
  membership, is not refused: nothing is stored yet. #460's OD4 lets that
  job retry for about 4.3 hours when Stripe is unreachable.
- **Two tabs.** A reader with no membership who opens two Checkout
  Sessions and pays both gets two subscriptions. Each session was allowed
  when it was made, and a session stays payable until Stripe expires it.
- Both are closed at Stripe, not here: the Dashboard setting "Limit
  customers to one subscription" (Settings, Checkout and Payment Links).
  Stripe's doc says it detects an existing subscription by the Checkout
  Session's `customer` or by the email address, and counts `Active`,
  `PastDue`, `Unpaid` and `Paused`. It is an owner step (see "Manual
  Stripe test-mode steps" and OD-D). The app's refusal stays the primary
  control, because a Dashboard setting is not in the repository and cannot
  be tested.

## Milestone

M5, track D (wave 4, "money"). The Prose need is the public memberships
flow that #459 ported and #460 turns on. Track D's exit line is "a
test-mode Stripe checkout grants a membership that unlocks a paid post".
Turning it on with live keys must not bill a `past_due` reader twice. #460
(owner-approved plan, OD5) names #619 as the condition for live-mode keys.
The ledger line is `docs/issues/m5/README.md:523`.

## ADR Coverage

**No new app-developer-facing API in cumulus.** Everything is prose-swift
app code on accepted records:

- **ADR 0044 and 0048**: the checkout stays a singular `Resource` whose
  POST checks the form token. No route changes.
- **ADR 0077**: `FormOutcome.redirect(toExternal:)` for the allowed path,
  unchanged. The refusal is an ordinary same-site
  `.redirect(to:alert:)`, the shape `signInRequired` already uses.
- **ADR 0083**: Stripe is app code and tests go through `stubStripe`. The
  client's surface does not change. No Stripe call is added.
- **ADR 0026 and 0034**: `Query.where(.in(...))`, `exists(on:)` and the
  existing `Index(\.subscriberID)`. No index changes.

No ADR is written or amended. The next free number (0092) is not taken.

## Framework gaps

None found. `Membership.where(.in(\.status, [...]))` is already used by
`Membership.current`; `.where(\.subscriberID == id).exists(on:)` is
already used by `isPaidMember(on:)`; `.redirect(to:alert:)` is already
used at `MembershipsController.swift:110`.

## Decisions

### 1. What `/memberships` shows

One row per reader. "Manage" is the existing link
`<a href="/memberships/portal" class="pricing-card__cta" data-turbo="false">Manage subscription</a>`.
"Subscribe" is the existing form. "Sign in" is the existing
`Sign in to subscribe` link home. No new markup, label or CSS.

| Reader | Today | Planned | Why |
| --- | --- | --- | --- |
| `active` (paid) | Manage | Manage | unchanged |
| `trialing` | Manage | Manage | unchanged |
| `past_due` | **Subscribe** | **Manage** | not ended; the portal is where the card is fixed |
| `incomplete` (Stripe's `incomplete`, `unpaid`, `paused`, or unknown) | **Subscribe** | **Manage** | not ended, or not known to be ended |
| `incomplete_expired` at Stripe | **Subscribe** | Subscribe, once it is stored as `canceled` (the map edit) | ended |
| `canceled` only (any number) | Subscribe | Subscribe | ended; the checkout names the old customer, as today |
| complimentary (`active`, no Stripe ids) | Manage | Manage | unchanged, as Prose. The portal answers "No active subscription found." for them, as today. See OD-C |
| a `canceled` one and a not-ended one, in either order of creation | depends | **Manage** | any membership that is not ended decides |
| confirmed subscriber, no membership | Subscribe | Subscribe | unchanged |
| signed out; unconfirmed or unsubscribed (the cookie signs nobody in); staff with no subscriber cookie | Sign in | Sign in | unchanged |

The paywall does not change. `Viewer.isPaidMember` and
`Subscriber.isPaidMember(on:)` still mean `active` or `trialing`, so a
`past_due` reader sees "Manage subscription" on the pricing page and still
does not read paid-only posts. That is intended: they are a subscriber
whose payment is owed.

### 2. The refusal at checkout

- **Where.** In `MembershipsController.checkout`, after the tier lookup
  and the signed-in check, and **before** `stripeCustomerID(on:)` and
  `createCheckoutSession`. The order is: form token (the route's), tier
  (404), subscriber (the sign-in alert), membership (the new refusal),
  Stripe.
- **What decides.** One query:
  `Membership.notEnded.where(\.subscriberID == subscriber.id).exists(on: req.db)`.
  The subscriber comes only from `Current.subscriber`, which
  `ResumeSubscriberSession` loads from the signed cookie. No request input
  takes part. `tier_id` is still the only field read. A crafted POST can
  change the tier and nothing else.
- **What it answers.** `.redirect(to: Routes.memberships.path(), alert: Self.alreadyMember)`:
  a 303 to `/memberships` with a flash alert. Not a 4xx: a write action
  here answers with a redirect or a 422 re-render, the honest case is a
  reader on a stale tab, and the page they land on shows "Manage
  subscription".
- **The text.** `"You already have a membership."` Checked against every
  shape that reaches it: `active`, `trialing`, `past_due`, `incomplete`
  and complimentary all hold a stored membership, so the sentence is true
  for each. It names no remedy on purpose. "Use Manage subscription" would
  be false for a complimentary member, whose portal link answers "No
  active subscription found.". It does not say "subscription" for the same
  reason.
- **No Stripe call.** The refusal returns before the first `req.stripe`
  use, so the acceptance criterion holds as worded.
- **No log line.** A refusal is ordinary. A line per refusal would be one
  a signed-in reader can write at will.
- **Complimentary members are refused too.** The criterion asks only for
  "a subscription that isn't ended", and a complimentary membership has no
  subscription. This plan refuses them anyway, so that "the page shows no
  Subscribe" and "the POST refuses" are one rule with one query. A
  predicate that also asked for a subscription id would let a crafted POST
  from a complimentary member through while the page hides the button. See
  OD-C.

### 3. Where the predicate lives

A **new file**, `app/models/Membership+Ended.swift`:

- `Membership.Status.isEnded`: a `switch` over all five cases with **no
  `default`**, true only for `.canceled`. A sixth case then fails to
  compile until someone decides it.
- `Membership.notEnded: Query<Membership>`: `.in(\.status, …)` over
  `Status.allCases.filter { !$0.isEnded }`, beside `Membership.current` in
  shape. Use `.in`, which `Membership.current` already compiles with; do
  not write `\.status != .canceled` (an operator this plan did not check).

A new file, so that `Membership.swift` and `Subscriber+Billable.swift` are
**not edited** (#460 edits doc comments in both). It is a model-layer
scope and not a controller helper because the daily sync (OD3) needs the
same set, and #461's admin pages will want it.

### 4. No re-read from Stripe at checkout

#460's OD3 discussion offers two repairs for a stale non-current status:
widen the daily sync, or re-read Stripe at checkout before refusing. This
plan takes the first and rejects the second:

- A refusal that follows a Stripe read is a refused checkout that made a
  Stripe call. The acceptance criterion says it makes none.
- It would put a Stripe read on a route any signed-in reader can POST at
  will, before the rate limit of #620 exists. Review finding N2 is about
  exactly that budget.
- It would need a write path for the membership inside the controller, or
  would leave the stored status stale after reading the truth. #460 owns
  the one conditional write (`applyStripe`); a second writer is how its
  interleavings table grows.
- It does not help the direction that costs money. A stored `canceled` is
  already never wrong in that direction.

The price is that a wrongly "not ended" membership keeps a reader from
subscribing until the next daily sync, at most 24 hours, and only after a
lost webhook event. They see "Manage subscription" during that time.

### 5. #460's OD3: decided here — widen the daily sync

**Decision: the daily sync reads every membership that is not ended and
has a subscription id**, not only current ones:
`Membership.notEnded.where(\.stripeSubscriptionID != nil)` in place of
`Membership.current.where(\.stripeSubscriptionID != nil)`.

- **Why it is now required, not optional.** Before #619 a stale
  `past_due` only withheld reading. After #619 it also withholds
  "Subscribe". The sync is the only repair that does not need a new event.
- **Consequences.** One more Stripe read per day for each `past_due` or
  `incomplete` membership (a handful on a small site). A `past_due` that
  recovered becomes `active`, and one that was cancelled becomes
  `canceled`, within a day. This departs from Prose's
  `Membership.current.where.not(stripe_subscription_id: nil)` and from
  #460's criterion "syncs only current memberships with a subscription
  id"; the README's "where it differs" list says so.
- **Where the edit goes.** `SyncStripeSubscriptionJob.swift` and its test
  exist only on #460's branch. Whichever of #460 and #619 merges second
  makes the edit (see the next section).

## Changes outside #619's own files (for the coordinator and the #460 session)

#619 edits **neither** `Membership.swift` **nor**
`Subscriber+Billable.swift`, and changes no existing helper
(`Membership.current`, `Membership.Status`, `isPaidMember(on:)`,
`stripeCustomerID(on:)` keep their meaning and their callers). It adds one
new model file, `app/models/Membership+Ended.swift`.

Two edits belong to files that exist only on #460's branch. Both are
needed before live keys. **Whichever PR merges second makes them.**

- **E1. `incomplete_expired` maps to `canceled`.** In
  `Membership+StripeSyncable.swift`, `status(fromStripe:)`: the text
  `"incomplete_expired"` returns `.canceled`; every other unknown text
  still returns `.incomplete`. Reason: Stripe says the subscription is
  over and a new one must be created; stored as `incomplete` it locks the
  reader out for ever (table above). `canceledAt` is whatever Stripe sends,
  which may be nothing; `applyStripe` already sets or unsets it. This
  departs from Prose's `STRIPE_STATUS_MAP.fetch(status, :incomplete)` and
  from #460's criterion "unknown status maps to `incomplete`". Test: in
  #460's `unknownStatusIsIncomplete`, take `incomplete_expired` out of the
  arguments (leaving `unpaid`, `paused` and the invented word) and add a
  case `incompleteExpiredIsCanceled`.
- **E2. The widened sync (OD3).** In `SyncStripeSubscriptionJob.swift`,
  the one query, as in decision 5. Test: #460's `syncsOnlyCurrentPaid`
  becomes "syncs every membership that is not ended and has a subscription
  id": with `active`, `trialing`, `past_due`, `canceled`, `incomplete` and
  complimentary memberships stored, the stub records exactly four
  requests (not the `canceled` one, not the complimentary one). Add one
  case: a stored `past_due` whose Stripe answer is `canceled` ends
  `canceled`.
- **E3. The README warning.** #460 adds "no live keys until #619" to the
  bold paragraph of the README's "Memberships" section. Whichever PR
  merges second replaces that warning with the conditions that remain (see
  "README text" in Order of Operations).

The names above are from #460's approved plan. The code may spell them
differently; find them with `grep` and do not guess.

**If #619 merges first** (#460's OD5 recommends this): #619's PR body
carries E1, E2 and E3 under a heading "For #460", and the coordinator
passes them on. #460 then uses `Membership.notEnded`, which is on master.
**If #460 merges first:** #619's PR makes E1, E2 and E3 itself, after
merging master.

## Owner decisions

Each has a recommendation, and the plan is written for it.

- **OD-A. Is `incomplete_expired` stored as `canceled` (E1)?**
  - Recommended: **yes.** It is one line, and it is the only thing that
    makes stored `incomplete` mean "not ended" in every case Stripe
    documents.
  - Alternative 1: keep the map and treat stored `incomplete` as ended
    (offer "Subscribe"). Then a reader whose subscription is `unpaid` or
    `paused` can open a second one, and Stripe revives the first when
    they pay. That is the double billing this issue exists to stop.
  - Alternative 2: keep the map and re-read Stripe at checkout for
    `incomplete` only. That breaks "a refused checkout makes no Stripe
    call" (decision 4).
- **OD-B. Widen the daily sync (E2, #460's OD3)?** Recommended: **yes**,
  for the reasons in decision 5. If the owner says no, a lost `deleted`
  event on a `past_due` membership locks that reader out until an admin
  repairs the row by hand, and the README must say so.
- **OD-C. May a complimentary member pay?** Recommended: **no, refuse**,
  as planned: one rule for the page and the POST, and the page already
  hides "Subscribe" from them (Prose does too). An admin ends the
  complimentary membership first (#461). The alternative is a predicate
  that also needs a subscription id; then a complimentary member's crafted
  POST opens Checkout while their page shows no button.
- **OD-D. Turn on Stripe's "Limit customers to one subscription"?**
  Recommended: **yes, in both test and live mode, before live keys.** It
  is the only cover for the two windows in "What this does not close". It
  is a Dashboard setting, so it is an owner step and the README records
  it.
- **OD-E. Order against #460.** Unchanged from #460's OD5: **#619 first,
  or at the latest before any live key.** Live keys need all of: #619
  merged, E1, E2, and OD-D done.
- **OD-F. A message for `past_due` readers on the pricing page** ("Your
  last payment failed"). Recommended: **not here.** No Prose text exists
  for it, and the button already leads to the portal. It can be a small
  follow-up if the owner wants it; none is filed by this plan.

## Review fix round (amended 2026-12-21, owner approved)

The review of prose-swift#89 at 02f63d8 found nothing blocking. The owner
asked for these non-blocking findings to be fixed before the final gates.
#460 (prose-swift#88) was still open, so E1 to E3 stay with #460.

- **R1 (review N1): fail closed.** `Membership.notEnded` becomes a
  `.notIn(\.status, Status.allCases.filter(\.isEnded))` (cumulus
  `Condition.notIn`). A stored status outside the five, or a missing one,
  then counts as not ended and refuses checkout. Pin it with a test that
  writes a raw membership document with an unknown `status` (and one with
  no `status`, if the model can be read back without it; otherwise only
  check that the predicate's query matches the raw document) and expects
  "Manage subscription" plus a refused checkout with no Stripe request.
  Add the mutant "`notEnded` back to `.in`" and confirm the test kills it.
  Doc comment: say why it is a deny-list.
- **R2 (review N3, docs only).** The sentences saying what stored
  `incomplete` stands for (`README.md` Memberships section and
  `Membership+Ended.swift`) must hold before #460's E1. They should say
  that Stripe's `incomplete_expired` is stored as `canceled` only once
  cumulus#460's E1 is in, and that until then it is stored as
  `incomplete`. The PR body's E3 gets one more item: drop that qualifier.
- **R3 (review N4, README).** The "Limit customers to one subscription"
  paragraph says three things. First, the setting needs the customer
  portal's login link to stay enabled, or Stripe turns it off. Second, it
  counts only active, past_due, unpaid and paused subscriptions, so a
  first subscription that is still `incomplete` is not covered. Third, it
  "is expected to cover" the two-tab case until manual step 8 has been
  done.
- **R4 (nit).** `checkoutLapsedMember` also covers an unsubscribed
  subscriber, as well as the unconfirmed one, if the model has that
  state. If it doesn't, say so in the report.
- **R5 (nit, PR body only).** Manual step 1 names the portal login link.
  Manual step 6 says to wait for a portal cancellation to take effect at
  the end of the period, or to cancel immediately in the Dashboard. "For
  cumulus#460" adds `Subscriber+Billable.swift:7` ("only the two
  questions").

Gates rerun on the final head after this round.

## Files to Touch

### prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-619`)

New:

- `app/models/Membership+Ended.swift` — `Membership.Status.isEnded` and
  `Membership.notEnded` (decision 3), each with a `///` comment that says
  there is no Rails analogue, names cumulus#619, and holds the short
  Stripe reasoning (which statuses stored `incomplete` stands for).

Changed:

- `app/controllers/MembershipsController.swift` —
  - `Reader` (`:47-55`): the case `.paidMember` becomes `.member`, "a
    subscriber holding a membership that is not ended: Manage
    subscription"; the other two comments follow.
  - `index` (`:72-79`): the branch reads the new query for
    `Current.subscriber` and no longer reads
    `Current.viewer.value.isPaidMember`.
  - `checkout` (`:93-112`): the refusal (decision 2) and a new
    `static let alreadyMember`; the doc comment's "A paid member is not
    stopped…" sentence is replaced.
  - One private helper,
    `holdsUnendedMembership(_ subscriber: Subscriber, on db: Database) async throws -> Bool`,
    used by both actions, so the page and the POST share one query.
  - The type's header comment gains a "**Divergence:**" paragraph: Prose
    offers "Subscribe" to, and opens Checkout for, any confirmed
    subscriber who is not a paid member; this port does not when a
    membership is not ended (cumulus#619).
- `app/views/memberships/index.html` — `:22`, `@case .paidMember` becomes
  `@case .member`. Nothing else.
- `Tests/AppTests/MembershipsTests.swift` — new cases and one replaced
  test (Test Strategy).
- `README.md` — the "Memberships" section (`:754-795` at `38c21cb`). The
  sentence at `:765-769` that says who gets which button is rewritten;
  one paragraph is **added** after the checkout paragraph (`:786`). The
  bold paragraph at `:789-793` is #460's conflict spot: **do not edit it
  unless #460 has already merged** (E3).

Not changed, on purpose: `app/config/routes.swift`,
`app/config/configure.swift`, `app/config/memberships_routes.swift`,
`app/models/Membership.swift`, `app/models/Subscriber+Billable.swift`,
`app/models/Viewer.swift`, `app/filters/ResumeIdentity.swift`,
`app/services/Stripe/*`, `Tests/AppTests/SubscriberBillableTests.swift`,
`Tests/AppTests/Support/MembershipsTestDatabase.swift` (its
`membership(_:of:status:customerID:subscriptionID:tierID:createdAt:)`
already makes every shape needed).

Only if #460 has merged first (E1, E2, E3):
`app/models/Membership+StripeSyncable.swift`,
`app/jobs/SyncStripeSubscriptionJob.swift`, their two tests, and the
README's bold paragraph.

### cumulus (this worktree, the ledger PR)

- `docs/plans/issue-619.md` — this plan.
- `docs/issues/m5/README.md` — tick the #619 line (`:523`) with the
  prose-swift PR number, in the PR that completes it.

## Order of Operations

0. **Find out which PR is second.** In the prose-swift worktree:
   `git fetch origin`, then
   `git cat-file -e origin/master:app/jobs/SyncStripeSubscriptionJob.swift`.
   If it exists, #460 has merged: merge `origin/master` into the branch
   and plan to do E1, E2 and E3 in step 6. If not, skip step 6 and write
   the "For #460" section in the PR body instead. Also pull the cumulus
   checkout the port builds against (`../cumulus`) if the coordinator
   allows it.

1. **`Membership+Ended.swift`.** `isEnded` as an exhaustive `switch`
   without `default`; `notEnded` as
   `Membership.where(.in(\.status, Status.allCases.filter { !$0.isEnded }))`.
   Verify: the app target builds.

2. **The controller.** Add `alreadyMember`; add the private helper; change
   `index` to:
   subscriber present and helper true gives `.member`; subscriber present
   gives `.confirmedSubscriber`; otherwise `.anyoneElse`. In `checkout`,
   after the `guard let subscriber` and before `stripeCustomerID(on:)`,
   return the redirect when the helper is true. Rename the enum case and
   update the view's `@case`. Verify: build; the existing suite passes
   except `checkoutPaidMember`.

   **Amended 2026-12-21 (build stage):** the build found that the shared
   helper `MembershipsTests.send(_:answers:headers:_:)` stores an `active`
   membership (`customerID: "cus_TestReader"`) for its reader. As a result,
   the `.checkout` cases of `refusedURL`, `mixedCaseHTTPS`, `stripeFailure`
   and `stripeFailureJSON` are refused before Stripe. Fix: store that
   membership as `status: .canceled` with the same customer id.
   `stripeCustomerID(on:)` reads any status and `portal` does not check
   status, so those tests keep pinning what they pin, for both actions.

3. **Tests** (Test Strategy). Replace `checkoutPaidMember`; add the rest.
   Verify: `swift test --filter MembershipsTests` through the gate
   wrapper, with MongoDB up.

4. **Mutant check, by hand, each reverted after.** The table in Test
   Strategy names the test that must fail for each. Run the suite once per
   mutant. A mutant that survives means a missing pin: add it before going
   on.

5. **README text.** Rewrite the "who gets which button" sentence to the
   table in decision 1 in prose, and add one paragraph after the checkout
   paragraph that says:
   - checkout refuses, with "You already have a membership." and no Stripe
     call, when the subscriber holds a membership that is not `canceled`;
   - this differs from Prose, which opens a second subscription;
   - what stored `incomplete` stands for;
   - what is not covered (the window before the webhook's job has run, and
     two tabs) and that Stripe's "Limit customers to one subscription"
     setting covers them (OD-D);
   - a stale status after a lost event is repaired by the daily sync
     within a day (true only once E2 is in; if #460 has not merged, write
     "cumulus#460's daily sync" as the README already does for the
     webhook).

6. **Only if #460 merged first:** E1 and E2 with their tests, and E3:
   replace #460's "no live keys until #619" warning with "Before live
   keys: turn on Stripe's 'Limit customers to one subscription'" (or drop
   the warning if OD-D is already recorded elsewhere in the section).

7. **Gates.** macOS `bin/check`, Linux `bin/linux-check`, `bin/demo-m1`,
   every Swift build and test run as
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd>`.
   MongoDB must be reachable; a run where a Mongo suite skipped does not
   count.

8. **PR body (prose-swift).** State: the gate results; the divergence from
   Prose; the per-status table; the owner decisions and their answers; the
   "For #460" section (E1, E2, E3) or the fact that this PR made them; the
   residual windows and OD-D. **Ledger PR (cumulus):** this plan and the
   tick at `docs/issues/m5/README.md:523`.

## Test Strategy

Swift Testing, in the existing suite `MembershipsTests`
(`Tests/AppTests/MembershipsTests.swift`), against the real MongoDB
database `prose_swift_memberships_test` through
`MembershipsTestDatabase.withApp`. The suite already skips cleanly when
MongoDB is absent. Stripe is `stubStripe(app)`: with no queued answer the
stub fails any request, so a refusal that wrongly called Stripe would
answer 502 as well as leave a recorded request. No test reaches Stripe and
no test reads a key from any `.env`.

Memberships are stored by hand with `MembershipsTestDatabase.membership`,
as #459's tests do. Nothing here needs #460.

**A shared argument type**, `Holding`, a `CaseIterable` enum with a
`testDescription`, one case per stored shape:

| Case | Stored for the reader | Page | Checkout |
| --- | --- | --- | --- |
| `none` | nothing | Subscribe | allowed |
| `canceled` | one `canceled`, with customer and subscription ids | Subscribe | allowed |
| `twoCanceled` | two `canceled` | Subscribe | allowed |
| `active` | `active`, with ids | Manage | refused |
| `trialing` | `trialing`, with ids | Manage | refused |
| `pastDue` | `past_due`, with ids | Manage | refused |
| `incomplete` | `incomplete`, with ids | Manage | refused |
| `complimentary` | `active`, no Stripe ids | Manage | refused |
| `canceledThenPastDue` | an older `canceled`, a newer `past_due` | Manage | refused |
| `pastDueThenCanceled` | an older `past_due`, a newer `canceled` | Manage | refused |

The last two are both orders on purpose: a predicate that looked only at
the newest membership would pass one and fail the other.

New and changed cases:

- **`pricingByMembership(holding:)`**, over `Holding.allCases`, with two
  synced tiers. Manage rows: the exact Manage link counted twice, no
  `<form id="checkout_`, no `/memberships/checkout`. Subscribe rows: the
  exact Subscribe button counted twice, no `/memberships/portal`. Every
  row: status 200, no "Sign in to subscribe", `stub.requests.isEmpty`.
  This covers the criterion "what the page shows" for each status.
  `pricingPaidMember` and `pricingSubscriber` stay as they are (they also
  pin the token field and the `data-turbo` attribute).
- **`checkoutRefused(holding:)`**, over the seven refused cases. The stub
  has **no** queued answer. The POST is `Self.checkout`, which posts the
  form fields straight to the route without loading the pricing page:
  that is the crafted request. Expect 303, `Location: /memberships`, the
  next `GET /memberships` contains `MembershipsController.alreadyMember`
  and the literal `You already have a membership.`, and
  `stub.requests.isEmpty`.
- **`checkoutAllowed(holding:)`**, over the three allowed cases, with one
  `checkout_session` fixture queued. Expect 303 to `Self.checkoutURL` and
  exactly one recorded request.
- **`checkoutPaidMember` is replaced** by the two above. Its title was "a
  paid member can still check out another tier, as in Prose". That is the
  behaviour this issue removes, so the change is the decision and not a
  regression. The PR body says so.
- **`checkoutRefusalOrder`**, one test, three assertions for a reader
  with an `active` membership: an unknown `tier_id` is still 404 (the
  tier is looked up first); a POST with no form token is still 422; with
  payments not configured the answer is still the gate's redirect to `/`.
  Each with `stub.requests.isEmpty`.
- **`checkoutLapsedMember`**, one test: a reader with an `active`
  membership whose subscriber is then unconfirmed gets the
  `signInRequired` alert, not `alreadyMember` (the cookie signs nobody
  in, so no membership is looked up for them).
- **`endedStatuses`**, one test with no database use:
  `Membership.Status.allCases.filter(\.isEnded) == [.canceled]`. With the
  exhaustive `switch`, a new status must be decided twice: once to
  compile and once here.
- **Unchanged and still needed:** `checkoutIgnoresOthersCustomer` stores
  another subscriber's `active` membership and expects this reader's
  checkout to go through. It is the pin that the query is scoped to the
  subscriber. `checkoutRequestReturning` (two `canceled` memberships)
  keeps pinning that a canceled reader's checkout names the old customer.

**Mutants (step 4).** Each must be killed by the named test:

| Mutant | Killed by |
| --- | --- |
| `notEnded` is `current` (only `active`, `trialing`) | `pricingByMembership` and `checkoutRefused` for `pastDue`, `incomplete` |
| the helper also needs `stripeSubscriptionID != nil` | both, for `complimentary` |
| the helper reads only the newest membership | both, for `pastDueThenCanceled` |
| the helper drops the `subscriberID` condition | `checkoutIgnoresOthersCustomer`; `checkoutAllowed(none)` when run after another test left nothing (so rely on the first) |
| the refusal moves after `createCheckoutSession` | `checkoutRefused`: a 502 and a recorded request |
| the refusal moves above the tier lookup | `checkoutRefusalOrder` (404) |
| `index` still reads `Current.viewer.value.isPaidMember` | `pricingByMembership` for `pastDue`, `incomplete` |
| `isEnded` is also true for `incomplete` | `endedStatuses`; both parameterised tests for `incomplete` |

No golden files change (no template-compiler behaviour). No generator
changes. If step 6 applies, #460's two tests change as E1 and E2 say; that
is the decision in OD-A and OD-B, not a regression.

## Manual Stripe test-mode steps

For the owner, after #460 is also merged (before that, no membership is
created by a checkout). Test mode only. Keys stay in the owner's `.env`;
nobody prints or copies them.

1. In the Stripe Dashboard (test mode), turn on "Limit customers to one
   subscription" under Settings, Checkout and Payment Links, and activate
   the customer portal with its login link, which that setting needs
   (OD-D).
2. Subscribe as a confirmed reader with a test card. Confirm the
   membership is `active` and `/memberships` shows "Manage subscription".
3. Make the subscription `past_due`: swap the customer's card for a test
   card that fails on charge and advance a test clock past the renewal
   (or use the Dashboard's test tools). Wait for the webhook. Confirm the
   stored status is `past_due`, the page still shows "Manage
   subscription", and a paid-only post is locked.
4. Crafted request: with the reader's cookies, POST
   `/memberships/checkout` with a valid form token and a real `tier_id`
   (the browser's developer tools, re-sending the form from a tab opened
   before step 2, is enough). Confirm the redirect to `/memberships`, the
   alert "You already have a membership.", and **no new Checkout Session**
   in the Dashboard's session list or request log.
5. Open the portal from the page, fix the card, pay the open invoice.
   Confirm the status returns to `active`.
6. Cancel the subscription in the portal and wait for it to end (or
   cancel immediately in the Dashboard). Confirm the stored status is
   `canceled`, the page shows "Subscribe", and a new checkout works and
   names the same customer.
7. Lost event (E2): stop the app or disable the endpoint, cancel a
   `past_due` subscription in the Dashboard, start the app, and run the
   daily sync job. Confirm the membership becomes `canceled` and
   "Subscribe" returns.
8. With step 1's setting on, open Checkout in two tabs as a reader with
   no membership, pay in one, then try the other. Confirm Stripe sends the
   second to the portal and does not open a second subscription.

Steps 3 and 8 depend on Stripe test tooling this plan did not try; if a
step cannot be done as written, say so in the PR and do not mark it done.

## Non-Goals

- **No Stripe read at checkout** (decision 4), and no new `StripeClient`
  method.
- **No new `Membership.Status` case** (`unpaid`, `paused`,
  `incompleteExpired`). #460 and #461 switch over the five; a sixth is a
  migration for stored documents and a change to both.
- **No change to `Membership.current`, `isPaidMember(on:)`, `Viewer` or
  the paywall.** `past_due` stays locked out of paid posts.
- **No edit to `Membership.swift` or `Subscriber+Billable.swift`**, not
  even a doc comment: #460 edits both.
- **No edit to `routes.swift`, `configure.swift` or
  `memberships_routes.swift`.** No route is added.
- **No tier change through Checkout** (upgrade or downgrade): a member who
  wants another tier uses the portal, if the owner configured it there.
  Out of scope by the issue.
- **No refund, merge or detection of subscriptions already duplicated.**
  Out of scope by the issue.
- **No rate limit on checkout or the portal.** That is #620.
- **No new copy, banner or button label** for `past_due` or `incomplete`
  readers (OD-F), and no change to what the portal answers a
  complimentary member.
- **No unique index or other database constraint** of "one live
  membership per subscriber". The webhook must be able to record a second
  subscription Stripe really made; hiding it would hide a double charge.
- **No change to the success page.**
- **No refactor of `Reader` into the view model or of the pricing page.**

## Risks

- **The lock-out is real until E1 and E2 land.** Between #619 merging and
  #460 merging nothing creates a membership, so nothing can go stale. The
  risk is #460 merging without E1 and E2 after #619 is in. The PR body's
  "For #460" section and OD-E are the control; the coordinator must carry
  them.
- **Merge order and three conflict spots.** `README.md` "Memberships"
  (both PRs), the status map and the sync query (whichever is second).
  `Subscriber+Billable.swift` is avoided on purpose.
- **"Stored `canceled` is trustworthy" depends on every writer.** It
  holds for #460's webhook and sync. #461's admin "cancel" must store
  `canceled` only after Stripe confirmed the cancellation
  (`cancelSubscription` returned), or an admin click can re-open
  "Subscribe" on a live subscription. Add that sentence to #461's issue
  when it is planned; nothing in #619 can enforce it.
- **The windows in "What this does not close"** stay open in app code.
  They rely on a Dashboard setting (OD-D) that no test covers.
- **One more query per pricing-page view** for a signed-in subscriber
  (indexed on `subscriberID`, an `exists`). `ResumeIdentity` already ran
  `isPaidMember(on:)` for the same request; the two are not merged, to
  keep `Viewer` untouched.
- **Stripe facts are read, not run.** The status table and the "Limit
  customers to one subscription" behaviour come from Stripe's docs on
  2026-12-21. Whether Stripe sends `customer.subscription.updated` when a
  subscription becomes `incomplete_expired` was not confirmed; E2 covers
  the case where it does not, within a day.
- **Stripe may add a status.** It maps to `incomplete`, which is "not
  ended": the reader is refused and sees "Manage subscription". That is
  the safe direction for money and it does not repair itself; a new
  status needs a person to decide it.
- **The port builds against `../cumulus`.** No cumulus source changes, so
  any cumulus master that builds prose-swift master works.

## Complexity Assessment

**high.** By size this is small: one new file of about twenty lines,
about fifteen changed lines in one controller, one word in a view, and
tests. By consequence it is not: the predicate decides whether a reader
is billed twice or locked out of paying, the endpoint must hold against a
crafted request, the right answer departs from Prose with no reference
behaviour to copy, and its safety depends on two edits in another PR that
is being built in parallel. The label should buy the review that
consequence needs (the mutant table run by hand, the per-status table
checked against Stripe's docs, and the cross-PR hand-off checked by the
coordinator), not more code.
