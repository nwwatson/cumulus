# 0112 — Mistakes in a query or a write throw; only startup mistakes stop the server

**Status:** accepted · 2026-12-27 · extends 0111 · amends 0016 §3 (`text`
without a text index), 0030 and 0073 decision 6 (validation rules), 0046 §1–§3,
0062 decision 3 and 0094 (a model that is not registered), 0066 §2 and 0100
(where each says "traps")

Issue #697, milestone M6. The owner approved fixing these on 2026-12-27, after
#694.

## Pulling need

ADR 0111 made a query on a field that isn't stored fail its own request. The
same kind of mistake elsewhere in CumulusData still stopped the server, and the
guides have to warn about them. Two of them can depend on what a visitor sends:
a batch size, and a value that does not encode as BSON.

## What an app developer writes

Nothing changes:

```swift
try await Post.sort(\.createdAt).limit(10).deleteAll(on: db)
// throws InvalidQuery: Post: deleteAll cannot honour skip or limit; remove them from the query.

for try await batch in Post.live.batches(of: size, on: db) { … }
// the first step throws when size is 0

static var validations: [ValidationRule<Post>] { [.presence(\.shout)] }   // a computed property
// create and save throw UnqueryableField; nothing is written
```

**Rails analogue:** an exception in the action (`ArgumentError`,
`ActiveRecord::StatementInvalid`, `NoMethodError` for `validates` on a missing
attribute) that answers one request with a 500. **Divergence:** Rails validates
any method, a computed one too. Here a rule's field must be stored, because its
errors are kept by stored path (ADR 0026 §3).

## The rule

A mistake that is met while answering a request or running a job throws. A
mistake in what the app declares once, and that starting the app or `db
prepare` meets first, may stop the process: nobody is being served yet.

## Decisions

1. **`InvalidQuery<M>` is one typed error with a `reason`:** `skip` or `limit`
   with `updateAll`, `deleteAll`, `batches` or `each`; a batch size that is not
   positive; a change to `_id`; overlapping changes; `text` without a text
   index; a value that does not encode.
2. **It travels as in ADR 0111.** Where the call cannot throw (`text`,
   `batches`, a condition), the query carries the problem and running it
   throws. `batches` and `each` throw at the first step of the loop.
3. **Nothing is written first.** Every check runs before a command is sent.
4. **A validation rule on a field that isn't stored, or is encrypted, throws
   `UnqueryableField` from `create` and `save`.** So does `errors.add` in a
   custom rule, once the rules have run: an error that has no field to go on
   must not pass as no error. Reading `errors[\.shout]` gives `[]`.
5. **`save`, `attach` and `purge` throw for a bad `readonlyFields`** on a model
   left out of `app.cumulus.models`. A registered model still stops the app at
   boot (ADR 0062).
6. **`EncryptedString(_:for:of:with:)` and `decrypt` throw `UnqueryableField`**
   for a KeyPath that isn't a stored field. Both already threw other errors.

## What still stops the process

- A bad `Index` declaration, a bad `readonlyFields` on a registered model, and
  recurring job times: startup.
- `req.db` and the queue before `connect()`: startup, and `req.db` is a
  property that cannot throw.
- `Current.signedInUser`, and any `RequestLocal` without a default, read where
  it has no value: the same reason (ADR 0104).
- Framework calls that take a constant, such as an empty key purpose or stream
  name.

## Rejected

- **Checking `validations` at boot, like `readonlyFields`.** It would stop a
  whole site from starting for one rule on one form. The first `create` in
  development or in a test already shows the mistake.
- **Ignoring `limit`, or honouring it with a read first.** ADR 0046 and 0100
  rejected both; only how the refusal is delivered changes.
