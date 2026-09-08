# 0001 — Own ODM on MongoKitten; no Fluent

**Status:** accepted · 2026-09-02

Cumulus's model layer (CumulusData) is built directly on MongoKitten. Fluent is
not a dependency in any form, including fluent-mongo-driver.

**Why.** Fluent's API is SQL-shaped: embedded documents and aggregation
pipelines are second-class, and its property-wrapper, EventLoopFuture-era
design fights Swift 6 strict concurrency. Cumulus is Mongo-native by decision
(single datastore: app + MongoDB and nothing else), so the abstraction buys
nothing and costs the document model.

**Consequences.** We own validations, callbacks, scopes, dirty tracking, and
the migration story (index diffs + ordered data migrations). MongoKitten is a
single-maintainer dependency; CumulusData isolates it, and mongo-swift-driver
is the identified fallback. A SQL adapter, if ever, is a future extraction —
not a present constraint on the API.
