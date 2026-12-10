# 0058 — `req.form` reads an `<input type="date">` value as midnight UTC; `Date.dateValue` writes it

**Status:** accepted · 2026-12-10 · amends 0028 decision 5

Issue #352. Found by the #309 port survey.

## Pulling need (M3)

The segment form in Prose (`app/views/admin/segments/_form.html.erb`) has two day pickers:

```erb
<input type="date" name="segment[subscribed_after]" value="<%= segment.subscribed_after %>">
<input type="date" name="segment[subscribed_before]" value="<%= segment.subscribed_before %>">
```

`Segment::CriteriaBuilder` stores the submitted string (`"2026-12-04"`) in
`filter_criteria`. `SegmentSubscribersQuery` turns it into an instant at query
time with `Time.zone.parse(value)`, which gives midnight at the start of that
day in `Time.zone`. Prose leaves `config.time_zone` unset, so that zone is UTC.
`subscribed_after` is `confirmed_at >= midnight`, and `subscribed_before` is
`confirmed_at <= midnight` of the same kind.

Today `req.form` reads a `Date` field only as a `datetime-local` value (ADR
0028 decision 5). A browser's `<input type="date">` submits `2026-12-04`, which
`req.form` rejects with `FormError.invalid(field:)`, a 400.

## The surface

```swift
// prose-swift: app/models/Segment.swift (#309)
@Model
struct Segment {
    var name: String
    @Embedded var criteria: Criteria

    struct Criteria: Codable, Sendable {
        var labelIDs: [ObjectId] = []
        var labelMode: LabelMode = .anyOf
        /// The start of the chosen day, UTC: what `Time.zone.parse` gives Prose.
        var subscribedAfter: Date?
        var subscribedBefore: Date?
        var engagement: Engagement?
    }

    struct Draft: Decodable {
        var name: String
        var subscribedAfter: Date?    // "2026-12-04" → 2026-12-04T00:00:00Z
        var subscribedBefore: Date?   // "" → nil (ADR 0027 decision 3)
        ...
    }
}

// prose-swift: app/queries/SegmentSubscribersQuery.swift (#309), unchanged by this ADR
if let after = criteria.subscribedAfter { query = query.where(\.confirmedAt >= after) }
if let before = criteria.subscribedBefore { query = query.where(\.confirmedAt <= before) }
```

```html
<!-- prose-swift: app/views/admin/segments/_form.html -->
<input type="date" name="subscribedAfter" value={ segment.criteria.subscribedAfter?.dateValue }>
<input type="date" name="subscribedBefore" value={ segment.criteria.subscribedBefore?.dateValue }>
```

A form that is opened and saved unchanged keeps the value: `dateValue` writes
`2026-12-04`, and `req.form` reads it back as the same midnight.

## Rails analogue and divergence

Rails: `f.date_field :subscribed_after`, then `Time.zone.parse(value)`. For a
`date` column, Active Record casts the value to a `Date`, which has no time
and no zone.

Cumulus diverges in three places:

- **There is no day-only type.** A field that holds a day is a `Date` (an
  instant), fixed at midnight UTC. Rails' `Date` is a calendar day, and Swift
  has no such type in Foundation. Prose stores the day only to turn it into
  an instant when it queries, so the instant is what the port needs.
- **The zone is UTC, not an app setting.** `datetime-local` is already read
  as UTC (ADR 0028 decision 5), and Prose's `Time.zone` is UTC. Cumulus has
  no `config.time_zone`, and none is added here (prime directive 2). If an
  app ever needs a local day boundary, that becomes a new ADR together with
  `datetime-local`, because the two must agree.
- **A value that is not a valid day is a 400 when the form is decoded.**
  Rails stores any string and lets `Time.zone.parse` return `nil` at query
  time, which matches nothing. In Cumulus, `req.form` refuses it with
  `FormError.invalid(field:)`, as it refuses any malformed `datetime-local`.

## Decisions

1. **A `Date` field also reads `yyyy-MM-dd`.** The value must be exactly ten
   ASCII characters (four-digit year, `-`, two-digit month, `-`, two-digit
   day), and the day must exist in that month. It is read as 00:00:00 UTC on
   that day. The decoder still accepts `yyyy-MM-ddTHH:mm` and
   `yyyy-MM-ddTHH:mm:ss`; the length tells the three forms apart. A blank
   value is `nil` for an optional field, as before. The day boundary is the
   start of the day. A field meant to be inclusive through the end of a day
   (`< next midnight`) does that arithmetic in app code, where its meaning
   lives. Prose's `subscribed_before` is `<=` midnight, and the port keeps
   that, quirk included.
2. **`Date.dateValue`** writes `yyyy-MM-dd` in UTC, beside `datetimeLocal`,
   using the same `FormDecoder.utc` calendar so the two cannot disagree. A
   date that is not at midnight is written as its UTC day, and the time is
   lost if the form is saved. A year outside 1…9999 is written as
   `datetimeLocal` writes it, and does not read back.
3. **Which input sends which format is not enforced.** One decoding strategy
   serves every `Date`, so a `datetime-local` field that receives a bare day
   reads it as midnight. Telling the two apart would need a wrapper type or a
   per-field strategy, and no Prose form needs that.
4. **`RenderedForm.decode` in CumulusTesting** gets this for free, because it
   calls the same `FormDecoder` (ADR 0028 decision 2).

## Rejected

- **A day-only value type (`FormDay`, `CalendarDay`).** It would need its own
  BSON encoding and a conversion at every query, only to end up at the same
  midnight UTC that Prose uses. More magic than it's worth.
- **Using `datetime-local` in the port.** It diverges from Prose's UI, and
  makes admins pick a time they don't care about.
- **Storing the string, as Rails does.** `req.form` would accept garbage, and
  every query would have to parse the string again.
- **An app-wide time zone.** Nothing in Prose sets one. It is deferred until
  a port needs it.

## Consequences

- **CumulusCore:** `FormDecoder` gets `parseDateValue` beside
  `parseDatetimeLocal`, and the date strategy tries both. `Date.dateValue`
  goes in `Forms/Date+DatetimeLocal.swift`. No public type is added.
- **Tests:** `DatetimeLocalTests` (or a new `DateValueTests`) covers parsing,
  invalid days, the round trip, the blank-to-nil rule and the
  `RenderedForm.decode` path.
- **#309** ports the segment form with `<input type="date">`.
- No dependency, no storage, no migration.
