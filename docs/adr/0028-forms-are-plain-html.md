# 0028 — Forms are plain HTML, with CSRF values from `RenderContext`

**Status:** accepted · 2026-12-02 · supersedes 0002's form-binding line only;
extends 0006 and 0027. ADR 0004's `<Form model>` example no longer
applies; its children design stands

Issue #201. M2 ports Prose's first three forms: post, setup and sign-in. This
record decides how a template writes a form. It uses the flat field names and
`FormOutcome` of ADR 0027.

## The surface

### Post form

Ported from `admin/posts/_form.html.erb` and `_settings_fields.html.erb`, with
classes left out. The new and edit pages share one fields component, so each
name is typed once. It holds every `Draft` field, because ADR 0027 resets any
field a form doesn't send.

`app/views/components/post_fields.html`:

```html
@template(post: Post, categories: [Category])
<label for="title">Title</label>
<textarea id="title" name="title" rows="1">
{ post.title }</textarea>

<label for="subtitle">Subtitle</label>
<textarea id="subtitle" name="subtitle" rows="1">
{ post.subtitle }</textarea>

<label for="bodyHTML">Body</label>
<textarea id="bodyHTML" name="bodyHTML">
{ post.bodyHTML.value }</textarea>

<label for="status">Status</label>
<select id="status" name="status">
  @for status in post.status.formOptions {
    <option value={ status.rawValue } @if status == post.status { selected }>{ status.rawValue }</option>
  }
</select>

<label for="publishedAt">Publish at</label>
<input id="publishedAt" type="datetime-local" step="1" name="publishedAt"
       value={ post.publishedAt?.datetimeLocal }>

<label for="slug">Slug</label>
<input id="slug" name="slug" value={ post.slug }>

<label for="categoryID">Category</label>
<select id="categoryID" name="categoryID">
  <option value="">No category</option>
  @for category in categories {
    <option value={ category.id.hexString } @if category.id == post.categoryID { selected }>{ category.name }</option>
  }
</select>

<label><input type="checkbox" name="featured" value="1" @if post.featured { checked }> Featured</label>
<label><input type="checkbox" name="showTOC" value="1" @if post.showTOC { checked }> Table of contents</label>

<label for="metaDescription">Meta description</label>
<textarea id="metaDescription" name="metaDescription" rows="3" maxlength="160">
{ post.metaDescription }</textarea>
```

`app/views/admin/posts/edit.html`:

```html
@template(post: Post, savedSlug: String, categories: [Category], errors: [String])
<form id="post_form" action={ Routes.adminPosts.path(savedSlug) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  <FormErrors messages={ errors } />
  <PostFields post={ post } categories={ categories } />
  <button>Save</button>
</form>
```

`app/views/admin/posts/new.html` posts to the collection and has no `_method`:

```html
@template(post: Post, categories: [Category], errors: [String])
<form id="post_form" action={ Routes.adminPosts.path() } method="post">
  { context.csrfTokenField }
  <FormErrors messages={ errors } />
  <PostFields post={ post } categories={ categories } />
  <button>Create</button>
</form>
```

Both pages take `categories`, which ADR 0027's `render` calls don't show.
`formOptions` is app code (decision 2).

### Sign-in form

`alert` is ADR 0027's placeholder, which #202 settles.

```html
@template(alert: String?)
<form id="session_form" action={ Routes.adminSession.path() } method="post">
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

App code in `app/views/components/form_errors.html`, ported from
`admin/shared/_form_errors.html.erb`:

```html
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

So every form gets a round-trip test. #211 adds the helper, `RenderedForm`, to
CumulusTesting:

```swift
@Test func editFormRoundTrips() throws {
    let post = Post.filled                       // app fixture: every Draft field set
    let context = RenderContext(csrfToken: "test")
    let html = AdminPostsEdit(post: post, savedSlug: post.slug, categories: [.filled], errors: [])
        .renderedHTML(context: context)

    let form = try RenderedForm(html, id: "post_form")
    let draft = try form.decode(Post.Draft.self)
    #expect(form.unsetFields(of: draft).isEmpty)
    #expect(form["authenticity_token"] == "test")
    #expect(form["_method"] == "patch")          // the new page expects nil

    var saved = post
    saved.apply(draft)
    #expect(saved == post)
}
```

`RenderedForm` acts like a browser submitting the page:

- It reads names and values from the rendered HTML, never from the test.
- It reads one form, plus controls elsewhere with a matching `form="…"`.
- It skips disabled controls and unchecked boxes. A select with nothing
  selected submits its first option.
- It decodes the character references Cumulus writes (`&amp;`, `&lt;`, `&gt;`,
  `&quot;`, `&#39;`).
