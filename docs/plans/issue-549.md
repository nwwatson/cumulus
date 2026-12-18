# Issue #549: prose-swift: Stripe create calls send no Idempotency-Key (orphan product/price on retried sync)

Planned 2026-12-18 against cumulus `9133460f` (origin/master) and prose-swift
`f9e5ef0` (origin/master, worktree `../prose-swift-549`, branch
`issue-549-idempotency`). Swift paths are relative to the prose-swift
worktree unless they start with `docs/`. I ran no build and no test: the
worktree has no `.build`, and the plan needs no probe that a build would
answer. The Stripe behaviour below is from Stripe's public docs, read on
2026-12-18 (`docs.stripe.com/api/idempotent_requests.md` and
`docs.stripe.com/error-low-level.md`); none of it was tried against Stripe.

**OD1 decided 2026-12-18 by the owner: the recommended answer (accept and
document the saved-error behaviour; no key rotation). Plan approved as written.**

## Where the work happens

- All code lands in **prose-swift**, in the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-549`. Do not edit
  or build in the main prose-swift checkout or in the shared cumulus
  checkout (`/Users/nwwatson/Projects/full-stack-vapor/cumulus`).
- The **cumulus** side is a docs-only ledger PR from the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/m5-flaky-tests-e10a08`
  (branch `issue-549-idempotency`): this plan, the M5 checklist tick, and a
  dated amendment note on ADR 0083. Its body says `Closes #549`.
- prose-swift's `Package.swift` resolves cumulus at `../cumulus`, which is
  the shared checkout. A build reads it and writes nothing there. This
  change uses no cumulus API that #458 did not already use. Do not change
  `Package.swift`. If the coordinator's rule against reading the shared
  checkout also covers a build's read of it, ask the coordinator how to
  build before step 1.

## Understanding

