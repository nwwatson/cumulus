---
title: "View: form builder components and validation-error rendering (per the forms ADR)"
labels: [complexity:high, area:view, area:templates, kind:feature, needs-adr]
depends_on: [03-design-form-builder, 06-odm-validations, 10-form-decoding-and-outcomes, 12-csrf-protection]
---
## Milestone & why now
M2. This issue implements whatever draft 03's ADR decides for the admin
forms: post, setup and login. If that ADR's verdict is "plain HTML plus
two helpers", this issue shrinks to those helpers and an errors
component. Re-size it then and relabel it if it becomes `low`.

Prose's form-error partial is `admin/shared/_form_errors.html.erb`: a
red box listing `full_messages`.

## App-developer API
Per ADR 03. The placeholder is candidate A:
```html
<Form model={ post } errors={ errors } action={ Routes.adminPosts.update(post.slug) } method=".patch">
  <FormErrors />
  <TextField field={ \.title } label="Title" />
  <TextArea field={ \.bodyHTML } />
  <Select field={ \.status } options={ Post.Status.allCases } />
  <DateTimeField field={ \.publishedAt } />
  <Submit>Save</Submit>
</Form>
```

## Rails analogue / deliberate divergence
`form_with model:` and the `f.*_field` helpers. The divergence: field
names are derived from KeyPaths at compile time.

## Acceptance Criteria
- [ ] Every component ADR 03 specifies exists, with golden-file tests:
      template in, then generated Swift plus rendered HTML out.
- [ ] Field `name` attributes match exactly what draft 10's `req.form`
      decodes. A round-trip test renders a form, submits its fields
      through `req.form`, and gets the same values back.
- [ ] After a 422 the form re-renders with the submitted values,
      including invalid ones, and with per-field messages. Fields
      without errors carry no error markup.
- [ ] Every form the builder emits includes the CSRF field (12) and the
      method override for non-POST methods (09), with no per-form
      boilerplate.
- [ ] Values are HTML-escaped. A test uses a title containing
      `"><script>`.
- [ ] A misspelt KeyPath or a wrong value type is a compile error
      pointing at the `.html` line (the `#sourceLocation` behaviour). A
      compile-fail golden or diagnostic test pins it.
- [ ] Non-String fields (enum select, optional date, optional id) work
      within whatever #166 decision ADR 03 recorded.

## Tests
- **Golden files (`/golden`):** each component and the error states.
- **VaporTesting:** the render, submit and decode round-trip.

## Out of scope
- Styling: classes are passed through, and Tailwind classes live in
  the app.
- Rich text (20).
- Custom selects and tag pickers.
- File inputs.
