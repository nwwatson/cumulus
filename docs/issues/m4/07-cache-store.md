---
title: "Cache: the Mongo-backed cache store — `fetch(key, expiresIn:)`, write, delete, TTL (per the ADR from draft 02)"
labels: [complexity:high, area:queue, kind:feature]
depends_on: [02-design-cache-store-and-fragment-caching]
---
## Milestone & why now
M4. This implements the store half of draft 02's ADR (PRD §4.5: "a
TTL-indexed collection behind an ActiveSupport-style
`cache.fetch(key, expiresIn:)`"). It is the backing for fragment caching
(draft 08). If draft 02 decides prose-swift caches navigation or site
settings, it backs those too.

If draft 02's ADR concludes that the port needs no cache at all, close
this issue as not planned, linking the ADR.

## App-developer API
As accepted in draft 02's ADR. Illustrative:
```swift
let value = try await req.cache.fetch(["navigation", "header"], expiresIn: .hours(1)) {
    try await Page.navigation.all(on: req.db)
}
try await req.cache.delete(["navigation", "header"])
```

## Rails analogue / deliberate divergence
`Rails.cache.fetch/write/delete` backed by Solid Cache. See draft 02's
ADR for where the target lives.

## Acceptance Criteria
- [ ] The cache collection and its TTL index are declared through the
      existing index machinery, so `cumulus db prepare` creates them
      (ADR 0034's index plan). Test `cacheIndexIsPrepared`.
- [ ] `fetch` on a miss runs the block once, stores the value and
      returns it. On a hit it does not run the block. Test
      `fetchRunsBlockOnlyOnMiss`.
- [ ] An expired entry is a miss even before Mongo's TTL monitor
      removes it, because the read checks `expiresAt`. Test
      `expiredEntryIsAMissBeforeTTLSweep`.
- [ ] A stored value that no longer decodes as the requested type is a
      miss and is overwritten. It is not thrown. Test
      `undecodableEntryIsOverwritten`.
- [ ] `delete` removes one key. Keys that differ only in a component are
      distinct. Test `keysAreExact`.
- [ ] Two concurrent `fetch`es on a cold key both return a value, and
      the stored document is one document (an upsert, not two inserts).
      Test `concurrentColdFetchStoresOneEntry`.
- [ ] The test and development defaults follow the ADR, and an app test
      can empty the cache (as ADR 0049 did for the queue).

## Tests
Mongo integration (a real mongod; skips cleanly when absent).

## Out of scope
- Fragment caching (draft 08).
- Request coalescing or dog-pile locks.
- Size-based eviction, unless the ADR decides to cap the collection.