`StripeClient` (`app/services/Stripe/StripeClient.swift`, cumulus ADR 0083)
has four `POST` calls: `createProduct`, `createPrice`,
`createCheckoutSession` and `createPortalSession`. None sends an
`Idempotency-Key`. Only the first two have a caller:
`SyncMembershipTierJob.perform` (`app/jobs/SyncMembershipTierJob.swift:42`
and `:51`). The two session calls have no caller yet (#459 ports them).

**How the job is retried.** `SyncMembershipTierJob` uses the queue's
defaults (`Sources/CumulusQueue/Job.swift`): five attempts, with waits of
3, 18, 83 and 258 seconds. A thrown `StripeError` is retried. After the
fifth failure the tier stays unsynced until an admin saves it again
(`MembershipTier.enqueueStripeSync`). All five attempts fall well inside
Stripe's 24-hour key lifetime.

**The fault.** The job creates the product, stores its id, then creates the
price and stores its id. If Stripe makes the object but the answer is lost
(a timeout or a dropped connection, `StripeError.transport`), no id is
stored and the retry makes a second object. The job's own doc comment and
the README already say so.

**What the issue asks for.** The two create calls the job makes send an
`Idempotency-Key` that is the same on every retry of the same create, so
Stripe answers the retry with the object it already made. A test on the
stubbed `Client` pins the header and that it does not change across a
retry.

**This is not a port of Prose behaviour.** The issue is labelled
`area:port` and names no Prose file. Prose's job
(`prose-rails/app/jobs/sync_membership_tier_job.rb`) and service
(`app/services/payment_service/stripe.rb:40-53`) pass no idempotency key
and the job has no `retry_on`. I read both. There is nothing in Prose to
port here; the fix exists because the port retries and Prose does not. I
planned against the Swift files instead of stopping.

### Stripe's rules that shape the key (from its docs)

1. Stripe saves the status and body of the first request made with a key,
   once the endpoint has started to run, and answers every later request
   with that key from the saved copy. Keys live at least 24 hours.
2. The same key with **different parameters** is refused with an error.
   That refusal repeats for as long as the key lives.
3. **Saved answers include errors.** A `500`, or a `4xx` raised after the
   endpoint started, is replayed to every retry. Errors raised before the
   endpoint starts (invalid parameters, a bad API key, rate limiting, a
   `409` for a request still running with the same key) are not saved.
4. Stripe's guidance after a `500`: the outcome is unknown, so do not retry
   with a new key until it is resolved by hand.
5. A replayed answer carries the header `Idempotent-Replayed: true`.
6. Keys are at most 255 characters and should hold no personal data.

### The key (decided)

```
<scope>-<SHA-256, lower-case hex, of "POST <path>\n<form body bytes>">
```

- `scope` is `membership-tier-<the tier id's 24 hex characters>`.
- `path` is the path below `/v1`: `/products` or `/prices`.
- The form body is `StripeForm.encoded`, the exact bytes sent.
- Example length: 16 + 24 + 1 + 64 = 105 characters.

Why each part is there:

- **The tier id** makes two tiers with the same name and price distinct.
- **Nothing per attempt.** `JobContext.attempt`, the clock and random
  values are all left out, so every retry of one job, and a second job for
  the same unchanged tier, send the same key.
- **The body digest answers the issue's collision question.** A key made
  only of the tier id and the kind of object collides wrongly in two cases
  that can really happen:
  - *Price.* `storeStripePriceID` refuses to store a price when an admin
    changed the tier's price, currency or interval during the call
    (`SyncMembershipTierJobTests.priceEditedDuringSync` covers it). The
    admin's save enqueues a new sync with a new amount. With a
    tier-and-kind key that request repeats the first key with different
    parameters. Stripe refuses it (rule 2), and the tier cannot sync for a
    day.
  - *Product.* The tier's name and description can be edited at any time.
    An edit between a lost answer and the retry has the same effect.

  With the digest, a changed body is a new key and a new create. The same
  body is always the same key. So rule 2's refusal cannot happen: the key
  and the bytes change together.
- **The path** is in the digest so a product key and a price key for one
  tier can never be equal. (I did not check what Stripe does with one key
  on two endpoints. The path makes the question moot.)
- **A digest, not the values.** The tier's name and description never
  appear in the key (rule 6). The tier id is not personal data.
- A stored attempt or version number on the tier was considered and
  rejected: it needs a new field, a `readonlyFields` entry and one more
  conditional write per create, and the digest already separates every
  case where the create is really a different one.

The client builds the key, not the caller. The caller passes only the
scope. That way no caller can pair a key with bytes it was not made from.

### What this fixes, and what it leaves

- **Fixed.** A lost answer, then a retry within 24 hours with the tier
  unchanged: Stripe returns the first object and its id is stored.
- **Also fixed.** Two jobs for the same tier running at once (two quick
  saves, two workers) used to make two products. Now the second request
  gets Stripe's `409` (not saved, rule 3), the job throws, and its retry
  receives the first product.
- **Left.** A lost answer followed by an edit to the values sent leaves
  the first object unused. So does the existing refused-price case
  (`storeStripePriceID` returning `false`). So does a retry more than 24
  hours later. Cleaning up is out of scope in the issue.

### OD1 (owner decision): a saved Stripe error stays for 24 hours

Rule 3 changes how the job behaves on a Stripe `500`. Today each of the
five attempts is a fresh request, so a passing Stripe fault heals on the
next attempt. With a stable key, a `500` that Stripe saved is replayed to
attempts two to five and to every later save of the unchanged tier, until
the key expires. The tier shows "Syncing…" for that time. For a product,
the admin can get a new key by changing the name or description. For a
price there is no such step short of waiting a day and saving again.

- **Recommended, and what this plan builds: accept it.** It is what
  Stripe's guidance asks for (rule 4), it is the smallest change, and it
  never makes a duplicate. The job's doc comment and the README say what
  happens and how to recover.
- **Alternative: rotate past a replayed error.** When an answer is not
  2xx and carries `Idempotent-Replayed: true`, send again with the key
  plus a counter (`-1`, `-2`, up to four), stopping at the first answer
  that is not a replayed error. It needs no stored state and keeps today's
  recovery from a `500`. It goes against rule 4: a `500` may have made the
  object, and the rotated request then makes a second one. That duplicate
  is an unused product or price, not a charge. It adds a loop to `send`,
  two more tests, and makes the issue `medium`.

If the owner picks the alternative, steps 2 and 5 grow as that bullet
describes; nothing else in the plan changes.

## Milestone

M5, track D (wave 4, "money"). The Prose need is the membership tier sync
ported by #458: a tier's Stripe product and price are what readers buy in
#459, and a duplicate product or price in the owner's Stripe account is a
fault the port's retry introduced.

## ADR Coverage

**No new app-developer-facing API in cumulus.** The change is prose-swift
app code. ADR 0083 settled that Stripe is app code.

**One ADR concern.** ADR 0083 states the opposite of this change, in
"The surface (prose-swift)": "No idempotency key and no retry: Prose has
neither, and the jobs that call this are already safe to run twice". Its
decision 6 says tests pin "the three headers", and its "Out of scope" list
names idempotency keys. The reason given is the thing #549 found to be
false for a lost answer.

Accepted ADRs are not rewritten. The plan adds a **dated in-place
amendment note** to ADR 0083, in the form ADR 0040 already uses
(`*Amended 2026-12-09 …*`). It does not take a new ADR number: no decision
is reversed, no dependency is added, and the design question (how the key
is made) is app code recorded in this plan and in `StripeClient`'s doc
comment. If the owner wants a separate record instead, the next free
number is 0092 (check `ls docs/adr` at commit time) and it `extends` 0083.

**No framework gap.** Vapor's `ClientRequest` takes any header, and
`StripeClient.send` already sets three. SHA-256 comes from `Crypto`, which
`import Vapor` already gives the app (`app/models/ApiToken.swift` uses
`SHA256.hash(data:).hex` the same way). `JobContext` has no job id, and the
chosen key does not need one.

## Files to Touch

### prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-549`)

- `app/services/Stripe/StripeClient.swift` — `createProduct` and
  `createPrice` gain a required `idempotencyScope: String` parameter; a new
  `static func idempotencyKey(scope:path:body:)`; `send` takes an optional
  scope and adds the `Idempotency-Key` header when it has one; the type's
  doc comment gains a short "Idempotency" section (the key's form, which
  calls send it and why the session calls do not, rule 3's consequence).
- `app/models/MembershipTier+Syncable.swift` — a computed
  `stripeIdempotencyScope` (`"membership-tier-" + id.hexString`), so the
  scope's spelling lives in one place beside the other sync rules.
- `app/jobs/SyncMembershipTierJob.swift` — pass
  `idempotencyScope: tier.stripeIdempotencyScope` to both calls; rewrite
  the doc comment's lost-answer sentence and the "(cumulus#549)" sentence
  to say what is true now.
- `Tests/AppTests/StripeClientTests.swift` — the three existing
  `createProduct`/`createPrice` call sites pass a scope; `expectOne` pins
  the `Idempotency-Key` header (a value, or absent); new tests for the
  key's exact form and for what changes it.
- `Tests/AppTests/SyncMembershipTierJobTests.swift` — new tests: a retry
  after a lost product answer, a retry after a lost price answer, a new key
  for an edited price; two existing tests gain a header assertion.
- `README.md` — the "The Stripe sync" paragraphs (about lines 692-709):
  what a retry does now, what a saved Stripe error does, and the reworded
  unused-price sentence.

`Tests/AppTests/Support/StubClient.swift` does not change: it already
records headers and already has `.failure` for a lost answer.

### cumulus (`.claude/worktrees/m5-flaky-tests-e10a08`, docs only)

- `docs/plans/issue-549.md` — this plan.
- `docs/issues/m5/README.md` — tick the `#549` box (line 518) and append
  the prose-swift PR, in the form its neighbours use
  (`— nwwatson/prose-swift#<n>`).
- `docs/adr/0083-stripe-integration-is-app-code.md` — one dated amendment
  note after the "No idempotency key and no retry" bullet, and one after
  "the three headers" in decision 6. Nothing else in the ADR changes.

## Order of Operations

1. **Baseline.** In the prose-swift worktree, confirm `git status` is clean
   on `issue-549-idempotency` at `f9e5ef0` or later. Start a Mongo
   container of your own for the gated suites (see Test Strategy) and run
   `swift test --filter "Stripe"` and
   `swift test --filter SyncMembershipTierJobTests` to see them pass before
   any edit.

2. **The key and the header** (`StripeClient.swift`).
   - Add
     `static func idempotencyKey(scope: String, path: String, body: String) -> String`
     returning `scope + "-" + SHA256.hash(data: Data("POST \(path)\n\(body)".utf8)).hex`.
     It is `static` and not private so the tests can pin it.
   - Give the private `send` a `scope: String?` parameter with no default,
     so each of its six callers states its choice. When `scope` and `form`
     are both present, add `Idempotency-Key` with the key made from the
     scope, `path` and `form.encoded`. Encode the form once and use the
     same string for the key and the body.
   - `createProduct(name:description:idempotencyScope:)` and
     `createPrice(product:unitAmount:currency:interval:idempotencyScope:)`
     pass their scope. The parameter has no default: a caller that creates
     a product or price must say what the create belongs to.
   - `createCheckoutSession`, `createPortalSession`, `subscription` and
     `cancelSubscription` pass `nil`. Signatures unchanged.
   - Do not change `StripeError`, `answer(_:from:)` or the timeout.
   - Verify: `swift build` fails only at the call sites steps 3 and 5 fix.

3. **The job** (`MembershipTier+Syncable.swift`,
   `SyncMembershipTierJob.swift`). Add `stripeIdempotencyScope` and pass it
   to both calls. The second call runs on the re-read tier, which has the
   same id, so the scope is the same. Verify: `swift build` builds `App`.

4. **Doc comments.**
   - `StripeClient`: add the "Idempotency" section. Keep "The six answers"
     as six; they mirror ADR 0083's decisions.
   - `SyncMembershipTierJob`: replace "If Stripe made a product whose
     answer was lost, the retry makes another and the first is left unused,
     as a re-save does in Prose." with the new behaviour: both creates send
     a key made from the tier id and the request, so a retry of the same
     request gets the object Stripe already made; a saved Stripe error is
     replayed until the key expires (at least 24 hours). Replace "The
     unused price is left in Stripe (cumulus#549)." with a sentence that
     does not point at #549 as a future fix: the unused price stays in
     Stripe, and removing it is not done.
   - Use `///` and name the Rails analogue where one exists (there is none
     for the key: say Prose sends none).

5. **Tests** (both test files; cases under Test Strategy). Verify with the
   two filters from step 1.

6. **README.** Update the sync paragraphs to match step 4. State the
   recovery for a saved error plainly: the badge stays; saving again after
   a day syncs the tier.

7. **Gate.** `swift format --in-place --recursive app Tests`, then
   `bin/check` in the prose-swift worktree with `CUMULUS_TEST_MONGO_URL`
   pointing at your own container, so the Mongo suites run and do not skip.
   Do not set `STRIPE_TEST_SECRET_KEY`. Commit (imperative subject; body
   says M5 and cumulus#549), push, open the prose-swift PR. Its body gives
   the `bin/check` result and says no test reaches Stripe.

8. **Cumulus ledger PR** (docs only, from the cumulus worktree).
   - Add the two amendment notes to ADR 0083. Suggested text for the first:
     `*Amended 2026-12-18 (#549): `createProduct` and `createPrice` now
     send an `Idempotency-Key` made of the tier's id and a SHA-256 of the
     request, so a queue retry after a lost answer gets the object Stripe
     already made. "Safe to run twice" did not hold for a lost answer. The
     session calls still send none. See docs/plans/issue-549.md.*`
     For the second: `*Amended 2026-12-18 (#549): and `Idempotency-Key` on
     the two create calls.*` Use the commit date if it differs.
   - Tick `#549` in `docs/issues/m5/README.md` with the prose-swift PR
     number.
   - Stage the three paths by name. Run `bin/check`; every changed path is
     under `docs/`, so it takes the docs-only fast path. Say so in the PR
     body, with `Closes #549`.
   - Merge order: the prose-swift PR first, then this one.

## Test Strategy

Swift Testing only. Every request goes to `StubClient` through
`stubStripe(_:answers:)`; with its queue empty the stub fails the request,
so nothing can reach Stripe. The one opt-in live test
(`StripeLiveTests.missingSubscription`) is a `GET`, is not touched, and
must stay disabled in every run for this issue.

**Mongo.** `SyncMembershipTierJobTests` is Mongo-gated and uses the
database `prose_swift_membership_tier_sync_test`. Run the gated suites
against a container the implementer starts and removes, not a shared
mongod, for example
`docker run -d --rm --name prose-549-mongo -p 127.0.0.1:27549:27017 mongo:8`
with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27549/prose_swift_test`.
Stop only that container when done. The suite already carries
`.testDatabases` and skips cleanly without Mongo; the new tests live in
it and inherit both.

**What the stub can and cannot prove.** It proves the request the port
sends: the header is there and is byte-equal on the retry. It cannot prove
that Stripe then returns the first object; that is Stripe's documented
behaviour. Say this in the test suite's doc comment.

### `StripeRequestsTests` ("Stripe requests", no database)

- **Changed, not a regression:** the three existing calls to
  `createProduct` and the one to `createPrice` pass
  `idempotencyScope: "tier-1"`. The signature gained a required parameter.
- **Changed:** `expectOne` gains `idempotencyKey: String? = nil` and
  expects `request.headers["Idempotency-Key"]` to be `[key]`, or empty for
  `nil`. Every existing session, read and cancel test then pins that it
  sends no key, with no new test.
- **New, "createProduct sends the scope and a digest of the request as its
  Idempotency-Key":** `createProduct(name: "Gold", description: nil,
  idempotencyScope: "tier-1")` sends
  `tier-1-5c915319e747010a9f5a3e7e5da73585f106de6328c2292f41628eb4c0c65b42`.
  The digest is of `POST /products\nname=Gold`, computed with `shasum -a
  256` and written as a literal, so the test does not repeat the code it
  checks.
- **New, the same for `createPrice`:** product `prod_TestGold`, amount
  500, `usd`, `.year`, scope `tier-1` sends
  `tier-1-94302daf1b8a5a29ee53b5886f1b9d68ced1034c5583731a7d1cf67b46f6c9ae`
  (digest of `POST /prices\n` followed by the body the existing
  `createPrice` test pins).
- **New, "the key is the same for the same create and differs for another
  scope or another body":** four `createProduct` calls on one stub (same
  call twice, then another scope, then another name). Keys 0 and 1 are
  equal; 2 and 3 each differ from 0.

### `SyncMembershipTierJobTests` ("Sync membership tier job", Mongo-gated)

Use the suite's existing idiom: `Self.start()`,
`performEnqueued(at: start)` inside `#expect(throws: StripeError.self)`,
then `performEnqueued(at: start.addingTimeInterval(3))`. A lost answer is
`.failure(LostAnswer())` with a local `struct LostAnswer: Error {}`.

- **New, "a retry after a lost product answer sends the same
  Idempotency-Key":** answers `[.failure, product, price]`. After the
  first drain the tier has no product id. After the second, the request
  paths are `/v1/products`, `/v1/products`, `/v1/prices`; the two product
  requests have equal, non-empty `Idempotency-Key` headers and equal
  bodies; the key starts with `membership-tier-<tier hex>-`; both ids are
  stored. This is the issue's second acceptance criterion.
- **New, "a retry after a lost price answer sends the same
  Idempotency-Key":** answers `[product, .failure, price]`. Paths are
  `/v1/products`, `/v1/prices`, `/v1/prices`; the two price keys are equal
  and differ from the product key; one product request only.
- **New, "a price for an edited tier gets its own key":** the setup of
  `priceEditedDuringSync` (the `.during` edit to 2000), then
  `stub.enqueue(try .fixture("price"))`, enqueue the job again and drain.
  The two price requests carry `unit_amount=1000` and `unit_amount=2000`
  and different keys. This pins the body digest.
- **Added assertions, not regressions:** `fullSync` expects a non-empty
  `Idempotency-Key` on both requests; `retryAfterFailedPrice` expects its
  two price requests to carry equal keys. That test's stub answers a `500`
  and then a success under one key, which Stripe would do only for a `500`
  raised before the endpoint ran; leave the test's flow as it is.

### Mutants the tests must kill

Check each by hand once, then restore:

| Mutant | Killed by |
| --- | --- |
| header not sent | every new test |
| key includes `job.attempt` or a UUID | both lost-answer tests |
| key omits the body digest | edited-tier test; "differs for another body" |
| scope omits the tier id | lost-product test's prefix pin |
| digest omits the path | the two literal-vector tests |

No golden files, generators or framework tests are involved.

## Non-Goals

- **No key on `createCheckoutSession` or `createPortalSession`.** They
  have no caller, and no retry wraps them. What makes one checkout "the
  same" as another is #459's decision. An unused session expires by itself
  and is not a catalogue object. #459's plan should decide this; do not
  guess a scope here.
- **No rotation past a saved error, no `UnretryableError` for a replayed
  answer, no reading of `Idempotent-Replayed` or `Stripe-Should-Retry`**
  (unless the owner picks OD1's alternative).
- **No retry inside `StripeClient`.** The queue retries.
- **No cleanup of unused products or prices,** and no call to archive
  them. The issue excludes it.
- **No new field on `MembershipTier`,** no stored key or attempt counter,
  no index change.
- **No change to `StubClient`, `StripeError`, the pinned API version, the
  timeout, `storeStripeProductID` or `storeStripePriceID`.**
- **No cumulus source change and no new ADR number.** No `Package.swift`
  change in either repo.
- **No rewrite of ADR 0083's body.** Only the two dated notes.

## Risks

- **A saved Stripe error blocks the sync for a day (OD1).** This is a
  behaviour change from today on a Stripe `500`. It is documented, not
  mitigated. If the owner does not answer, build the recommended form.
- **Stripe's behaviour is read, not tried.** No test-mode key was used.
  The stub pins the port's side only.
- **The key lifetime is "at least 24 hours".** A re-save after that
  creates anew; a lost object from a day earlier stays unused.
- **The body bytes are part of the key.** Any later change to how
  `createProduct` or `createPrice` builds its form (order, a new field,
  the escaping) changes every key. That is harmless at deploy time unless
  a job is between a lost answer and its retry. Say so in the
  `idempotencyKey` doc comment.
- **Security.** The key is sent only to Stripe, inside TLS, beside the
  secret key. It holds the tier's id and a digest; it never holds the
  secret key, an email address, or the tier's name or description. It is
  not logged, and `StripeError` carries no headers. SHA-256 here separates
  requests; it is not protecting a secret. Neither call moves money.
- **Required parameter.** Any branch that calls `createProduct` or
  `createPrice` (none found on `f9e5ef0` besides the job and the tests)
  stops compiling until it passes a scope. That is intended.
- **The build reads the shared cumulus checkout** through `../cumulus`.
  See "Where the work happens".

## Complexity Assessment

low — two small source edits, one computed property, tests on an existing
stub and docs; it stays low only with OD1's recommended answer, and becomes
medium if the owner picks rotation.

## Amendment 2026-12-18: review fixes (owner-approved)

The review on nwwatson/prose-swift#78 found nothing blocking. The owner
asked for its three non-blocking findings to be fixed before merge:

1. **N1, prose-swift `README.md` (sync paragraph, "The badge stays; …").**
   The recovery after a saved `500` depends on which create failed. For the
   product: change the tier's name or description, or save it again after
   a day. For the price: change its price, currency or interval, or save
   it again after a day. Say both. Check that the doc comment on
   `SyncMembershipTierJob` and the "Idempotency" section of
   `StripeClient` do not give the wrong recovery either.
2. **N2, cumulus `docs/adr/0083-stripe-integration-is-app-code.md`, "Out of
   scope".** Add a dated italic note after the bullet that lists
   "idempotency keys", in the same form as the other two notes:
   *Amended 2026-12-18 (#549): the two create calls now send one; see
   above.* Do not rewrite the accepted text.
3. **N3, prose-swift `Tests/AppTests/SyncMembershipTierJobTests.swift`,
   `retryAfterLostPrice`.** Pin that the price create's key starts with
   `"membership-tier-" + <the tier's id hex> + "-"`, as
   `retryAfterLostProduct` does for the product. A constant scope in the
   job must then fail this test.

The nit about duplicated tests in `StripeClientTests` is left as is.
Re-run all three gates on the new head.
