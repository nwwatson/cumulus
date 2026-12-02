# 0028 — Forms are plain HTML, with CSRF values from `RenderContext`

**Status:** accepted · 2026-12-02 · supersedes 0002's form-binding line only;
extends 0006 and 0027

Issue #201. M2 ports Prose's first three forms: post, setup and sign-in. This
record decides how a template writes a form. It uses the flat field names and
`FormOutcome` of ADR 0027.

## The surface

### Post form

Ported from `admin/posts/_form.html.erb` and `_settings_fields.html.erb`.
This is the edit page. Classes, category, `featured` and `showTOC` are left out
to keep the sample short, but the real form must include those three fields:
ADR 0027 resets any `Draft` field a form doesn't send.

```html
@template(post: Post, savedSlug: String, errors: [String])
<form id="post_form" action={ Routes.adminPosts.path(savedSlug) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  <FormErrors messages={ errors } />

  <label for="title">Title</label>
  <textarea id="title" name="title" rows="1">{ post.title }</textarea>

  <label for="subtitle">Subtitle</label>
  <input id="subtitle" name="subtitle" value={ post.subtitle }>

  <label for="bodyHTML">Body</label>
  <textarea id="bodyHTML" name="bodyHTML">{ post.bodyHTML.value }</textarea>

  <label for="status">Status</label>
  <select id="status" name="status">
    @for status in [Post.Status.draft, .published] {
      <option value={ status.rawValue } @if status == post.status { selected }>{ status.rawValue }</option>
    }
  </select>

  <label for="publishedAt">Publish at</label>
  <input id="publishedAt" type="datetime-local" step="1" name="publishedAt"
         value={ post.publishedAt?.datetimeLocal }>

  <label for="slug">Slug</label>
  <input id="slug" name="slug" value={ post.slug }>

  <label for="metaDescription">Meta description</label>
  <textarea id="metaDescription" name="metaDescription" maxlength="160">{ post.metaDescription }</textarea>

  <button>Save</button>
</form>
```

### Sign-in form

`alert` is ADR 0027's placeholder, which #202 settles.

```html
@template(alert: String?)
<form action={ Routes.adminSession.path() } method="post">
  { context.csrfTokenField }
  @if let alert { <p>{ alert }</p> }
  <label for="email">Email</label>
  <input id="email" type="email" name="email" required autofocus autocomplete="email">
  <label for="password">Password</label>
  <input id="password" type="password" name="password" required autocomplete="current-password">
  <button>Sign in</button>
</form>
```

### Error box

App code, ported from `admin/shared/_form_errors.html.erb`:

```html
<!-- app/views/components/form_errors.html -->
@template(messages: [String])
@if !messages.isEmpty {
  <ul>@for message in messages { <li>{ message }</li> }</ul>
}
```

## Decisions

### 1. No form builder

**Verdict: more magic than it's worth for three forms.** It would save typing
field names, values and the CSRF line. It would need a macro, about six
components, a route for errors, and pass-through for the classes and extra
attributes Prose uses.

The builder is possible, so this is a choice and not a limit. If M3 or M4 adds
many forms, a new ADR can reopen it.

### 2. Field names are typed by hand and checked by a test

A misspelt required field is a 400. A misspelt *optional* field is worse: it
decodes as nil, and saving erases the stored value.

So every form gets a round-trip test: render it, submit its fields, decode the
`Draft`, and compare. Optional fields must hold a value in that test, or a
typo goes unseen. Checkboxes must be checked for the same reason.

### 3. Errors are one summary box

Prose shows one box of full messages and nothing beside each field. Templates
take `errors: [String]`, filled from `failed.errors.fullMessages`. This is the
projection ADR 0026 decision 3 asked for. The box is app code because its
styling is.

### 4. `RenderContext` gains two CSRF members

| Member | Type | Output |
|---|---|---|
| `csrfTokenField` | `SafeHTML` | `<input type="hidden" name="authenticity_token" value="…">` |
| `csrfMetaTags` | `SafeHTML` | `csrf-param` and `csrf-token` meta tags |

- Both are empty when there is no request. The token is HTML-escaped.
- The render entry point fills them, so no action signature changes (ADR 0006).
- Vendored Turbo 8.0.23 sends `X-CSRF-Token` on unsafe requests. It reads the
  cookie named by `csrf-param` first, then the `csrf-token` meta tag.
- Leaving out the field is a visible failure: #210 rejects the POST with 422
  when no valid header is sent either.
- **For #202:** decide how the token avoids starting a session for every
  visitor to a public page.

### 5. #166 stays out of M2

Templates *use* values of outside types here but never *name* those types:
enums use `.rawValue`, ids `.hexString`, and dates the helper below.

`Date.datetimeLocal` lives in CumulusCore, beside the decoder. It writes UTC as
`yyyy-MM-dd'T'HH:mm:ss`. Rails includes seconds too; without them, each edit
would drop the seconds. #208 must accept the format with and without seconds.
Fractions of a second are still lost.

The helper is visible in a template only if some file in the app imports its
module. Any app with a controller does.

### 6. Textareas take plain text

`{ post.bodyHTML }` inside a `<textarea>` is **unsafe**: `SafeHTML` is written
raw, so a `</textarea>` in it ends the box. Write `{ post.bodyHTML.value }`.
#218 tests this. Browsers also drop a newline right after `<textarea>`; #211
tests a value that starts with one.

## Evidence

Probe, 2026-12-02: the repo's built template compiler, Swift 6.4.2, macOS, with
stand-in models, CSRF value and date helper.

- **Plain HTML:** worked, including escaping, selected options, a checkbox, a
  date and a nil value. The raw textarea breakout was seen.
- **Template-written KeyPath field:** failed. `KeyPath` isn't `Sendable`.
- **Generic template:** failed. The header can't declare type parameters.
- **Builder written in Swift:** worked for a text field and a select, with typos
  and wrong types caught on the template line. Its field names were handwritten
  where a macro would go.
- **Cross-module date helper:** worked once another file imported the module.
- **Not probed:** Linux, browsers, and the real decoder.

## Rails analogue and the divergence

`form_with`, `f.text_field`, `csrf_meta_tags` and `errors.full_messages`.
Rails builds the tags; here the developer writes them.

## Rejected

- **Swift form builder:** works, but every field needs `form={ form }`, and it
  is a lot of machinery for three forms.
- **PRD §4.2's `<TextField field={ \.title } />`:** a child component can't see
  the parent's model, so Swift can't tell what `\.title` belongs to.
- **Macro-generated field names:** catch typos at build time, but add machinery
  that a round-trip test replaces.
- **Errors beside each field:** Prose doesn't show them.

## Consequences

- **#211** shrinks to `datetimeLocal`, the round-trip test approach and the
  textarea tests. Its component, per-field error and compile-error criteria go.
- **#210** adds the two CSRF members.
- **#208** accepts dates with and without seconds.
- **#212 and #213** generate plain HTML forms, round-trip tests and the error
  box.
- `needs-adr` comes off #211. It stays on #210 until #202 is accepted.
- **CumulusView and CumulusCore** only. No new dependencies, no migrations.
