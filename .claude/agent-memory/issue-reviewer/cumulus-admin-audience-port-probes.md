---
name: cumulus-admin-audience-port-probes
description: How the #309 admin subscribers/labels/segments port (prose-swift branch issue-309-admin-subscribers) was reviewed, no Blocking in code — the pull-empties-the-filter hazard, the legacy-document probe, what the request probes showed, and the ledger box that was missing
metadata:
  type: project
---

#309 (2026-12-10): no Blocking in the code; one AC open on process (the
gap #362 was filed but had no box in `docs/issues/m3/README.md`, and the
cumulus-side branch was still empty). About 20 minutes: one 70 s build of a
scratch copy, one probe suite (0.7 s).

**Why:** #310 (newsletters sent to a segment) and #312 (mailing lists as id
arrays) build on the same models and will meet the same questions.

**How to apply:**

- **A cleanup that pulls an id out of a filter can empty the filter, and an
  empty filter means "everyone".** Deleting the only label of an `anyOf` or
  `allOf` segment took its count from 1 to every confirmed subscriber.
  Rails left the dead id, so the same segment matched nobody. The AC asked
  for the pull, so it is Should Fix, but re-raise it on #310 before a send
  can read a segment. Ask the same of any "remove X from every Y's
  criteria" criterion.
- **A new array field on an existing collection: probe a document without
  it.** Define a second `@Model("subscribers")` struct in the probe file
  without the field, insert it, then hit index, show, add, `containsNone`
  and the grouped count. All fine here (the macro default covers decoding,
  `$nin` matches a missing field).
- **Measured fine, no need to repeat:** a blank `<input type="date">` posts
  as `nil`; forged mode, id or `2026-02-30` is 400; `ValidationRule.format`
  uses `wholeMatch`, so `#FFD700\n` is refused; a colour inserted past
  validation is attribute-escaped in every `style={ "…\(color)" }`; label
  and segment names with `<b>"'&` are escaped on all eleven pages; every
  unknown id is 404; a write with no token is 422 before auth matters; the
  case-insensitive index refuses a second case on raw insert.
- **Divergences only a forged or hand-typed request reaches** (nits):
  `?label=junk` lists everyone where Rails lists nobody; a missing
  `subscriber_label_id` is 400 where Rails is 404; a name-only PATCH of a
  label is 422 where Rails' own controller test sends exactly that.
- **Unpinned by the tests:** both date bounds are inclusive, but every seed
  is at 09:00 and every bound at midnight, so `>` for `>=` survives; the
  `noneOf` rows of the never-pending test are excluded by their own labels.
- Scratch-copy recipe from [[cumulus-admin-layout-port-probes]] still works;
  a probe suite may pass any database name to
  `AdminAudienceTestDatabase.withSignedIn(database:)`.

Related: [[cumulus-admin-posts-port-probes]], [[cumulus-auth-port-probes]],
[[cumulus-review-workflow]].
