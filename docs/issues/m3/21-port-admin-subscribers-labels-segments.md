---
title: "Port: admin subscribers, subscriber labels and segments"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [19-port-subscriber-signup-and-magic-link-session]
---
## Milestone & why now
M3, PRD §5: "scheduled sends to segments". A newsletter targets a
segment, a segment filters by labels and confirmation date, and labels
are put on subscribers by the admin. Work happens in `../prose-swift`
via `/port`, starting from `cumulus g scaffold` output where it fits.

Rails sources: `admin/subscribers_controller.rb` (index, show),
`admin/subscriber_labels_controller.rb`,
`admin/subscriber_labelings_controller.rb`,
`admin/segments_controller.rb` (CRUD plus `count`),
`models/segment.rb`, `segment/criteria_builder.rb`,
`segment/resolvable.rb`, `queries/segment_subscribers_query.rb`, and
their views under `views/admin/`.

## App-developer API
```swift
@Model("subscribers")
struct Subscriber {
  …
  @References(SubscriberLabel.self) var labelIDs: [ObjectID]   // Rails: the subscriber_labelings join table
}

@Model("segments")
struct Segment {
  var name: String
  @Embedded var criteria: Criteria        // Rails: the filter_criteria JSON column
  func resolve(_ audience: Query<Subscriber> = Subscriber.confirmed) -> Query<Subscriber>
}
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions:
1. **Labelings are an id array on the subscriber**, not a join
   collection (PRD §4.1: document-native). `any_of` is `$in`, `all_of`
   is `$all`, `none_of` is `$nin` — one query, no subselects.
2. **Criteria are an embedded typed struct**, not a JSON blob with
   virtual attributes; `Segment::CriteriaBuilder` disappears.
3. **The engagement criterion is not ported.** It reads
   `newsletter_deliveries.opened_at/clicked_at`, which only SendGrid's
   event webhook fills (M5). The segment form omits the field; a test
   pins that the form has no engagement control.
4. Deleting a label removes its id from every subscriber; deleting a
   segment nulls it on newsletters (`dependent: :nullify`). Both need a
   query-level update: if draft 07's API does not cover removing an
   array element, that is a `kind:gap`.

## Acceptance Criteria
- [ ] Admin subscribers index lists subscribers with status
      (unconfirmed, confirmed, unsubscribed) and labels, paginated as
      Prose paginates; show displays one subscriber with their labels.
- [ ] Labels: create, rename, delete through the admin; a blank or
      duplicate name re-renders the form with a 422 and the error.
- [ ] Adding and removing a label on a subscriber's page works and is
      idempotent (adding twice leaves one id).
- [ ] Deleting a label removes it from every subscriber and from every
      segment's criteria; test `deletingLabelCleansReferences`.
- [ ] Segments: create, edit, delete; a blank name is a 422.
- [ ] `resolve` returns exactly the expected subscribers for: no
      criteria (all confirmed), `any_of` two labels, `all_of` two
      labels, `none_of`, subscribed-after, subscribed-before, and labels
      combined with dates; one test per row against seeded subscribers.
- [ ] `resolve` never returns an unconfirmed or unsubscribed
      subscriber, whatever the criteria.
- [ ] `resolve(audience)` narrows a given audience (a mailing list's
      recipients, draft 24) rather than replacing it.
- [ ] `GET /admin/segments/:id/count` returns the resolved count Prose's
      `_count` partial shows.
- [ ] All routes are inside the admin namespace and refuse a signed-out
      request; test for one route per controller.
- [ ] Sidebar links for Subscribers, Labels and Segments are live
      (#217 left them as stubs).
- [ ] Every framework gap met is filed here as `kind:gap` and added to
      the M3 ledger.

## Tests
prose-swift `AppTests` through `TestBrowser`, real MongoDB.

## Out of scope
- Comped memberships on the subscriber page (M5). Subscriber export.
  The growth dashboard. Engagement criteria.
- Mailing lists (draft 24).
