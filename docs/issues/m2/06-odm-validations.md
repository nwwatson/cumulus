---
title: "ODM: declarative validations with field-keyed errors and uniqueness against the live database"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-writes, 05-odm-save-update-delete]
---
## Milestone & why now
M2. The post form's 422 re-render needs field errors. The User model
needs them for setup. Prose's rules (`post.rb`, `concerns/sluggable.rb`,
`concerns/identity_backed.rb`, `validators/password_complexity_validator.rb`):
- **Post:** title present; `meta_description` at most 160 characters,
  blank allowed; slug present, unique and matching
  `/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/`.
- **User:** email present, unique case-insensitively, and in a valid
  format; password at least 12 characters with an upper-case letter, a
  lower-case letter, a digit and a symbol.
- **Scheduled post:** `published_at` must be in the future. Draft 20
  decides whether that rule ports in M2.

## App-developer API
Per ADR 01. The placeholder is PRD §4.1:
```swift
static var validations: [Validation<Post>] {
  Validate(\.title, .presence)
  Validate(\.metaDescription, .length(max: 160), allowBlank: true)
  Validate(\.slug, .presence, .format(#/^[a-z0-9]+(?:-[a-z0-9]+)*$/#), .uniqueness)
}
static var validations: [Validation<User>] {
  Validate(\.email, .presence, .format(.email), .uniqueness(caseInsensitive: true))
  Validate(\.password, .custom { PasswordComplexity.check($0) }, if: { $0.password != nil })
}
```

## Rails analogue / deliberate divergence
`validates … presence/length/format/uniqueness`, custom validators and
`errors.full_messages`. The divergence: rules are keyed by KeyPath, so
a misspelt field is a compile error.

## Acceptance Criteria
- [ ] `save` runs the validations before writing. An invalid model is
      not written (asserted by re-reading the collection). The failure
      is reported in ADR 01's shape.
- [ ] Errors are keyed by field, and give both per-field messages and a
      `fullMessages` list matching Rails' wording ("Title can't be
      blank", "Slug has already been taken").
- [ ] `.uniqueness` queries the live collection and excludes the record
      itself on update, so saving an unchanged post passes.
      `caseInsensitive:` works.
- [ ] Uniqueness checks race: if two saves both pass the pre-check and
      the unique index rejects the second write, that rejection becomes
      the same field error rather than a raw driver error.
- [ ] `allowBlank`, conditional (`if:`) and custom validations each have
      a passing and a failing test.
- [ ] Validations never run on `insert` if ADR 01 keeps `insert` as the
      raw path. The ADR decides; a test pins it.

## Tests
- **Unit:** each rule kind against in-memory values.
- **Mongo integration:** uniqueness, including the index-backstop race.
  Simulate the race by inserting directly between the check and the
  write.

## Out of scope
- Associated-record validation (`validates_associated`).
- i18n of messages: English only, per the PRD non-goal.
- Client-side validation.
