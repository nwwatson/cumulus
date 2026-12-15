---
name: cumulus-routes-dsl-probes
description: How PR #152 (issue #112, ADR 0010 routes DSL) was reviewed over two rounds — the routing-kit precondition the PR body and planner memory got wrong (r1), the r2 mutant that only an exact-error pin catches, the AC-wording vs ADR spelling for /feed, and what #113/#114 still owe
metadata:
  type: project
---

PR #152 (issue #112, ADR 0010, 2026-10-05) was clean on code: no Blocking.
The one real finding was a false claim about the world, not a bug.

**routing-kit 4.9.3 DOES precondition on conflicting parameter names.**
`.build/checkouts/routing-kit/Sources/RoutingKit/TrieRouter.swift:238`
(`buildOrFetchChild`, `case .parameter`) traps when `wildcard.parameter`
differs, and `Wildcard.parameter(_:named:)` (line 177) always sets the name.
ADR 0010 §3 ("Vapor's own precondition crash, caught first") was right; the
PR body's "Correction to ADR 0010's reasoning: routing-kit silently
overwrites", the versioned planner memory
`.claude/agent-memory/issue-planner/project_routes_dsl_facts.md`, and the
comments at `Cumulus+Routes.swift:95` / `RouteError.swift:12` all said the
opposite. The boot-time `RouteError.conflictingParameterNames` is still
load-bearing (a typed error beats a trap), so the code needed no change.

**Why:** a "correction to the ADR" in a PR body is a claim about a
dependency; the planner's memory is versioned and will be cited by #113,
#114 and the M2 `Namespace` work. Read the checkout, do not trust the probe
summary — the trie is built lazily (first `app.responder` access), so a
probe that registers routes without booting never reaches the precondition.

**How to apply on routes/ADR 0010 PRs:**

- Any "Vapor does X" claim in a PR body or planner memory: open the
  checkout at the `Package.resolved` revision and cite file:line in the
  review. Grade the planner memory file on accuracy (it ships in the PR).
- AC wording vs ADR spelling: issue #112's AC 4 names `/feed`, `/sitemap`,
  `/robots`; ADR 0010 §3 chose `feed.xml`/`sitemap.xml`/`robots.txt`.
  Under the Prose table the bare `/feed` is served by the `:slug`
  catch-all as page slug "feed" (probed) — grade "met per ADR" and say so.
- AC 3's "same page ModelNotFound renders" = Vapor's stock
  `ErrorMiddleware` JSON; reason strings differ by design, so tests pin
  shape (`"error":true`, `content-type: json`), not body equality.
- Scratch-probe recipe (ZZScratchProbe in `Tests/CumulusCoreTests`,
  `swift test --filter ZZScratch`, ~40 s warm, then `rm` + `git status`):
  `ProseRoutes`/`FilterRoutes` and the stub controllers are internal to
  the test target, so a probe file can reuse them. Settled: a second
  `routes(_:)` call with `/:handle` against a registered `/:slug` throws
  `.conflictingParameterNames(path: "/")` and leaves the 12 routes;
  `Get("posts/:slug/comments", member)` registers and serves.
- `HTTPMethod` is `Equatable, Sendable` only (NIOHTTP1 `HTTPTypes.swift:630`),
  so `RouteEntry`'s hand-written `hash(into:)` is justified.
- `String(describing: Admin.PostsController.self)` is `"PostsController"`
  (probed), so `Resources.segment` will not break on M2's nested admin
  controllers; the prefix comes from `Namespace`, not the type name.
- A compiled template emits `buffer.text(<expr>)` verbatim
  (`TemplateCodegen.swift:791`), so an `HTMLBuffer.text(RoutePath)` unit
  test is the same call site as `href={ Routes.x.path() }`.
- Instance-count drift, three ways: ADR §6 "one per controller type",
  `Controller.swift` "one per route value at registration", skill "once at
  registration"; the code builds one per route value at `static let`
  declaration. Harmless for stateless structs; nit-level.
- Still owed elsewhere: `RequestScope` around the handler (#113), the
  `App routes` command override (#114 AC 4 — ADR §6 puts it in
  `routes(_:)`, the plan moved it), compile-fail for mixing two
  controllers (no stable wording on 6.4/6.2.4 — accepted gap).

**Round 2 (14c3b06, 2026-10-06) was clean: no Blocking, no Should-fix.**
All four r1 items landed as comment/test/doc edits only. The mutant worth
remembering: skipping `existing` in the *placeholder-name* loop alone
(keep it in `registered`) still throws — but `.duplicate("GET /:handle")`,
because `registered` is shape-keyed (`GET :`). A cross-call test that
pinned only `RouteError.self` would pass under that mutant; pinning the
exact `.conflictingParameterNames(path:names:)` is what makes it
discriminating. Patch-run-`git checkout --`-restore on the Source file
took ~15 s warm and left the tree clean. Line-number drift in versioned
memory is the only thing left to nit (planner file says 176; checkout has
`static func parameter` at 177, `precondition` at 238).

Related: [[cumulus-controller-bridge-review]], [[cumulus-review-workflow]],
[[cumulus-gate-and-golden-mode-probes]].

## PR #407 (issue #391, ADR 0064 nested index/show/update, NestedResource, NestedMember) — no Blocking, 2026-12-15

All six AC met. No validation change was needed: `duplicatePlaceholder` is
per-route from segments. Tests were written after the code but are
discriminating (422 + empty log per verb, each param's 404 as its own
request, `restore 4 7` catches a swap).

**How to apply on the next nested-route PR:**

- Look for the one-action shape. Every `NestedResource` table declared both
  `create` and `destroy`, so the destroy-only hidden `_method` POST branch
  never ran. Also check the parent's `Q`: a `String` parent cannot fail to
  parse, so the "404 on parent" row is vacuous unless the parent is `Int`.
- ZZScratchProbe can reuse `NestedRoutes`, `withAdminRoutes`,
  `formTokenBrowser`; `FormOutcome.redirect(to:)` takes a `RoutePath`, not
  a `String` (use a route's `path()`), and `Resources.segment` snake-cases
  the controller name (`ZZNewController` -> `z_z_new`).
- Unfiltered `swift test` build errors print the full swiftc command line:
  pipe through `cut -c1-600`.
- An empty `NestedMember` segment under a parent with update/destroy is
  refused by `RouteError.duplicate` (the hidden POST), probed.
