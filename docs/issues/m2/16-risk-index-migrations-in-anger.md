---
title: "Risk: index migrations in anger — new and changed indexes against a deployed M1 database"
labels: [complexity:medium, area:odm, area:cli, kind:risk]
depends_on: [14-generate-auth]
---
## Milestone & why now
M2. Epic #19's "Index migrations exercised in anger" item.
`cumulus db prepare` is complete (`IndexPreparer.swift`, `IndexPlan.swift`,
ADR 0013 §8):
- a changed spec under the same name is reported as a conflict and left
  alone;
- only `--force` drops and recreates it;
- undeclared indexes are kept unless `--prune`.

M2 is the first time a deployed database (the M1 demo's) meets new
declarations:
- `users.email` unique;
- `sessions.token` unique, plus an expiry index (TTL?);
- probably an admin listing index on posts, such as `status` plus
  `updatedAt`.

The deploy path runs `db prepare` from `bin/docker-entrypoint` *without*
`--force`. So what an operator sees when a declaration changes is not
yet a tested experience.

## App-developer API
No new API, unless the probe finds one is needed. The questions:
- Does a conflict fail the container start? (Probably right; the
  entrypoint's exit status must make it obvious.)
- Should a unique index added over existing duplicate data fail loudly?
- Should `Session`'s expiry use a Mongo TTL index? (`Index(\.expiresAt,
  expireAfter: 0)`. Does `Index` support `expireAfterSeconds`? If not,
  that is a gap to file.)

## Rails analogue / deliberate divergence
`db:migrate` with `add_index` and `remove_index`. Cumulus is declarative
and diffs against the live database (ADR 0013 §8).

## Acceptance Criteria
- [ ] A scripted probe, recorded in this issue or under
      `docs/demos/m2/`, starts from the M1 demo's deployed database
      (seeded prose-swift under compose) and deploys the M2 image. It
      records exactly what `db prepare` prints and what the container
      does for each of:
  - new indexes;
  - a changed index (forced by editing a declaration);
  - a unique index over duplicate data.
- [ ] Each surprising outcome becomes a filed `kind:gap` issue. The M2
      ledger links them, or the probe states that there were none.
- [ ] A decision on session expiry:
  - a TTL index, which needs `expireAfterSeconds` support in `Index`
    (file the gap if absent);
  - or lazy deletion only, as Prose does.

  The decision is recorded on draft 14's issue.

## Tests
None new, unless a gap is filed and fixed. The probe transcript is the
artifact.

## Out of scope
- Data migrations (`db/migrate`): no M2 Prose need.
- Online index builds or rolling deploys.
