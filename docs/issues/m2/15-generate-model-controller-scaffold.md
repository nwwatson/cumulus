---
title: "CLI: `cumulus g model|controller|scaffold`"
labels: [complexity:high, area:cli, kind:feature, needs-adr]
depends_on: [05-odm-save-update-delete, 06-odm-validations, 09-routes-crud-verbs-namespace, 10-form-decoding-and-outcomes, 13-form-builder]
---
## Milestone & why now
M2. This is in epic #19's list, and PRD §4.6 and Goal 2 name the
inner loop (`cumulus g scaffold post`). Kept in M2 by decision on
2026-12-01.

The Prose pull is that the port **generates the admin posts screens
with it**: draft 20 starts from `cumulus g scaffold Post … --namespace
admin` output and edits it toward Prose. That makes the scaffold's
first real consumer the M2 acceptance path. Every hand edit the port
has to make is evidence about the generator: file it against this
issue, or as a gap, rather than diverging silently.

## App-developer API
```bash
cumulus g model Post title:string slug:string:unique status:Post.Status published_at:date?
cumulus g controller Admin::Posts index show
cumulus g scaffold Post title:string body:text --namespace admin
```
The `field:type[:modifier]` syntax and how it maps to Swift types (and
to #166's template-naming limits) are for the ADR to decide.

## Rails analogue / deliberate divergence
`rails g model|controller|scaffold`. The divergence: the output is a
`@Model` struct, a `Draft`, typed routes and `.html` templates that
must compile, so the generator is tested by building its output.

## Acceptance Criteria
- [ ] An ADR (or a section of ADR 03 or ADR 04) fixes the
      field-spec syntax, the file list per generator and the
      overwrite policy.
- [ ] Generating each of model, controller and scaffold into a fresh
      app, then building, succeeds (gated nested build).
- [ ] The scaffold's generated request tests pass against Mongo: index,
      new, create (valid, then a 422 on invalid), edit, update and
      destroy.
- [ ] The scaffold prints the routes entry and index to add, or edits
      the files, as the ADR decides.
- [ ] Unknown field types are a usage error naming the accepted types.

## Tests
Generator into a temp dir, then build, then run the generated tests.

## Out of scope
- `g job` and `g mailer` (M3).
- `g migration` (data migrations: no M2 need).
- Destroy (`cumulus d`).
- Customizable generator templates.
