---
title: "Risk: MongoKitten bus factor — audit what driver types leak through CumulusData's public API"
labels: [complexity:low, area:odm, kind:risk]
depends_on: [01-design-odm-surface]
---
## Milestone & why now
M1 is the first real use of MongoKitten (PRD §6: "MongoKitten bus factor.
Single-maintainer OSS. Mitigation: ODM isolates it behind CumulusData; the
official mongo-swift-driver is a fallback"). PLAN.md says the §6 risks get
issues when their milestone is expanded. The mitigation only holds if the
isolation is real — and today `public typealias Database = MongoDatabase`
(`Sources/CumulusData/Model.swift:5`) re-exports the driver's type to every
app, and the ADR 0009 sketch passes `ObjectID` (a BSON type) and
`Document` (the aggregation escape hatch) through the public surface.

## App-developer API
None new. The output is a written boundary: which MongoKitten/BSON types an
app may see, and why each is acceptable or wrapped.

## Rails analogue / deliberate divergence
ActiveRecord's adapter boundary (`connection.adapter_name`). Divergence:
there is one driver and one datastore on purpose; this is not an
abstraction layer (ADR 0001 rejects that), it is an inventory so a
forced driver swap is a bounded job, not an unbounded one.

## Acceptance Criteria
- [ ] A section in ADR 0009 (or a short `docs/adr/00xx-mongokitten-
      boundary.md` if 01 has landed) lists every `public` declaration in
      `CumulusData` whose signature mentions a MongoKitten or BSON type,
      with one of: *allowed* (`ObjectID`, `Document` in the escape hatch —
      BSON is the wire format, mongo-swift-driver has the same surface) or
      *wrapped* (`MongoDatabase` behind a `Database` struct/protocol owned
      by CumulusData).
- [ ] `grep -rn 'import MongoKitten' Sources/` matches only files under
      `Sources/CumulusData/` and `Sources/CumulusQueue/` after M1's ODM
      issues land; `CumulusFixtures` and `cumulus new`'s template import
      only `CumulusData`. A test asserts this (a source-scanning unit test
      in `CumulusDataTests`, like the repo's other policy tests).
- [ ] `Tests/CumulusFixturesTests/TestDatabase.swift` is the one place
      tests connect with MongoKitten directly (already true; pin it).
- [ ] The fallback is named with its current maintenance status checked on
      the day (mongo-swift-driver's last release/commit) so the record is
      dated evidence, not a hope.

## Tests
Unit: the import-boundary scan.

## Out of scope
Actually supporting a second driver. Wrapping `ObjectID`.
