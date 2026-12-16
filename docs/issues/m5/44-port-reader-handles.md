---
title: "Port: reader handles — handle rules, PATCH /handle and the availability check"
labels: [complexity:low, area:port, kind:feature]
depends_on: [12-core-json-and-bearer-auth]
---
## Milestone & why now
M5, track E. prose-swift stores `Identity.handle` with a unique sparse
index (`app/models/Identity.swift:14,31`) but no rules: no
normalisation, format or length check. Comments already show the handle
when there is one (`Identity.swift:70-74`).

Prose's behaviour:
- **Rules** (`app/models/identity/handleable.rb`): stripped and
  downcased; letters, digits and underscores; 3 to 30 characters;
  unique case-insensitively; nil allowed.
- **Update** (`handles_controller.rb`, `routes.rb:49`): `PATCH /handle`
  behind `require_identity`. Success replaces `handle_form` with
  `handles/_display` (`@handle`); failure replaces it with the form. The
  HTML fallback redirects back with a notice or alert.
- **Availability** (`handle_availabilities_controller.rb`,
  `routes.rb:50`): `GET /handle_availability?handle=`, no sign-in.
  Available means at least 3 characters and no **other** identity holds
  it. It answers JSON `{available:}` or a stream replacing
  `handle_availability`. The format is not checked, so `bad!` reports
  "Available" and then fails to save.
- **Client** (`handle_check_controller.js`): debounced 300 ms, aborts a
  stale request, asks for JSON, prints "Available" or "Taken".

**What the survey found: no page renders the form.** `handles/_form` and
`handles/_display` are rendered only by `HandlesController` itself; a
search of `app/views`, `app/helpers`, `app/controllers` and
`app/javascript` finds no other reference to `handles/form`,
`handle_form`, `handle_path` or `handle-check`. A reader cannot reach the
handle form in Prose. Admins set their handle on the profile page
(`admin/profiles/edit.html.erb:41-48`, draft 22).

So this draft's useful part is the rules, which draft 22 needs anyway.
The two endpoints are Prose behaviour with no entry point; owner
decision 1 should say whether they are ported (as below) or dropped, in
which case only the first two criteria remain and this folds into 22.

## App-developer API
App code:
```swift
extension Identity {
    static var validations: Validations<Identity> {
        Validate(\.handle, .length(3...30), .format(#"^[a-zA-Z0-9_]+$"#), allowNil: true)
        Validate(\.handle, .uniqueCaseInsensitive)          // ADR 0056
    }
}
static let handle = Resource("handle", update: HandlesController.update)            // PATCH /handle
static let handleAvailability = Resource("handle_availability", show: HandleAvailabilitiesController.show)
```
(Validation spellings follow ADR 0030; the sketch is indicative.)

## Rails analogue / deliberate divergence
`normalizes` becomes normalising in the setter path before validation.
Uniqueness is the existing sparse unique index plus ADR 0056's
case-insensitive check. One divergence, under owner decision 2 (now
leaning to fixing): the availability check applies the format and
length rules, so it never reports an unsavable handle as available.

## Acceptance Criteria
- [ ] Saving an identity strips and downcases the handle; a blank handle
      is stored as nil. Test.
- [ ] Handles shorter than 3, longer than 30, or with other characters
      are refused with Prose's messages; `Ab_1` and `ab_1` cannot both
      exist; two identities without a handle can. Tests.
- [ ] `PATCH /handle` for a signed-in identity saves and answers the
      display stream (`@handle`), or the form with the error; without
      JavaScript it redirects back with a notice or alert. Anonymous is
      refused as `RequireIdentity` does. The form token applies. Tests.
- [ ] `GET /handle_availability?handle=Ab_1` answers
      `{"available": false}` when another identity holds `ab_1`, `true`
      when only the asker does. Under 3 characters, or not matching the
      format, it answers `false` (owner decision 2: fix). Tests.
- [ ] The endpoint is read-only and needs no session; it reveals only
      whether a handle is taken, which public author and comment pages
      already show. Test that it sets no cookie.
- [ ] `handle_check_controller.js` ports verbatim against the JSON
      answer.

## Tests
prose-swift `AppTests` against a real Mongo through `TestBrowser`.

## Out of scope
- A page that shows the handle form (Prose has none).
- Handle changes in the admin profile (draft 22 uses these rules).
- Reserved or offensive-word lists (Prose has none).