- It drops the newline right after `<textarea>` and sends newlines as `\r\n`.
- `decode` uses the same decoder as `req.form`.
- `unsetFields(of:)` lists every nil optional and false `Bool`. This catches a
  misspelt name, and a new `Draft` field the form or fixture doesn't cover.

It is a small scanner for HTML the app itself rendered. No HTML parser is in
the dependency graph, and this doesn't add one.

The fixture's dates are whole seconds. Its value for every select is **not** the
first option (a published post, not a draft). Otherwise a form that selects
nothing would still pass. Every form has an `id`.

**CumulusTesting becomes a library product.** Today it is in no product, so apps
can't import it. #211 publishes it, adds it to the app template's `AppTests`, and
has it depend on CumulusCore directly to reach the `req.form` decoder. Its public
names become visible to apps, so #211 repeats ADR 0024's name check for them.
`TestDatabase` is not for apps: it defaults to Cumulus's own `cumulus_test`
database, so #211 narrows it and its members to `package` access. Prose-swift's
`AppTests` adds CumulusTesting when its forms are ported. Apps link it only in
tests.

**A select must offer the stored value.** Otherwise the browser submits the
first option, and saving an already scheduled post would turn it into a draft.
The test uses one status, so it can't catch this. In the port, `formOptions`
adds `.scheduled` only when the post already has it. #218 tests that. After a
422, the option follows the submitted status. So a scheduled post changed to
published loses the option until the page is reloaded. M3 settles this when it
offers scheduling.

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

- Both are empty when there is no token. The token is HTML-escaped.
- The render entry point fills them, so no action signature changes (ADR 0006).
- Vendored Turbo 8.0.23 sends `X-CSRF-Token` on unsafe requests. It reads the
  cookie named by `csrf-param` first, then the `csrf-token` meta tag.
- `RenderContext.init` gains `csrfToken: String? = nil`, which fills both.
- **A form without the field can still work**, because Turbo sends the header.
  It fails with JavaScript off or `data-turbo="false"`. The round-trip test
  therefore checks for the field.
- Turbo matches that cookie by the start of its name, so no cookie's name may
  begin with `authenticity_token`.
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
module. Any app with a controller does. Swift's `MemberImportVisibility`
feature would break this; no manifest here turns it on.

### 6. Textareas take plain text

`{ post.bodyHTML }` inside a `<textarea>` is **unsafe**: `SafeHTML` is written
raw, so a `</textarea>` in it ends the box. Write `{ post.bodyHTML.value }`.
#218 tests this.

**Put the value on the line after `<textarea …>`.** Browsers drop a newline
right after that tag, so a value that starts with one would lose it. The extra
line break is the one dropped. Rails does the same. #211 tests it.

### 7. `req.form` turns `\r\n` into `\n`

Browsers submit text with `\r\n` line endings. Without this, a stored `a\nb`
changes on its first edit, and the length check disagrees with `maxlength`.
It applies to every string in the form and extends ADR 0027 decision 3. #208
implements it.

## Evidence

Probe, 2026-12-02: the repo's built template compiler, Swift 6.4.2, macOS, with
stand-in models, CSRF value and date helper. The new and edit pages above were
compiled with warnings as errors and run.

- **Plain HTML:** worked, including escaping, selected options, a checkbox, a
  date and a nil value. The raw textarea breakout was seen.
- **Template-written KeyPath field:** a plain `KeyPath` failed, because it isn't
  `Sendable`. Written as `KeyPath<…> & Sendable`, it compiled for one model.
- **Generic template:** failed. The header can't declare type parameters.
- **Builder written in Swift:** worked for a text field and a select, with typos
  and wrong types caught on the template line. Its field names were handwritten
  where a macro would go.
- **Cross-module date helper:** worked once another file imported the module.
- **Textarea newline:** with the value on the next line, the extra newline is
  rendered. `unsetFields`' method found a nil optional and a false `Bool`.
- **Not probed:** Linux, browsers, the real decoder, `RenderedForm`'s HTML
  scanner, importing CumulusTesting from an app, and `TestDatabase` at `package`
  access.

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

- **#211** becomes `datetimeLocal`, `RenderedForm`, the CumulusTesting product
  and the textarea tests.
  Its component, per-field error and compile-error criteria go.
- **#210** adds the two CSRF members.
- **#208** accepts dates with and without seconds, and normalizes newlines.
- **#218** tests the textarea escape and the scheduled option.
- **#212 and #213** generate plain HTML forms, round-trip tests and the error
  box.
- `needs-adr` comes off #211. It stays on #210 until #202 is accepted.
- **CumulusView, CumulusCore and CumulusTesting** only, plus the CumulusTesting
  product and the app template's manifest. No new outside dependencies, no
  migrations.
