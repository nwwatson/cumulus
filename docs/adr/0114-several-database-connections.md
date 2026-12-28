# 0114 — An app opens several database connections, and each operation takes the least busy one

**Status:** accepted · 2026-12-28 ·
extends 0013 §10 and §12 (`req.db`, `db.mongo`)

Milestone M6. The owner asked for this record on 2026-12-28, after a
performance review, and accepted it the same day with a default of eight.

## Pulling need

An app has one connection to MongoDB, and every query of every request and job
goes through it. MongoDB answers the commands of one connection one at a time.
So while one slow query runs, every other visitor waits for it.

Cumulus apps have slow queries. `.contains(\.title, search)` reads a whole
collection, because no index serves it (ADR 0059). `count(groupedBy:)` reads
every match. A job that walks all subscribers shares the connection with the
pages. The Configuring and Deploying guides (M6) would have to tell readers
that one admin's search holds up the public site.

Prose on Rails does not have this problem: `config/database.yml` gives each
process five connections by default.

Measured with a throwaway version of this design: 16 clients look up one
document by id, over and over, beside one client that repeats a 500 ms query.

| Most connections allowed | Lookups per second | Median wait |
|---|---|---|
| 1 (today) | 31 | 519 ms |
| 2 | 13,876 | 0.5 ms |
| 4 | 20,840 | 0.4 ms |
| 8 | 21,187 | 0.5 ms |
| 16 | 16,469 | 0.7 ms |

The finished code gave the same picture in two runs each: 32 lookups a second
with a limit of 1, and 20,240 and 22,936 with 8.

With no slow query the gain is small: 64 clients got 29,818 lookups a second
through one connection and 38,962 through eight. One client alone sees no
difference. (Release build, MongoDB in Docker on the same Mac, other work
running; one run each.)

## What an app developer writes

Nothing changes in controllers, models or jobs:

```swift
func index(_ req: Request) async throws -> Rendered<Newsletters.IndexPage> {
    let newsletters = try await Newsletter.where(.contains(\.title, search, caseSensitive: false))
        .all(on: req.db)      // slow, and no other request waits for it
    …
}
```

One optional setting, before `connect()`:

```swift
// app/config/configure.swift
app.cumulus.database.maxConnections = 16   // the default is 8
try await app.cumulus.database.connect()
```

**Rails analogue:** `max_connections` in `config/database.yml`.

**Divergence:** in Rails a thread takes a connection for itself, and waits (then
gets `ConnectionTimeoutError`) when all are taken. Here a connection is shared:
an operation takes the one with the fewest operations in progress and never
waits for a free one. There is no timeout to tune and no new error. No macro or
other compile-time machinery is involved.

## Decisions

