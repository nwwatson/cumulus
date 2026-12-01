---
title: "Design: the form builder — KeyPath-typed fields, error rendering, CSRF field (or the verdict that plain HTML wins)"
labels: [complexity:high, area:view, area:templates, kind:api-design, needs-adr]
depends_on: [01-design-odm-writes, 02-design-form-requests-and-responses]
---
## Milestone & why now
M2. The admin post form, the setup form and the login form are the
first forms in the port. PRD §4.2 locks the intended shape:
`<TextField field={ \.title } label="Title" />` inside
`<Form model={ post } …>`. Epic #19 warns: "The form builder is where
'more magic than it's worth' is most likely to be the right verdict —
design it in the open."

`RenderContext` (`Sources/CumulusView/RenderContext.swift`) names
`csrfTokenField` as an M2 fence. Its growth policy requires an ADR to
add a member.

What the survey found:
- A `@template` prop's type is emitted verbatim, so a
  `KeyPath<Post, String>` prop should compile, but no test covers it.
- Open gap **#166** (templates can't name `Date`/`ObjectID`) blocks any
  form field for `publishedAt: Date?` or `categoryID: ObjectID?` unless
  the builder hides those types.

## App-developer API
Two candidates. The ADR picks one, or a third, and shows the Prose post
form in it.

```html
<!-- A: the PRD builder -->
@template(post: Post, errors: ValidationErrors<Post>)
<Form model={ post } action={ Routes.adminPosts.update(post.slug) } method=".patch">
  <TextField field={ \.title } label="Title" />
  <Select field={ \.status } options={ Post.Status.allCases } />
  <DateTimeField field={ \.publishedAt } />
  <Submit>Save</Submit>
</Form>
```

```html
<!-- B: plain HTML plus two helpers -->
<form action={ Routes.adminPosts.update(post.slug) } method="post">
  { context.csrfTokenField }{ MethodOverride.patch }
  <input name="title" value={ post.title } class={ errors.has(\.title) ? "is-invalid" : "" }>
  <FieldErrors errors={ errors.messages(for: \.title) } />
</form>
```

Questions the ADR must answer:
1. **What the builder gives that plain HTML doesn't:**
   - name and id derivation from the KeyPath, which must match draft
     02's decoding names;
   - value round-tripping after a 422;
   - per-field errors;
   - Is that worth a component family and Tailwind class plumbing?
     Prose's admin styling uses `admin_input_classes` helpers.
2. **Field name derivation.** How a KeyPath becomes a field name. Swift
   has no runtime KeyPath→name, so the answer is `@Model` field
   metadata (ADR 0013 §2) or a `Draft` macro.
3. **Error display (Prose `admin/shared/_form_errors.html.erb`):** a
   summary box, per-field messages, or both.
4. **CSRF in `RenderContext`.** The member's name and type, and how it
   is reached without changing any action signature (ADR 0006's promise).
5. **Non-String fields under #166:** enums, optional dates and ids.
   Either the builder works around #166, or #166 gets pulled into M2.

## Rails analogue / deliberate divergence
`form_with model:`, `f.text_field`, `f.select`, `f.datetime_local_field`
and `errors.full_messages`. The divergence: fields are KeyPaths checked
against the model at compile time, so a misspelt field is a compile
error, not a nil.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-forms.md` is accepted and answers all five
      questions above, including an explicit "more magic than it's
      worth?" verdict with its reasoning.
- [ ] The ADR shows Prose's post form (title, subtitle, body, status,
      published-at, slug, meta-description) and its login form, both
      in the chosen API.
- [ ] The ADR records a decision on #166: pulled into M2, worked
      around, or not needed.
- [ ] `RenderContext`'s doc comment fence is updated by the ADR's
      decision on the CSRF member.
- [ ] `needs-adr` is removed from drafts 12 and 13 once accepted.

## Tests
None. This is a design issue.

## Out of scope
- Rich-text editor integration (draft 20 decides Lexxy or a textarea).
- Custom selects and tag pickers (Prose's `custom_select` and
  `tag_select` Stimulus controllers).
- File fields.
