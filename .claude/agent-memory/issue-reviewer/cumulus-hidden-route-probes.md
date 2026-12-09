---
name: cumulus-hidden-route-probes
description: How PR #271 (issue #260, ADR 0037, the hidden GET <base>/new/edit alias in Resources) was reviewed — the checks for any PR that adds an unlisted route, and the two gaps left open
metadata:
  type: project
---

PR #271 (#260, ADR 0037, 2026-12-08) was clean: no Blocking. Companion
prose-swift PR #14 removed `Slug.reserved`.

**Why:** a hidden route (`add(…, role: nil, …)` in `Resources.collect`) is
served but not in `routeTable`; ADR 0027's `_method` POST was the first,
the `new/edit` alias the second. More will follow (nested resources are
named in ADR 0037 "Not covered").

**How to apply on the next hidden-route PR:**

- Check the four pins: exact row list unchanged, `served.count == rows.count + N`,
  duplicate in the same table, duplicate in a second `routes(_:)` call.
  Both duplicate tests must pin the exact `RouteError.duplicate(method:path:)`
  (see [[cumulus-routes-dsl-probes]] r2 for why the type alone is not enough).
- An all-literal alias leaves `req.parameters` empty: a filter that reads
  the raw param sees nil. Left as non-blocking on #271 (no reader existed);
  grep `parameters.get` in Sources and the port before grading it again.
- `RouteError.duplicate`'s description has a hint for the hidden POST only.
  A clash with a hidden GET prints a bare "declared twice" for a path the
  developer wrote once. Left as non-blocking on #271.
- The targeted run is `swift test --filter "CRUDRoutesTests|RouteErrorTests|RouteTable|RoutesCommand"`,
  about a minute warm.
- Pointer sentences added to accepted ADRs (0010, 0027) are recorded in the
  new ADR's Consequences and have precedent (`git log -- docs/adr/00NN*`
  shows many amended records). Note it, do not file it.
- prose-swift worktree for a companion PR sits beside the main checkout
  (`../prose-swift-<issue>`); an empty `app/assets/builds/` there confirms a
  `tailwind.css` failure is #261, not the change.

Related: [[cumulus-review-workflow]], [[cumulus-admin-posts-port-probes]].