1. **`app.cumulus.database.maxConnections: Int`, default 8.** It is per
   process. Up to seven slow operations can then run at once without holding up
   the rest. A value below 1, or setting it after `connect()`, stops the app at
   startup with a message (ADR 0112's rule). `1` gives today's behaviour.
2. **Each operation takes the least busy connection** and gives it back when it
   has its last result. An operation is one terminal (`all`, `first`, `create`,
   `updateAll`, one batch of `each`), including every round trip of its cursor.
   One action's queries may use different connections.
3. **Connections open when they are needed.** `connect()` opens one, as today.
   When an operation finds every open connection busy and the limit is not
   reached, one more is opened in the background, one at a time. The operation
   does not wait for it: it goes to the least busy connection. If opening
   fails, a warning is logged and the next try is a second later. Connections
   stay open until the app stops. Opening one took 1.5 ms.
4. **Each connection is a `MongoCluster` of its own.** The driver's cluster
   keeps a single connection and ignores its own `maximumNumberOfConnections`
   (MongoKitten 7.16.3). It does reconnect, follow a replica set's primary and
   check the server every 10 seconds, so Cumulus keeps using it for all of
   that and writes none of it again. They share NIO's threads instead of
   starting one each.
5. **A connection that has just failed is chosen last.** An operation on a
   broken connection fails at once, so the broken one would always look least
   busy and draw every request. After a connection error (not a refused query)
   it is passed over for one second, unless all of them are failing. The
   operation's error reaches the caller as today; nothing is retried, because
   a write may have been stored.
   *Amended 2026-12-28 (concurrency review): one error is. When MongoDB drops
   its connections, by a restart or a new primary, the first operation makes a
   cluster reconnect and those beside it get `noAvailableHosts` at once: of 80
   lookups sent just after a drop, 20 at a time, 33 failed. The driver throws
   that reason only while it looks for a connection, so nothing was sent and
   a write is safe to repeat. `run` waits 250 ms and tries once more. While
   MongoDB is down, a request therefore fails a quarter of a second later.
   Rejected: more tries (a page would wait longer to say the same), and a
   retry after a lost reply (the write may be stored).*
6. **`db.mongo` stays, and is always the first connection.** What an app runs
   through the escape hatch is not counted and does not spread. Inside Cumulus
   nothing uses `db.mongo` any more: operations go through a package-level
   `db.run { mongo in … }`, and `DriverBoundaryTests` gets a scan that keeps
   it so.
7. **`ping()` takes the least busy connection.** `/up` then no longer waits
   behind a slow query, which could make a health check restart a working app.
8. **Stopping closes them all,** one still being opened included.

## What stays true

- **A write is visible to the next query.** `await` returns when MongoDB has
  confirmed the write, and every connection reads from the same server (the
  primary, in a replica set). Two operations started at the same time
  (`async let`) have no order between them. Today they happen to run in the
  order they were sent.
- **Atomic claims stay atomic.** A job claim, a rate limit and a conditional
  `updateAll` are one command each, decided by the server. Two app processes
  already run them over separate connections.
- **Transactions are not affected.** Cumulus has none.

## Costs

- MongoDB holds up to eight connections for each app process instead of one.
  On a hosted plan with a connection limit, that times the number of processes
  must fit.
- Memory, measured with the finished code: seven more idle connections took
  about 1 MB in the app, and 80 took about 13 MB in MongoDB.
- The first operations of a burst can still wait behind a slow one, until the
  second connection is open.
- **This does not make a slow query fast,** and does not help when MongoDB
  itself is out of processor or disk.
- **Recovery after MongoDB restarts is not reliably better.** With the server
  restarted under load, one and eight connections both took about 28 seconds
  to recover in two rounds. In a third, one took 24 seconds and eight
  recovered at once. The wait is the driver's 30-second query timeout: Docker
  Desktop accepted connections before MongoDB answered, and the driver waited
  for a reply. A deadline on connecting is a separate change.

## Rejected

- **Taking turns (round robin).** With eight connections every eighth lookup
  still lands behind the slow query, and soon all clients wait there: 246
  lookups a second in the same test.
- **A connection per operation, as Rails does.** It needs a queue, a timeout
  and an error for a full pool, and one connection can carry many quick
  operations at once.
- **Opening all of them in `connect()`.** Simpler, but every test that boots an
  app, `db prepare` and `routes` would open eight to use one.
- **A `maxConnections` parameter in `MONGO_URL`.** The driver parses that name
  but MongoDB calls it `maxPoolSize`, and an app would have two places to look.
- **Separate connections for pages and jobs.** More to configure, and a slow
  page still holds up the other pages.
- **Fixing the pool in the driver.** It would be the best place, but it is not
  ours, and Cumulus would wait for a release.

## What the implementation touches

- `CumulusData`: a new package-level `ConnectionPool`; `Database` (holds it,
  `run`, `ping`, `close`); `DatabaseConfiguration` (`maxConnections`); every
  terminal, `insert`, `create`, `save`, `attach`, validation, rate limits and
  the index preparer, from `db.mongo` to `db.run`.
- `CumulusQueue`: `JobStore` and `RecurringStore`, the same change.
- No new dependency, no change to stored data, nothing to run on deploy.
- Tests against a real MongoDB: a lookup finishes while a slow query runs; the
  limit holds; one connection is opened when nothing overlaps; a failed one is
  passed over and used again later; a connection closed by the server is
  replaced; stopping closes all. The timings above are repeated with the real
  code.
- Docs: ADR 0013 §12's note on `db.mongo`, the conventions skill, and the
  Configuring guide when it is written.
