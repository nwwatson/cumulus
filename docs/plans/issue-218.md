# Issue #218: Port: admin posts — index, new/create, edit/update, destroy; publishing makes a post live

Planned against cumulus `origin/master` e63858f, prose-swift `master`
6680dc7 (after #217, prose-swift PR #12) and prose-rails `master` c176ff7.
"Read" means checked in a source file during planning. "Probed" means built
or run during planning, on Swift 6.4.2 / macOS against a real MongoDB, in a
scratch copy of prose-swift pointed at this worktree (the real checkout was
not touched). "Oracle" means run under Ruby with the Rails gems installed on
this machine (see "The Rails oracle"). What was not probed is listed at the
end of Understanding.

## Understanding

Give the Swift admin Prose's posts screens: a listing with status tabs and
search, a new page, an edit page and delete, behind sign-in, in #217's admin
layout. Saving cleans the body with ADR 0031's sanitizer and recomputes the
fields M1 took from the importer (`bodyPlain`, `readingTimeMinutes`,
`tableOfContents`, heading anchors). Publishing sets `publishedAt`, so the
post appears on the public routes at once.

The work lands in **two repositories**, as #216 and #217 did:

1. **prose-swift** (`~/Projects/full-stack-vapor/prose-swift`, GitHub
   `nwwatson/prose-swift`, default branch `master`): the scaffold output and
   every edit to it, the derivations, the tests. PR title:
   "Port the admin posts screens (cumulus#218)".
2. **cumulus** (the branch this plan is committed on): this plan, the M2
   ledger ticks, one section in `docs/security/html-sanitizer-audit.md`, the
   agent-memory files, and issue comments. No file under `Sources/` or
   `Tests/` is expected to change.

The Rails source is `~/Projects/full-stack-vapor/prose-rails`. It is now a
git checkout of the public `nwwatson/prose` (older notes call it a plain
copy). Files read for this plan:
`app/controllers/admin/posts_controller.rb`,
`app/controllers/concerns/admin/editor_resource.rb`,
`app/views/admin/posts/{index,new,edit,_form,_settings_fields}.html.erb`,
`app/views/admin/shared/{_page_header,_empty_state,_form_errors}.html.erb`,
`app/views/shared/_custom_select.html.erb`,
`app/views/layouts/{admin_editor,_admin_sidebar_content}.html.erb`,
`app/views/layouts/editor/{_head,_top_bar}.html.erb`,
`app/views/admin/dashboard/show.html.erb`, `app/views/posts/show.html.erb`,
`app/models/post.rb`, `app/models/post/{publishable,searchable,notifiable}.rb`,
`app/models/concerns/{sluggable,publishable}.rb`,
`app/services/toc_extractor.rb`, `app/helpers/admin_helper.rb`,
`app/javascript/controllers/{autogrow,status_toggle,paste_embed}_controller.js`,
`config/importmap.rb`, `config/locales/en.yml`,
`test/controllers/admin/posts_controller_test.rb`,
`test/services/toc_extractor_test.rb`, and, from the gems Prose pins,
`lexxy-0.9.32` (`app/assets/javascript/lexxy.js`, stylesheets) and
`actiontext-8.1.3.1` (`lib/action_text/plain_text_conversion.rb`).

### What the probe found

The port's command was run in the scratch copy, and then a rough prototype
of the whole flow was written over its output.

**The scaffold ran as ADR 0033 says it would.**

```text
skip    app/models/Post.swift
create  app/models/Post+Draft.swift
identical  app/controllers/admin/Admin.swift
create  app/controllers/admin/AdminPostsController.swift
create  app/config/admin_posts_routes.swift
create  app/views/admin/posts/{index,show,new,edit}.html
create  app/views/components/admin/{post_item,post_fields}.html
skip    app/views/components/form_errors.html
create  Tests/AppTests/AdminPostsTests.swift
create  Tests/AppTests/AdminPostsFormTests.swift
```

Its compile errors arrive in waves, because swiftc stops at the first
failing batch: first `type 'Layouts' has no member 'Application'` in the
four pages; then `missing argument for parameter 'from' in call` at both
`Post()` calls; then, in `Post+Draft.swift`, `cannot assign value of type
'String' to type 'SafeHTML'` (the edit #215 wanted forced) and `value of
optional type 'String?' must be unwrapped` (the slug); then the test
fixture (`missing arguments for parameters 'bodyPlain', 'authorID'`).

**One thing compiled that should not have.** The generated fields component
writes `{ post.bodyHTML }` inside `<textarea>`. The model's field is
`SafeHTML`, which renders raw, so this is the textarea breakout ADR 0028
decision 6 warns about, and the compiler says nothing. ADR 0033 claims a
compile error "at each place the existing model differs"; this is the place
where there is none. It is a generator gap (divergence row 11), not a
blocker: the port writes `{ post.bodyHTML.value }` and pins it.

**The prototype works end to end with no framework change.** With a
slug-keyed `Resources` and no `show`, the edited `Draft`/`apply`,
validations, the two hooks and plain pages, a request test through
`AdminBrowser` and `TestBrowser` printed:

- create with only a title: 303 to `/admin/posts/hello-world/edit`, stored
  as a draft, "Post created." on the edit page;
- update with `status=published` and no date: `publishedAt` set, and
  `/posts/hello-world`, `/` and `/feed` all show the post in the same
  process;
- a body holding `<script>`, `<img onerror>`, a `javascript:` link and a
  stray `</textarea>` is stored as
  `<h2>One</h2><p>x <img src="x"><a>j</a></p><h2>One</h2><h2>Three</h2>`, and
  the edit page's `bodyHTML` read by `RenderedForm` equals the stored body;
- a colliding slug: 422 with "Slug has already been taken"; a second "Hello
  World" with a blank slug gets `hello-world-1`;
- a tokenless POST: 422; signed out: 303 to `/admin/session/new`;
  `GET /admin/posts/<slug>` (no show): 404;
- delete: 303 to `/admin/posts`;
- the route table's non-GET rows: `POST /admin/setup`, `POST` and `DELETE
  /admin/session`, `POST /admin/posts`, `PATCH`, `PUT` and `DELETE
  /admin/posts/:slug`.

The whole existing suite (226 tests) still passed with the prototype in
place, apart from `PagesControllerTests.swift:122-123`
(`/assets/tailwind.css`), which fails on `master` too. So adding
validations and hooks to `Post` moves no existing pin: every existing test
writes posts with `insert`, which runs neither.

**Sanitizer facts** (probed with `HTMLSanitizer(embeds: [youTube])`):

- Output text carries only `&amp;`, `&lt;`, `&gt;` and `&nbsp;`; attribute
  values add `&quot;`. `"` and `'` in text stay literal, and every other
  reference is decoded (`&copy;` comes out as `©`). This is ADR 0031
  decision 4's grammar, and it is what makes a small scanner in app code
  exact (decision 5 below).
- A heading inside a heading stays nested: `<h2>a<h3>b</h3></h2>` comes out
  unchanged.
- `<table><tr><td>a</td><td>b</td></tr></table>` comes out as `ab`: the
  cells' text is joined with nothing between.
- The removals for cumulus's Lexxy-shaped fidelity inputs are listed under
  decision 6.

**No framework gap blocks the port.**

### The Rails oracle

This machine has Ruby 4.0.10 with `activesupport`/`actiontext` 8.1.4.1 and
`nokogiri` 1.19.7 at `~/.local/share/mise/installs/ruby/4.0.10/bin/ruby`
(no Prose bundle, so the app itself cannot boot). Prose's own
`TocExtractor` loads standalone, and
`ActionText::PlainTextConversion.node_to_plain_text` runs on a Nokogiri
fragment. `plain_text_conversion.rb` is byte-identical between 8.1.4.1 and
Prose's pinned 8.1.3.1 (diffed). Run it with `LC_ALL=en_US.UTF-8`: without
it Ruby reads stdin as US-ASCII and JSON parsing fails on the first accent.

Values the oracle gave, which the tests pin (step 8 regenerates them):

| Body | Oracle result |
|---|---|
| `<h2>Title</h2><p>One &amp; two &lt;three&gt;</p><p>Second<br>line</p>` | plain `"TitleOne & two <three>\n\nSecond\nline"`, 6 words |
| `<ul><li>a</li><li>b<ul><li>c</li></ul></li></ul><ol><li>x</li><li>y</li></ol>` | plain `"• a\n• b\n  • c\n\n1. x\n2. y"` |
| `<blockquote><p>said</p></blockquote><p>after</p>` | plain `"“said”\n\nafter"` |
| `<figure><img src="/a.png" alt="Alt"><figcaption>Cap</figcaption></figure><p>x</p>` | plain `"[Cap]x"` |
| `<div class="trix-content"><p>a</p><p>b</p></div>` | plain `"a\n\nb"` |
| `<p>a&nbsp;b c</p>` | plain `"a\u{A0}b c"`, **2** words |
| empty body | plain `""`, 0 words, reading time 1 |
| 238 words in one `<p>` | reading time 1 |
| `<h2>` of 120 words then `<p>` of 119 | 238 words, reading time 1 (the heading's last word and the paragraph's first are one word) |
| `<h2>Summary</h2><p>a</p><h2>Summary</h2><h3>Summary</h3><h4>  What's New? </h4><h2>???</h2><h2>C++ &amp; Rust</h2>` | TOC `(2,"Summary","summary")`, `(2,"Summary","summary-2")`, `(3,"Summary","summary-3")`, `(4,"What's New?","whats-new")`, `(2,"???","heading")`, `(2,"C++ & Rust","c-rust")` |
| `<h2>One</h2><p>x</p><h3>Two</h3>` | two entries, `has_toc?` false, no ids written |
| `<h2>A&nbsp;B</h2>` | text `"A\u{A0}B"`, id `ab` |
| `<h2>Café Time</h2>` (precomposed) / (`e` + U+0301) | ids `caf-time` / `cafe-time` |
| `<h2>Tabs\tand\nlines</h2>` | id `tabs-and-lines` |
| `<h2>a<h3>b</h3></h2><h2>c</h2><h2>d</h2>` | `(2,"ab","ab")`, `(3,"b","b")`, `(2,"c","c")`, `(2,"d","d")` |
| `"Café au lait".parameterize` | `cafe-au-lait` |
| `"snake_case tips".parameterize` | `snake_case-tips` |
| `"???".parameterize` | `""` |

### Decisions

**1. Decision 4, recorded before the work starts: the body editor is a
`<textarea>` of HTML. Lexxy is not vendored in M2.**

The issue's first choice was Lexxy through the importmap. The evidence
against it, all read from the pinned `lexxy-0.9.32.gem` (sha256 `f4139804…`,
matching `Gemfile.lock`), not run in a browser:

- **Saving an existing post through Lexxy would delete its images.**
  Lexxy's `importDOM` turns every `<img>` into an `ActionTextAttachmentNode`
  (`lexxy.js:10313`), whose `exportDOM` writes `<action-text-attachment …>`
  (`lexxy.js:10414`). ADR 0031 strips that element until M5. Every imported
  and seeded body stores plain `<figure><img>`.
- **It would delete YouTube embeds too.** Lexxy has no node for `<iframe>`
  (the word appears only in bundled Prism and marked tables). Prose makes an
  embed by posting the pasted URL to `admin/youtube_videos` and inserting
  the returned attachment (`paste_embed_controller.js`): M5.
- **Its toolbar offers what the sanitizer removes**: tables, strikethrough,
  underline, highlight colours, code-block languages, list numbering
  (`docs/security/html-sanitizer-audit.md`, "Planned losses"). A WYSIWYG
  editor whose output changes on save is worse than a box of HTML that says
  what it is.
- **Uploads need Active Storage**: one dynamic
  `import('@rails/activestorage')` for `DirectUpload` (`lexxy.js:13670`).
  It can be turned off (`attachments`), but then images cannot be added at
  all.
- **Nothing here can test it.** `<lexxy-editor>` is a form-associated
  custom element (`lexxy.js:17456`, `setFormValue` at `:17916`), so the
  value exists only in a browser. `RenderedForm` reads `input`, `select` and
  `textarea`. ADR 0028's round-trip test, the `</textarea>` criterion and
  "round-trips through edit unchanged" are all written for a textarea, and
  ADR 0028's accepted surface is `<textarea id="bodyHTML" name="bodyHTML">`.
- It is 1.0 MB of JavaScript (625 KB minified) plus a stylesheet that
  `@import`s two siblings; whether the digest step keeps such imports
  working was not probed.

Lexxy belongs with the things it needs: attachments and paste embeds (M5),
or autosave and versions (M4). Step 14 files that issue. Step 1 records
this decision on #218 before any code.

**2. Delete is a form, not `data-turbo-method="delete"`.** The issue says
the latter; Prose has `button_to … method: :delete, data: { turbo_confirm:
… }` (`_settings_fields.html.erb:139`), a POST form with `_method=delete`
and the token. #217 found the same for sign-out and kept the form. The port
writes `<form id="delete_post_form" class="button_to" …>` with
`data-turbo-confirm` on the button, as Rails does. Vendored Turbo 8.0.23
reads the attribute from the submitter, then the form (read in
`vendor/javascript/turbo.min.js`). The form works without JavaScript and
sits after `post_form`, never inside it. **(Interpretation, flagged.)**

**3. The author is the signed-in user's identity.** `Post.authorID` holds
an `Identity` id (M1's author pages load `Identity.find(\.id,
post.authorID)`), so "the author set from the current user" is
`Current.user.value.identityID`. Rails' `current_user.posts.build` reaches
the same identity through `user.identity`.

**4. The pages use `Layouts.Admin`; fields are one column.** Rails renders
new and edit in `admin_editor`: a full-screen writing area, with the
settings in a drawer whose controls carry `form="post_form"`. The issue
fences that layout and the autosave it exists for. The port puts
`_form.html.erb`'s writing area and `_settings_fields.html.erb`'s M2 fields
inside one `<form id="post_form">` in the admin layout, with a Save button
(Rails has none: it autosaves). Rails' `custom-select` and `status-toggle`
controllers are not ported; each select is a plain `<select>`, and the
"Publish at" field is always visible. `autogrow_controller.js` (12 lines)
is ported, because the title and subtitle are `rows="1"` textareas with
`overflow-hidden`.

**5. Derivations follow Rails' code, not the issue's summary of it.**

- *`bodyPlain`* is Action Text's `to_plain_text`
  (`post/searchable.rb:57`), not tag stripping. Its rules are small and are
  listed in step 6. One of them is a wart worth knowing: `h2`–`h6` are not
  blocks, so a heading runs into the paragraph after it (`TitleOne`). It is
  ported as is, so reading times and teasers match the imported posts.
- *Reading time* is `[(body_plain.split.size / 238.0).ceil, 1].max`. Ruby's
  `split` splits on ASCII whitespace only; a non-breaking space joins two
  words.
- *The table of contents* is `TocExtractor`: every `h2`–`h4`, text
  stripped, ids deduplicated with `-2`, `-3`. Rails computes it at render
  time; M1's export stored the result, and this issue computes the same
  thing on save.
- *Anchors* are written only when `showTOC` is on and there are at least
  three headings (`posts/show.html.erb:45`,
  `script/rails-export/lib/prose_export.rb:168`). Otherwise every `h2`–`h4`
  `id` is removed, which is what Rails serves. `tableOfContents` always
  holds every heading, as the export's `toc` does.
- *Order* is ADR 0031 decision 3: sanitize; compute from the clean HTML;
  rewrite ids `String` → `String`; sanitize again.

The issue's exit ("if a careful scanner cannot meet the criteria, file a
`kind:gap`") is **not taken**: the scanner reads the sanitizer's canonical
output, which has no comments, no unquoted attributes, no unbalanced tags
and four text references. The oracle table above is what it must match.

**6. No allowlist addition: each loss in the editor-feature fixture is a
planned loss.** Probed removals for the features the issue lists:

| Feature | Removed |
|---|---|
| headings | `dir` on `h2`/`p` (and any `id` not shaped like a TOC id) |
| lists | `start` on `ol`; `value` on `li` |
| code blocks | `data-language`, `data-highlight-language`, `spellcheck` on `pre`; `style` on `code` |
| links | `target`, `rel` |
| images | nothing, except `style` on inline formatting in a caption |
| YouTube embed | nothing |
| tables | `table`, `colgroup`, `col`, `tbody`, `tr`, `th`, `td` (text kept) |

Production Prose removes the same things today (the audit's Lexxy
section), and with a textarea no editor emits them unasked. Each addition
is a security decision that should arrive with the editor that needs it,
as an `extends 0031` record. The audit's "Planned losses" list names
tables, `data-language`, `style`, `start`/`value`, `dir`, `target`/`rel`.
It does not name `data-highlight-language`, `spellcheck`, `colgroup` or
`col`, so step 13 adds them there. The visible cost: a table an admin types
is flattened, with cell text run together. The README says so.

**7. Validation messages are Rails', including the doubled one.** Rails
checks, in order: title presence, meta description length, slug presence,
slug uniqueness, slug format. Prose's `format:` has no `allow_blank`, so a
blank slug yields both "Slug can't be blank" and "Slug must be URL-safe
(lowercase letters, numbers, hyphens)" (run under ActiveModel 8.1.4.1 during planning: a blank title and slug
give "Title can't be blank", "Slug can't be blank", then the URL-safe
message). Cumulus's `.format` passes a blank value (ADR 0030 decision
3), and the probe showed only the first. The criterion asks for Prose's
messages, so a `.custom` rule adds the second when the slug is blank. A
blank slug reaches validation only when the title is blank too, or when the
title has no ASCII letter or digit (`???`).

**8. Slugs come from the framework's `String.parameterized`.** It agrees
with Rails on the oracle's ASCII cases (`Hello, World!` → `hello-world`,
`C++ & Rust` → `c-rust`, `???` → `""`). It differs in two: no
transliteration (`Café au lait` → `caf-au-lait`; Rails `cafe-au-lait`) and
`_` becomes `-` (Rails keeps `snake_case-tips`, which then fails Prose's
own format rule). The criterion ("a slug derived from the title") is met
either way and no content exists whose URL must match, so this is filed as
a non-blocking gap (step 14), not fixed first.

**9. `publishedAt` defaults to the write's instant, cut to the whole
second.** The form carries whole seconds (ADR 0028 decision 5). A date with
a fraction would change on the first edit after publishing, and "back to
draft keeps `publishedAt`" would hold only approximately. Cutting down keeps
`publishedAt <= now`, which `Post.live` needs.

**10. What the fenced fields do on save.** `tagIDs`, `visibility`,
`featuredImagePath` and `lovesCount` are not in `Draft`, so `apply` leaves
them and `save` writes back what was loaded. `scheduled` stays decodable
(the enum keeps the case, and a scheduled post's own form submits it); the
form offers it only for a post that has it. Rails' `future:` validation on
`published_at` applies only to scheduled posts whose date changed, needs
dirty tracking, and belongs to M3.

**11. The sidebar gains "All Posts" only.** Rails also has Published,
Scheduled and Drafts sub-links. They are `?status=` links whose active
state compares the query string; `Current.pagePath` holds the path only.
The index page's tabs do the same job. Left out (Non-Goals).

### What the generator's output needed (evidence for #213)

Class is one of: **port-only** (Prose's behaviour, expected by ADR 0033),
**generator gap** (a fault to file), **generator nit** (cosmetic).

| # | Edit | Class |
|---|---|---|
| 1 | `Post()` does not exist: `Post(authorID:)` | port-only (ADR 0033 edit 1) |
| 2 | `App.Post.filled` in the tests does not compile | port-only (edit 1) |
| 3 | `status` added to `Draft`, `apply` and the fields | port-only (edit 2) |
| 4 | `apply` assigns `String` to `SafeHTML`: call the sanitizer | port-only, forced by the compiler (edit 3) |
| 5 | `self.slug = draft.slug` assigns `String?` to `String` | port-only |
| 6 | `param: "slug"`, `find(\.slug, …)`, `savedSlug` | port-only (edit 4) |
| 7 | `show`, its page, `AdminPostItem` and their tests deleted; redirects to edit; Prose's notices | port-only (edit 5) |
| 8 | category text input becomes a select | port-only (edit 6) |
| 9 | route moved into the signed-in group; tests sign in | port-only (edit 7) |
| 10 | `Layouts.Application` → `Layouts.Admin` | port-only (edit 8) |
| 11 | **`{ post.bodyHTML }` in a `<textarea>` (and in `post_item.html`) compiles when the skipped model's field is `SafeHTML`, and renders raw** | **generator gap** |
| 12 | labels "Body html" and "Show toc" for `bodyHTML` and `showTOC` | generator nit |
| 13 | the generated request suite deletes every `posts` document in the app's default test database and says it is the only writer; prose-swift has other writers, so the suite moves to its own database | port-only, worth a line in the generated comment |
| 14 | "add Post.self to `app.cumulus.models`" is printed for a skipped model that is already registered | generator nit |
| 15 | index gains tabs, search, Prose's table; hooks gain the derivations | port-only (edit 9) |

A hunk in the final diff that matches no row stops the work until it has a
row.

### Spellings in the issue that are out of date

- `-> Rendered` in the API sketch is `-> some AsyncResponseEncodable`.
- The controller file is `app/controllers/admin/AdminPostsController.swift`
  (ADR 0034), and the fields component is `AdminPostFields`
  (`components/admin/post_fields.html`), not ADR 0028's `PostFields`.
- "New post" is "New Post" in Rails (`admin.posts.index.new_post`).
- `/feed` and `/feed.xml` are the same action; tests use `/feed`.

### Not probed

- **Swift 6.2 on Linux.** The image build in `bin/demo-m1` is the proof
  (step 11).
- **Tailwind.** No v4 binary can run on this machine (#217). The image
  build is the proof (step 11).
- **Browsers.** Turbo's confirm dialog and the autogrow controller were
  read, not run.
- **The real derivations.** The prototype's `bodyPlain` was a placeholder
  regex. The scanner is specified from the oracle, not prototyped.
- Rails itself was read; only `TocExtractor`, `PlainTextConversion` and
  `parameterize` were run.

## Milestone

**M2 — Admin CRUD** (PRD §5, epic #19). This is M2's acceptance line: an
admin writes and publishes a post through the Swift admin. The Prose need
is `Admin::PostsController` with its views. #219 (the M2 demo) drives
these screens.

## ADR Coverage

**No new app-developer-facing API.** Everything is app code in prose-swift
on accepted decisions:

- ADR 0026 and 0030: `create`/`save`/`delete`, `validations`,
  `beforeValidation`, `beforeSave`, `WriteContext`, the duplicate-key
  mapping;
- ADR 0027: `Resources(in:param:…)`, `_method`, `req.form`, `FormOutcome`,
  `savedSlug`;
- ADR 0028: plain HTML forms, one fields component, `RenderedForm`, the
  textarea rules, `formOptions`, `datetimeLocal`;
- ADR 0029 and 0032: `RequireAuthentication`, flash, the form token,
  `TestBrowser`;
- ADR 0031: `HTMLSanitizer`, `Embed`, `removals(in:)`, the save order, the
  canonical grammar the scanner reads;
- ADR 0033 and 0034: the scaffold command, `--skip`, the file names;
- ADR 0016: `query.text(_:)`; ADR 0010: `Namespace`, `Group(before:)`,
  `RequestLocal`.

No ADR is missing, and no `extends 0031` record is written (decision 6).

## Files to Touch

### cumulus (the branch this plan is committed on)

- `docs/plans/issue-218.md` — this plan.
- `docs/issues/m2/README.md` — tick `#218` and its two sub-boxes.
- `docs/security/html-sanitizer-audit.md` — a short "#218: the
  editor-feature check" section with decision 6's table, and
  `data-highlight-language`, `spellcheck`, `colgroup`, `col` added to
  "Planned losses".
- `.claude/agent-memory/issue-planner/*.md` — the memory files this session
  changed, staged by explicit path.

Nothing under `Sources/` or `Tests/`. If that stops being true, see step
2's fallback.

### prose-swift — generated, then edited

- `app/models/Post+Draft.swift` — `Draft` gains `status`; `apply` sanitizes
  the body and unwraps the slug.
- `app/controllers/admin/AdminPostsController.swift` — six actions, by
  slug; index with filter and search.
- `app/config/admin_posts_routes.swift` — `Routes.adminPosts`: `in: admin`,
  `param: "slug"`, no `show`.
- `app/views/admin/posts/index.html` — Prose's listing.
- `app/views/admin/posts/new.html`, `edit.html` — the form pages; edit also
  holds the delete form.
- `app/views/components/admin/post_fields.html` — `AdminPostFields(post:
  Post, categories: [Category])`: every `Draft` field.
- `Tests/AppTests/AdminPostsTests.swift` — request tests, rewritten onto
  `AdminBrowser` and the suite's own database.
- `Tests/AppTests/AdminPostsFormTests.swift` — round trips, the textarea
  pin, the scheduled option.

### prose-swift — generated, then deleted

- `app/views/admin/posts/show.html` and
  `app/views/components/admin/post_item.html` — Prose has no show page.

### prose-swift — new

- `app/models/Post+Sanitizer.swift` — `HTMLSanitizer.post` and
  `HTMLSanitizer.Embed.youTube` (ADR 0031's surface).
- `app/models/Post+Write.swift` — `init(authorID:)`, `validations`,
  `beforeValidation` (slug), `beforeSave` (publish date, derivations),
  `enum Slug { static var format }`.
- `app/helpers/CanonicalHTML.swift` — a tokenizer and a small node tree
  for the sanitizer's output. UTF-8 bytes, never `Character`.
- `app/helpers/PlainText.swift` — Action Text's `to_plain_text` rules and
  the word count.
- `app/helpers/TocExtractor.swift` — `TocExtractor`: entries, ids, and
  the id rewrite.
- `app/helpers/AdminPostRow.swift` — one listing row: the post, its
  author's name, its date text.
- `app/views/components/admin/status_badge.html` — `AdminStatusBadge(status:
  Post.Status)`: Rails' `status_badge` with `post_status_color`.
- `app/javascript/controllers/autogrow_controller.js` — copied from Prose.
- `Tests/AppTests/AdminPostsViewTests.swift` — whole-document pins for
  index, new and edit.
- `Tests/AppTests/PostDerivationsTests.swift` — the oracle fixture.
- `Tests/AppTests/PostSanitizerTests.swift` — the editor-feature fixture
  and its removals.
- `Tests/AppTests/Support/AdminPostsTestDatabase.swift` — the suite's own
  database, with indexes.
- `Tests/AppTests/Fixtures/post-derivations/cases.json` — bodies and the
  oracle's answers.
- `Tests/AppTests/Fixtures/editor-features/body.html` — one body using each
  feature the issue lists.
- `script/rails-oracle/post_derivations.rb`, `script/rails-oracle/README.md`
  — the oracle and how to run it.

### prose-swift — changed

- `app/models/Post.swift` — the doc comment only: the derived fields are
  computed on save now.
- `app/models/Post+View.swift` — `Post.Status.formOptions` (a property).
- `app/config/routes.swift` — `adminPosts` in the signed-in group.
- `app/views/components/admin_sidebar.html` — the "Content" heading and the
  "All Posts" link.
- `app/helpers/AdminIcon.swift` — `case document`.
- `app/views/admin/dashboard/show.html` — each title links to its edit
  page.
- `app/views/components/form_errors.html` — a `heading: String?` prop.
- `app/views/admin/setup/new.html` — passes `heading={ nil }`.
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-document pin and the
  nav expectation.
- `Tests/AppTests/AdminDashboardTests.swift` — the edit links.
- `Tests/AppTests/AppTests.swift` — the importmap pin gains
  `controllers/autogrow_controller`.
- `Tests/AppTests/AuthFormTests.swift` or wherever the setup page's error
  box is pinned — only if the new prop changes its whitespace.
- `README.md` — the Admin section.
- `bin/demo-m1` — the stylesheet check gains the posts pages' classes.

## Order of Operations

### Before any code

1. **Record decision 1 on #218** as a comment: the body editor is a
   textarea, with the five reasons. The issue asks for this before the work
   starts.
2. **Baselines.**
   - prose-swift: `git checkout master && git pull --ff-only` (expect
     6680dc7 or later), then branch `issue-218-admin-posts`.
   - `git -C ~/Projects/full-stack-vapor/cumulus pull --ff-only`. The main
     checkout is prose-swift's dependency (`path: "../cumulus"`); it was at
     e63858f during planning. Never point prose-swift's manifest at a
     worktree.
   - Run prose-swift's `bin/check` on `master` with MongoDB up and record
     the result. Known failures that are not this issue's:
     `PagesControllerTests.swift:122-123` (no built `tailwind.css`) and,
     intermittently, `TaxonomyControllerTests.swift:94` (prose-swift #11).
   - **Fallback, only if the port turns up a framework fault that blocks
     it:** stop. File the gap in `nwwatson/cumulus` (`kind:gap`, its area,
     `needs-adr` if it adds app-facing API, in which case `/design-api`
     runs first). Fix it on the cumulus branch with tests and `bin/check`,
     then `git -C ~/Projects/full-stack-vapor/cumulus checkout --detach
     <that branch>`, re-detach after each cumulus commit,
     and restore `master` when done. The cumulus PR then merges first.
     Never work round the fault in prose-swift.

### prose-swift

3. **Generate, and commit the output untouched.**

   ```bash
   swift build --package-path ../cumulus --product cumulus
   "$(swift build --package-path ../cumulus --show-bin-path)/cumulus" g scaffold Post \
     title:text 'subtitle:text?' bodyHTML:text 'slug:string?' 'published_at:datetime?' \
     'category:references?' featured:bool showTOC:bool 'meta_description:text?' \
     --namespace admin --skip
   ```

   Quote every spec ending in `?` (zsh). Expect the lines under "What the
   probe found". Commit them as they are, with a message saying the commit
   does not build and names the cumulus SHA. `git diff <that commit>` is
   then the evidence for the divergence table.
4. **Make it build: routes, model, controller.**
   - `admin_posts_routes.swift`: `Resources(in: admin, param: "slug",
     index:, new:, create:, edit:, update:, destroy:)`. In `routes.swift`,
     `Group(before: RequireAuthentication(), LoadAdminLayout()) { adminRoot;
     adminPosts }`. `Layouts.Admin` traps outside that group.
   - `Post+Sanitizer.swift`, as ADR 0031 writes it.
   - `Post+Write.swift`:
     - `init(authorID:)`: empty title and slug, `SafeHTML(trusted: "")`
       (a literal, no request data), a draft.
     - `validations`, in Rails' order: `.presence(\.title)`,
       `.length(\.metaDescription, max: 160)`, `.presence(\.slug)`,
       `.unique(\.slug)`, `.format(\.slug, Slug.format, message: "must be
       URL-safe (lowercase letters, numbers, hyphens)")`, then the
       `.custom` rule of decision 7.
     - `beforeValidation`: when the slug is blank and the title is not,
       `title.parameterized`, then `-1`, `-2`, … while another post
       (`\.id != id`) has it. Rails `Sluggable#generate_slug`.
     - `beforeSave`: decision 9's date when `status == .published` and
       `publishedAt == nil`; then step 6's derivations.
   - `Post+Draft.swift`: `status: Status` in `Draft`;
     `self.bodyHTML = HTMLSanitizer.post.sanitize(draft.bodyHTML)`;
     `self.slug = draft.slug ?? ""`. `Draft.bodyHTML` stays `String`.
   - The controller, as the prototype had it:
     - `index`: `?status=` accepts `published`, `draft` and `scheduled`
       (Rails' `case`; any other value lists all); `?search=` when not
       blank, through `text(_:)`; sorted by `updatedAt` descending; authors
       loaded in one `Identity.where(.in(\.id, …))` and `.byID()`.
     - `new`: `Post(authorID: Current.user.value.identityID)`.
     - `create`/`update`: `apply`, `create`/`save`, `ValidationFailed` →
       `.invalid(render(…))`; else `.redirect(to:
       Routes.adminPosts.editPath(post.slug), notice: "Post created.")` or
       `"Post updated."`.
     - `edit`/`update`/`destroy` take `slug: String` and use
       `Post.find(\.slug, slug, on:)`; a re-render passes `savedSlug: slug`.
     - `destroy`: `.redirect(to: Routes.adminPosts.path(), notice: "Post
       deleted.")`.
     - Every page takes `categories: try await Category.ordered.all(on:)`.
   - Delete `show.html`, `post_item.html`, and the show action.
5. **The pages.** Copy markup and classes from the ERB files; keep every
   class string in `.html` (whether Tailwind scans `.swift` is unprobed).
   - `post_fields.html`, in `Draft` order after the writing area:
     - title and subtitle: Rails' `rows="1"` textareas with their classes
       and placeholders ("Post title", "Add a subtitle..."),
       `data-controller="autogrow" data-action="input->autogrow#resize"`;
     - `<hr class="border-gray-200">`;
     - body: `<textarea id="bodyHTML" name="bodyHTML" rows="20" …>` with the
       value on the next line as `{ post.bodyHTML.value }`, a "Body (HTML)"
       label, monospace;
     - status: a `<select>` over `post.status.formOptions`, labels from
       `Status.label`, the stored one `selected`;
     - "Publish at": `datetime-local`, `step="1"`,
       `post.publishedAt?.datetimeLocal`. Rails' help text is about
       scheduling; write "UTC. Left blank, publishing sets it to now."
     - slug with Rails' placeholder and help ("auto-generated-from-title",
       "Leave blank to auto-generate from title.");
     - category: `<option value="">No category</option>` then one per
       category, `value={ category.id.hexString }`;
     - Featured and "Table of Contents" checkboxes, `value="1"`;
     - meta description: `rows="3" maxlength="160"`, Rails' placeholder and
       help.
     - Inputs take `admin_input_classes`' string.
   - `new.html` / `edit.html`: `@layout(Layouts.Admin(title: "New Post —
     \(Current.site.value.name)"))` (or "Edit Post — …"); Rails' page-header
     row with the `<h1>` and a "Posts" link back to the index; then
     `<form id="post_form" …>` with `{ context.csrfTokenField }` first, the
     `_method=patch` field on edit, `<FormErrors heading={ … } messages={
     errors } />`, `<AdminPostFields … />` and a primary "Save" button.
   - The error heading is Rails' `"N error(s) prevented this post from
     being saved:"` (`pluralize`: "1 error", "2 errors"), built in the
     page from `errors.count`. `FormErrors` shows the `<h3>` and the `mt-2`
     list when `heading` is set, and Rails' default `mb-6` wrapper with it;
     setup passes `nil` and keeps its markup (Rails passes
     `wrapper_class: ""` there).
   - `edit.html`, after `post_form`: the delete form of decision 2, in
     Rails' `border-t border-gray-200 pt-6` block, button text "Delete
     post", confirm text "Are you sure you want to delete this post?".
   - `index.html`: page header "Posts" with the "New Post" button; the GET
     search form (hidden `status` when set, placeholder "Search posts...",
     "Search" button); tabs All, Published, Drafts with Rails' active and
     inactive classes (no Scheduled tab); then Rails' mobile cards
     (`lg:hidden`) and desktop table (`hidden … lg:block`) over
     `[AdminPostRow]`, or the empty state ("No posts", "Get started by
     creating a new post.", "New Post"). The date is `publishedAt ??
     updatedAt` as `shortDate`. No pagination.
   - `AdminStatusBadge`: one `@switch` over the status with Rails' three
     colour pairs.
   - `autogrow_controller.js`: copied unchanged; `pinAll` already covers
     the directory.
6. **The derivations** (`CanonicalHTML`, `PlainText`, `TocExtractor`,
   called from `beforeSave`):
   1. `let clean = HTMLSanitizer.post.sanitize(bodyHTML.value).value`.
      `apply` already did this for a form; doing it here too means the
      scanner's input is canonical whoever called `save`.
   2. `tableOfContents = TocExtractor.entries(in: clean)`.
   3. `bodyPlain = PlainText.from(clean)`;
      `readingTimeMinutes = max(Int((Double(words) / 238).rounded(.up)), 1)`.
   4. `let anchored = TocExtractor.rewriteIDs(in: clean, entries, write:
      showTOC && entries.count >= 3)`;
      `bodyHTML = HTMLSanitizer.post.sanitize(anchored)`. No
      `SafeHTML(trusted:)` over request data anywhere.

   *`CanonicalHTML`.* Tokens: text (with `&amp;`, `&lt;`, `&gt;`, `&nbsp;`
   decoded), start tag (name, attributes with `&quot;` decoded too, and its
   source range), end tag. Void elements are `br`, `hr`, `img`. Scan
   `utf8`: a combining mark after `<` or `"` hides it from `Character`
   APIs.

   *`PlainText`* (`plain_text_conversion.rb`), bottom-up over the tree;
   "trimmed" means every trailing `\n` removed:
   - text: trimmed;
   - `p`, `h1`: trimmed children + `"\n\n"`;
   - `ul`, `ol`: the same, with a leading `"\n"` when inside another list;
   - `li`: two spaces per extra list level, then `•` (or `N.` when the
     nearest list is an `ol`; N counts the parent's element children), a
     space, trimmed children, `"\n"`;
   - `br`: `"\n"`; `div`: trimmed children + `"\n"`;
   - `figcaption`: `[` trimmed children `]`;
   - `blockquote`: as a block, with `“` before its first non-whitespace
     character and `”` after its last; `“”` when blank;
   - every other element, `h2`–`h6`, `pre` and `a` included: its children
     joined;
   - the whole result trimmed.
   - Words: split on space, tab, LF, VT, FF, CR and NUL only.

   *`TocExtractor`* (`toc_extractor.rb`; named for Rails' class, and so it
   cannot collide with the `TableOfContents` component):
   - every `h2`, `h3`, `h4` in document order, nested ones included;
   - `text`: the element's whole text, with leading and trailing ASCII
     whitespace and NUL removed (a non-breaking space stays);
   - `anchor`: lowercase the text; over **Unicode scalars**, drop
     everything but `a`–`z`, `0`–`9`, ASCII whitespace and `-`; each run of
     whitespace becomes `-`; each run of `-` becomes one; drop one leading
     and one trailing `-`; empty becomes `heading`; the second use of a
     base gets `-2`, the third `-3`;
   - `rewriteIDs`: on each `h2`–`h4` start tag, remove any `id`; when
     `write`, add the entry's anchor. Nothing else in the string changes.
7. **Sidebar and dashboard (from #217).**
   - `admin_sidebar.html`: after Home, Rails' `<div class="pt-4">` with the
     "Content" heading and `<AdminNavLink label="All Posts" path={
     Routes.adminPosts.path().description } icon={ .document } />`.
   - `AdminIcon.document`: the `"document"` entry of `AdminHelper::ICONS`.
   - `dashboard/show.html`: the title becomes `<a href={
     Routes.adminPosts.editPath(post.slug) } class="hover:text-indigo-600">`.
8. **The oracle and its fixture.** Commit
   `script/rails-oracle/post_derivations.rb`:

   ```ruby
   # Reads JSON {"name": html} on stdin; argument: path to toc_extractor.rb.
   require "json"; require "active_support"; require "active_support/core_ext"
   require "nokogiri"; require "action_text"; require "action_text/plain_text_conversion"
   load File.expand_path(ARGV.fetch(0))
   out = JSON.parse($stdin.read).to_h do |name, html|
     plain = ActionText::PlainTextConversion.node_to_plain_text(Nokogiri::HTML5.fragment(html))
     words = plain.split.size
     toc = TocExtractor.new(html)
     ids = toc.has_toc? ? Nokogiri::HTML.fragment(toc.content_with_anchors).css("h2, h3, h4").map { |n| n["id"] } : []
     [name, { "plain" => plain, "words" => words, "reading_time" => [(words / 238.0).ceil, 1].max,
              "toc" => toc.headings.map { |h| { "level" => h.level, "text" => h.text, "id" => h.id } },
              "has_toc" => toc.has_toc?, "anchor_ids" => ids }]
   end
   puts JSON.pretty_generate(out)
   ```

   Its README gives the Ruby path, the gem versions, `LC_ALL=en_US.UTF-8`,
   and that `plain_text_conversion.rb` is identical in 8.1.3.1. Write
   `cases.json` as `{name: {html, …oracle fields}}` from the oracle table's
   bodies plus one long body, each first passed through
   `HTMLSanitizer.post` so it is canonical. Check the generated values
   against the oracle table in this plan; a difference is a finding, not
   something to overwrite.
9. **Tests** (Test Strategy), then `README.md`: the Posts screens, the
   textarea and why, UTC dates, what the sanitizer removes (tables
   flattened), and that tags, visibility, the featured image and
   scheduling are later milestones.
10. **Mutants to run by hand before the PR** (revert each):
    - `{ post.bodyHTML }` for `{ post.bodyHTML.value }` in the fields;
    - drop the sanitizer call in `apply` (must not compile) and the final
      `sanitize` in `beforeSave` (must not compile);
    - drop the publish-date line;
    - `formOptions` without `.scheduled`;
    - move `adminPosts` out of the `RequireAuthentication` group;
    - misspell `metaDescription` in the fields;
    - write anchors without the `showTOC` condition;
    - filter ids with `Character` instead of scalars (the `e` + U+0301
      case must fail);
    - split words on all Unicode whitespace (the `&nbsp;` case must fail).
11. **Tailwind and Linux.** In `bin/demo-m1`'s stylesheet check add
    selectors only the posts pages use: `border-dashed`,
    `divide-gray-200`, `bg-yellow-100`, `bg-green-100`,
    `min-w-full` (none is in a layout, the sidebar, the flash or an
    existing admin page today: grepped). Run
    `bin/demo-m1` to the end with Docker up; its image build is the Swift
    6.2 / Linux proof. If Docker is not reachable, say so with an unchecked
    box in both PR bodies.

### Close out

12. **Gates.** prose-swift `bin/check` with MongoDB up, and once with
    `CUMULUS_TEST_MONGO_URL` on a closed port (the Mongo suites skip, the
    view and derivation suites run). cumulus `bin/check` on its branch; the
    generator did not change, so no `CUMULUS_GENERATOR_BUILD=1` run.
13. **cumulus docs.** The audit section of decision 6. Then the commit:
    this plan, the audit, the ledger (tick `#218`, "ADR 0032 follow-up:
    tests use `TestBrowser`" and "From #217: sidebar "All Posts" link and
    the dashboard's edit links"), the memory files by explicit path.
14. **Record the evidence**, after checking for duplicates:
    - **#213** (closed): a comment with the divergence table.
    - new `nwwatson/cumulus` issue, `area:cli`, `kind:gap`: row 11, with
      the probe's facts and that nothing fails to compile. Add its box
      under `#213` in the M2 ledger.
    - new `nwwatson/cumulus` issue, `area:core`, `kind:gap`:
      `String.parameterized` against Rails (decision 8's three oracle
      lines). Not M2 work; no ledger box.
    - new `nwwatson/cumulus` issue, `area:port`: the Lexxy editor, with
      decision 1's prerequisites, for M4 or M5. No M2 ledger box.
    - **#251** (mobile sidebar): a comment that the posts pages have
      Rails' mobile card markup already.
    - **`nwwatson/prose`** (public, upstream): the publish bug. Choosing
      "Published" in the admin form never sets `published_at`; `Post.live`
      needs one; only `publish!` defaults it. Read at c176ff7:
      `admin/posts_controller.rb:71`, `post/publishable.rb:8`,
      `concerns/publishable.rb:18`, `status_toggle_controller.js`. Search
      its issues first. It was read, not run; say so.
    - Decisions 1–11 go in the prose-swift PR body.
15. **Merge order.** With no framework change: the prose-swift PR first,
    then the cumulus PR, which closes #218. With step 2's fallback: cumulus
    first, restore the main checkout, re-run prose-swift's `bin/check`,
    then merge the port.

## Test Strategy

All in prose-swift, Swift Testing. Request tests go through the real route
table and a real MongoDB with form-token checks on; view tests render real
compiled templates with no database. No mocked driver.

**`AdminPostsTestDatabase`** — `prose_swift_admin_posts_test`, the only
writer of that database: `SiteTestDatabase.withApp(database:dropping:)`
with `User`, `App.Session`, `Identity`, `SiteSetting`, `Post`, `Category`,
`Tag`, `Page`; `configureServices`; the in-process `App db prepare` that
`PostsTestDatabase` runs (the text index for `?search=`, the unique slug
index for the duplicate-key path); one `SiteSetting`.

**Suite "Admin posts"** (`AdminPostsTests.swift`), `.serialized`, gated
with `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`. Every test signs in with
`AdminBrowser.signIn` and a `TestBrowser` (the ADR 0032 follow-up) and
loads the form page before it posts.

| Criterion | Case |
|---|---|
| Index order, tabs, search, button, empty state | "lists posts by update, newest first" (three posts inserted out of order); "the tabs filter by status" (All, `?status=published`, `?status=draft`, each tab's active classes, no Scheduled tab); "search narrows the list and keeps the tab" (`?status=draft&search=…`, the hidden `status` field); "says so when nothing matches" (empty state and its "New Post" link); "has no pagination" (25 posts, all 25 edit links) |
| Create, valid | "a title alone makes a draft": 303 to `/admin/posts/<slug>/edit`, "Post created." on that page, stored slug `hello-world`, `.draft`, `authorID == user.identityID`, `publishedAt == nil`, `readingTimeMinutes == 1` |
| Create, invalid | "a blank title shows Prose's messages": 422, exactly Rails' three messages in order, the heading "3 errors prevented this post from being saved:", the submitted subtitle and body still in the form, nothing stored; "a long meta description is refused" (161 characters, the value kept); "a taken slug is refused" ("Slug has already been taken"); "a blank slug with a taken title gets a suffix" (`hello-world-1`) |
| Publish | "publishing sets the date and the post is live": PATCH `status=published`, blank date; `publishedAt` within the test's start and end and a whole second; then `GET /posts/<slug>` 200, `/` and `/feed` contain the title, in the same app |
| Explicit date; back to draft | "an explicit past date is kept"; "back to draft hides the post and keeps the date": submit the edit page's own fields (read with `RenderedForm`) with `status=draft`; `/posts/<slug>` 404, `/` and `/feed` without the title, `publishedAt` unchanged |
| Sanitized on both paths | "create cleans the body" and "update cleans the body": a body with `<script>`, `<img onerror>`, a `javascript:` link and `<a data-turbo-method="delete">`; none of `<script`, `onerror`, `javascript:`, `data-turbo-method` in the stored body, in `/posts/<slug>` or in `/feed` (the post is published; the fixture's visible text avoids those words) |
| Derived after cleaning | in the same tests: `bodyPlain` has no script text; plus "saving derives the plain text, reading time and contents" from one `cases.json` body through the form |
| Round trip | "an allowed body comes back unchanged": save a canonical body with three headings and `showTOC`; the stored body has the ids; load edit, post its fields unchanged twice; stored body, `bodyPlain` and `tableOfContents` equal after each; then uncheck `showTOC`, save, and the ids are gone |
| Scheduled kept | "saving a scheduled post keeps it scheduled": insert one with a future date; its edit page offers Scheduled, selected; post the page's fields; status and date unchanged. "a draft's form does not offer Scheduled" |
| Destroy | "delete removes the post": read `delete_post_form` with `RenderedForm` (`_method=delete`, the token), post it, 303 to `/admin/posts`, "Post deleted." there, no document |
| Signed out | "every posts route sends a visitor to sign-in": each of the six routes, 303 to `/admin/session/new`, nothing written |
| CSRF | "a write without the token is refused": POST, PATCH and DELETE with cookies only (`AdminBrowser.cookiesOnly`), 422, nothing changed |
| Slug changes | "changing the slug moves the edit page" (redirect to the new path); "a refused update still posts to the stored slug" (`savedSlug` in the form's action) |
| No other writer | "only the posts routes write a post": `app.cumulus.routeTable`'s non-GET rows equal the seven listed under "What the probe found" |
| Layout wiring | "All Posts is active on the index" (the link's active classes on `GET /admin/posts`) |

**Suite "Admin post forms"** (`AdminPostsFormTests.swift`, no database,
through `AdminScope.run`):

- new and edit round trips, as generated, with an app fixture
  `Post.filled`: every `Draft` optional set, both boxes checked,
  `status: .published`, a category that is the **second** of two passed, a
  canonical body, whole-second date. `unsetFields` empty; token `test`;
  `_method` nil / `patch`; `apply` gives the fixture back.
- "one box checked, one not": `featured` true and `showTOC` false decode
  that way round.
- "a body containing `</textarea>` stays in its box": a post whose body is
  `SafeHTML(trusted: "<p>a</p></textarea><input name=\"evil\" value=\"1\">")`;
  `form["bodyHTML"]` is that whole string and `form["evil"]` is nil.
- "a scheduled post's form offers and selects Scheduled"; "the error box
  shows its heading"; "the delete form deletes" (`delete_post_form`).

**Suite "Admin posts pages"** (`AdminPostsViewTests.swift`): whole-document
pins for index (two rows, one with a subtitle and a category, a status
filter and a search set), new and edit (a filled post, one error), each
compared as one string and read line by line against the ERB files before
pinning. Plus "the empty state" and escaping of a title with `<` and `&`.

**Suite "Post derivations"** (`PostDerivationsTests.swift`, no database):
one parameterised test over `cases.json` for plain text, word count,
reading time, entries and written ids; "ids are removed when the contents
are off" and "with two headings"; "every written id survives the
sanitizer" (`removals(in:) == []` on the rewritten body, and a second pass
is a fixed point); "plain text holds no tags or references" (no `<`-tag
and none of `&amp;`, `&lt;`, `&gt;`, `&nbsp;` for a body made only of
markup and escaped text); the `parameterized` cases that agree with Rails.

**Suite "Post sanitizer"** (`PostSanitizerTests.swift`): the
editor-feature body's `removals(in:)` equals decision 6's list exactly, so
a new loss or a newly allowed attribute fails; headings, list items, the
code block's text, links, images and the YouTube iframe are all present in
the output.

**Existing tests that change, and why that is not a regression:**

- `AdminLayoutTests` "renders the Rails head and body structure" and "the
  sidebar links only what is ported": the sidebar gained a link #217
  deferred to this issue (`["/admin", "/admin/posts"]`). #217's plan said
  this expectation would move here.
- `AdminDashboardTests`: titles are links now.
- A setup-page pin, only if `FormErrors`' new prop moves its whitespace.

**Not golden-file work.** No template-compiler behaviour changes and no
cumulus test changes. The Tailwind criterion is `bin/demo-m1`'s (step 11).

## Non-Goals

- **No Lexxy**, no `lexxy` importmap pin or stylesheet, no
  `@rails/activestorage`, no `action-text-attachment` (decision 1).
- **No autosave, no JSON branch of `EditorResource`, no `admin_editor`
  layout, drawer, top bar or discard modal, no preview, no `set_chat`.**
- **No tags field, visibility, mailing lists, featured image or AI
  buttons**, and no Scheduled tab or scheduling behaviour. No
  `future:` validation (decision 10).
- **No `custom-select`, `status-toggle`, `paste-embed` or `post-preview`
  controllers.** Only `autogrow`.
- **No sidebar sub-links** (decision 11), no Pages link, no other section.
- **No allowlist change and no `extends 0031` ADR** (decision 6). No notice
  telling the admin what the sanitizer removed: Prose has none.
- **No show page**, no public "view post" link on the edit page.
- **No versions, webhooks, notification mail or ActivityPub** on save
  (`create_version_if_needed!` and the `after_commit` hooks are M3/M4).
- **No dirty tracking.** The derivations run on every save.
- **No re-clean of stored bodies.** Seeds and imports stay
  `SafeHTML(trusted:)` until an admin saves them (#215's accepted risk).
- **No change to `Page`**, which also has a body; M2 has no pages admin.
- **No fix to `String.parameterized`** and no transliteration table in app
  code (decision 8).
- **No move of class strings into Swift helpers** (`admin_input_classes`
  and friends stay as text in the templates).
- **No change to cumulus `Sources/`, the generators or their templates.**
  Row 11 is filed, not fixed here.
- **No index on `posts.updatedAt`** (#214 owns index changes).
- **No fix for the `tailwind.css` test or the intermittent taxonomy test.**

## Risks

- **The scanner is the one piece not prototyped.** It is specified from the
  oracle, and its input grammar is small, but nested lists, blockquotes and
  nested headings are where it can go wrong. Step 8's fixture is the guard;
  write it before the scanner.
- **A heading inside a heading.** The sanitizer keeps the nesting, Nokogiri
  agrees, and a browser does not (it closes the outer one). The TOC text of
  the outer heading then includes the inner one's. Ported as Rails has it
  and pinned; it needs hand-typed bad HTML to happen.
- **Three sanitizer passes per save** (in `apply`, at the start and at the
  end of `beforeSave`). Each is one scan of a body capped at 4 MiB.
- **A user whose identity is missing** (setup's compensation path, or an
  import with `--replace`) creates posts whose author does not exist; the
  public post page then 404s. Not new, but this issue makes it reachable.
  Say so in the PR body; do not fix it here.
- **A forged form can set `status=scheduled`** on any post. Only a
  signed-in admin can send it, and the result is what Prose means by
  scheduled.
- **The first save of an imported or seeded body may re-serialize it**
  (ADR 0031 decision 4) and will remove its ids when `showTOC` is off.
  Expected.
- **Whole-document pins are whitespace-sensitive.** Pin what the compiler
  renders after checking tags and classes against the ERB.
- **Tailwind and Linux are unproved until step 11.**
- **The oracle's gem versions are one patch ahead of Prose's.** The one
  file that matters was diffed and is identical; Nokogiri is 1.19.7 against
  1.19.4.
- **The upstream issue is public.** It describes Prose's own code and
  nothing about this repository.
- **The main cumulus checkout is shared.** Step 2 fast-forwards it; if the
  fallback detaches it, restore `master` promptly.

## Complexity Assessment

**high** — matching the label: about thirty files across two repositories,
a security boundary (the sanitizer's two call sites and a textarea escape),
an HTML scanner that must match two pieces of Rails behaviour on an oracle
fixture, three whole-document pins and some twenty request tests; the
prototype removes the framework risk, not the volume.

## Amendment (2026-12-07): review fixes

The build landed as planned: prose-swift branch `issue-218-admin-posts`
(e1203ba, ca9e2a5, cf22c60; draft PR nwwatson/prose-swift#13) and cumulus
branch `issue-218-admin-posts` (c094d2e; draft PR nwwatson/cumulus#256).
The review found nothing blocking, two things to fix and three nits. This
section plans them. Everything marked "probed" was run in a `git archive`
copy of cf22c60 built against this worktree; neither branch was touched.

**How the work lands.** The prose-swift changes are new commits on the
existing branch `issue-218-admin-posts` (no force-push, no new PR). The
cumulus changes are left uncommitted in this worktree for the coordinator
to commit. No file under cumulus `Sources/` or `Tests/` changes.

File names corrected in the sections above, to match what was built:
`app/helpers/TocExtractor.swift` (was `TableOfContents.swift`; the type is
`TocExtractor`), `Post.Status.formOptions` is a property, and
`Tests/AppTests/AppTests.swift` changed (the importmap pin gained
`controllers/autogrow_controller`). `Tests/AppTests/AuthFormTests.swift`
did not need to change.

### Decisions

**A1. A post's slug may not be `new`; the app refuses it. The router is
not changed in M2.**

The fault (probed): a post titled "New!" is stored with slug `new` and
redirected to `/admin/posts/new/edit`, which is 404. The GET rows of the
table are `/admin/posts`, `/admin/posts/new` and
`/admin/posts/:slug/edit`.

Why the router does that (read):

- routing-kit's `TrieRouter.route` (`Sources/RoutingKit/TrieRouter.swift:
  105-136`) tries `constants[segment]` before the wildcard at every
  segment and `continue`s; it never returns to try the wildcard. `new`
  matches the constant, the `new` node has no `edit` child, and the lookup
  ends.
- This is ADR 0010 decision 3, in its own words: "literal beats parameter
  at every segment", "it never backtracks", with the consequence already
  recorded for pages ("A `Page` whose slug is `categories` or `tags` is
  therefore unreachable"). The `new` collision is the same consequence,
  one ADR 0010 did not list. ADR 0027, which adds the `new` and `edit`
  roles, does record it (`docs/adr/0027-form-requests-and-responses.md:148-149`:
  "A post whose slug is `new` has no reachable member page"). Corrected
  after the build; the approach is unchanged.
- PATCH and DELETE to `/admin/posts/new` do work: Vapor's trie is keyed by
  method first, and only GET has the `new` constant.

Why not fix the framework now:

- Backtracking would be a change inside routing-kit, a dependency.
- The fix inside Cumulus is an alias: `Resources.register`
  (`Sources/CumulusCore/Routing/Resources.swift:146-150`) would add an
  unlisted `GET <base>/new/edit` that calls `edit` with the value `"new"`.
  It needs a second `RouteHandler.member` shape (today's reads the value
  from `req.parameters.get(placeholder)`,
  `Cumulus+Routes.swift:151-165`), a `PendingRoute` with no placeholder,
  and tests: about thirty lines, no new app-facing API. But it changes
  which URLs every `Resources` serves and adds a route the table does not
  show, against a consequence ADR 0010 states. That wants an `extends
  0010` record and its own review, not a ride on a port's review fix.
- Even with it, `GET /admin/posts/new` stays the new-post form. Rails is
  the same there.

So the gap is filed for the framework to decide (step A6), and the port
closes the hole in app code now. **No new framework API: this is not an
ADR stop.**

What the app does (prototyped; the whole suite still passed, 283 tests
bar the two known `PagesControllerTests` failures):

- `Slug.reserved: Set<String> = ["new"]` in `app/models/Post+Write.swift`,
  with a `///` comment naming the cause and the cumulus issue.
- **An automatic slug steps past it.** In `beforeValidation` a reserved
  candidate counts as taken, so the title "New!" gets `new-1` (probed:
  303 to `/admin/posts/new-1/edit`, which is 200). This is the uniquifier's
  own suffix rule, and the admin never sees an error for a title.
- **A typed slug is refused.** A `.custom` rule, last in `validations`,
  adds `errors.add(\.slug, "is reserved")`. The admin sees "Slug is
  reserved" in the error box with a 422 (probed). "is reserved" is Rails'
  own default message for `validates … exclusion:`.
- Prose itself has no such rule, because Rails serves the URL. This is a
  deliberate divergence, recorded in the PR body, the README and the gap
  issue. It goes away if the framework serves `new/edit`.
- Swift note (probed): `while try await Slug.reserved.contains(slug) ||
  Post.where(…).exists(on:)` does not compile ("'async' call in an
  autoclosure that does not support concurrency"). Put the check in a
  small `private func slugIsTaken(on:) async throws -> Bool`.
- `new` is the only reserved word: it is the only literal the admin table
  has at the member segment. A test derives that from the route table
  (below), so a new literal route fails it.
- Not covered: a post already stored with slug `new` (an import could
  bring one). It stays live at `/posts/new` and cannot be edited through
  the admin until the framework issue is settled; saving it would be
  refused. No such post exists. The gap issue says so.

**A2. Three tests pin "cleaned before derived", because no single test can
kill both sanitize calls.** The reviewer's body
`<p>caf&eacute;</p><!--<h2>Ghost</h2>--><h2>A</h2>` was run against the
code. Clean, it stores `<p>café</p><h2>A</h2>`, `bodyPlain` `"café\n\nA"`
and one TOC entry, "A". With both sanitize calls removed the request test
fails on `bodyPlain`. The TOC assertion did **not** fail under that mutant,
so the tests assert `bodyPlain` first and do not rely on a ghost heading.
Each call alone is invisible to that request test, so each gets its own
pin (mutant table below).

**A3. Nit 1 is documented and pinned, not fixed.** `<p>a<div>b</div>c</p>`
gives `"ab\nc"` here (probed) and `"a\n\nb\nc"` in Rails, because
Nokogiri's HTML5 parser moves the `div` out of the `p`, and the sanitizer
keeps it nested (probed: the body is stored unchanged). Matching Rails
would mean copying HTML5's tree-construction rule for `p` into the app's
scanner: more code, for hand-typed invalid nesting and a word count off by
one or two. It is the same family as the nested-heading risk above. The
`///` comment on `PlainText` and `script/rails-oracle/README.md` say so,
and one test pins today's output so the difference is deliberate.

### Files to Touch

**prose-swift** (new commits on `issue-218-admin-posts`):

- `app/models/Post+Write.swift` — `Slug.reserved`; the `.custom` rule;
  `slugIsTaken(on:)` used by `beforeValidation`; doc comments.
- `app/helpers/PlainText.swift` — the `///` comment gains the
  block-inside-`<p>` difference.
- `script/rails-oracle/README.md` — the same difference, with both
  outputs.
- `Tests/AppTests/AdminPostsTests.swift` — five request tests (below).
- `Tests/AppTests/PostDerivationsTests.swift` — "deriving cleans the body
  first, whoever set it" gets the body that tells the two apart; one new
  test for the nested block.
- `README.md` — one line in the Admin section: a slug cannot be `new`.

**cumulus** (uncommitted in this worktree, for the coordinator):

- `docs/plans/issue-218.md` — this amendment and the name corrections.
- `docs/issues/m2/README.md` — under `#218`, an unticked box for the gap
  issue filed in step A6, with its number and title.
- `.claude/agent-memory/issue-reviewer/MEMORY.md` and
  `.claude/agent-memory/issue-reviewer/cumulus-admin-posts-port-probes.md`
  — the reviewer's memory, staged by explicit path (nit 3).
- `.claude/agent-memory/issue-planner/*.md` — the planner's memory files
  this amendment changed, by explicit path.

### Order of Operations

- **A1.** prose-swift: `git checkout issue-218-admin-posts && git pull
  --ff-only` (expect cf22c60). The main cumulus checkout stays on `master`.
- **A2.** Write the five request tests and the two derivation tests
  first. Run them: the two `new` tests fail, the rest pass.
- **A3.** `Post+Write.swift`: `Slug.reserved`, `slugIsTaken(on:)`, the
  `.custom` rule after the blank-slug rule. The two `new` tests pass.
- **A4.** Run the mutant table by hand, reverting each. A mutant that
  survives stops the work.
- **A5.** The `PlainText` comment, the oracle README, the app README.
  `bin/check` with MongoDB up; state the two known failures by name.
  Commit ("Refuse the slug `new` and pin the body's cleaning order
  (cumulus#218 review)"), push, and add the review fixes to PR #13's body.
- **A6.** File the gap in `nwwatson/cumulus`, after searching open and
  closed issues for `new edit slug Resources` (none was found on
  2026-12-07): `kind:gap`, `area:core`, title "Gap: a `Resources` member
  whose param value is `new` is unreachable — `/posts/new/edit` is 404".
  Body: the reproduction, the `TrieRouter` lines, ADR 0010 decision 3's
  wording, the alias fix and its cost as in A1, that it needs an
  `extends 0010` record, the stored-`new` case, and that prose-swift
  refuses the slug meanwhile (`Slug.reserved`). Not `needs-adr` by label
  unless the triager wants the ADR first; say that an ADR record is
  expected. Then add its box under `#218` in `docs/issues/m2/README.md`:
  `- [ ] #<n> — Gap: a Resources member whose param value is "new" is
  unreachable (found in #218 review)`.
- **A7.** Leave the cumulus changes uncommitted and report. In the
  closing comment on #218, ask for the Destroy criterion's wording to be
  amended (a `button_to` form with a confirm, not `data-turbo-method`),
  as the review asks.

### Test Strategy

All in prose-swift. The request tests go in the "Admin posts" suite and
use its `withSignedIn`, `create` and `update` helpers.

| Test | Asserts |
|---|---|
| "a title that would make the slug `new` gets a suffix" | create with title "New!" and no slug: 303 to `/admin/posts/new-1/edit`; that page is 200; stored slug `new-1` |
| "the slug `new` is refused" | create with slug `new`: 422, `<li>Slug is reserved</li>`, nothing stored. Update an existing post to slug `new`: 422, the same message, the form still posts to the stored slug, the stored slug unchanged |
| "every literal beside the slug is reserved" | from `app.cumulus.routeTable`: for each GET row under `/admin/posts/`, the first segment after it, when it is not `:slug`, is in `Slug.reserved`; and the set of such literals is not empty |
| "the derived fields come from the cleaned body" | create with the body of A2, then update with it again: `bodyPlain == "caf\u{E9}\n\nA"` and `tableOfContents.map(\.text) == ["A"]` after each |
| "a refused form shows the cleaned body" | create with a blank title and body `<p>kept</p><!--gone--><script>evil()</script>`: 422, and `RenderedForm(…)["bodyHTML"] == "<p>kept</p>"` |
| "clearing the slug gives the same slug back" | create "Hello World"; update with `slug` set to `""`: 303 to `/admin/posts/hello-world/edit`, stored slug `hello-world` |
| "deriving cleans the body first, whoever set it" (changed) | `SafeHTML(trusted:)` over the body of A2, then `deriveBodyFields()`: `bodyPlain == "caf\u{E9}\n\nA"`, one entry, body `<p>café</p><h2>A</h2>`. Its old body (`onclick`, `<script>`) passed with the first sanitize removed |
| "a block inside a paragraph joins, unlike Rails" | `PlainText.from` of the sanitized `<p>a<div>b</div>c</p>` is `"ab\nc"`, with a comment giving Rails' `"a\n\nb\nc"` |

**Mutants each test must kill** (the first four probed against the tests
as written above; run all of them in A4):

| Mutant | Killed by |
|---|---|
| `Post+Draft.swift:35` → `SafeHTML(trusted: draft.bodyHTML)` | "a refused form shows the cleaned body" |
| `Post+Write.swift:92` → `let clean = bodyHTML.value` | "deriving cleans the body first, whoever set it" |
| both of the above (the reviewer's mutant) | those two, and "the derived fields come from the cleaned body" |
| `Post+Write.swift:57` without `\.id != id` | "clearing the slug gives the same slug back" (it redirects to `hello-world-1`) |
| the reserved check removed from `slugIsTaken` | "a title that would make the slug `new` gets a suffix" |
| the "is reserved" rule removed | "the slug `new` is refused" |
| `Slug.reserved` emptied | all three `new` tests |

**Existing tests that change:** only "deriving cleans the body first,
whoever set it", whose body is replaced by one that can fail. Not a
regression: the old body could not tell cleaned from uncleaned input.

### Non-Goals

- No change to `Resources`, `RouteHandler` or any cumulus source, and no
  `extends 0010` record here. The gap issue carries that.
- No rule for the public `Routes.posts` or for pages: `/posts/new` is
  served as a post there (no `new` role), and pages' collisions are ADR
  0010's recorded consequence.
- No migration or rename of a stored `new` slug.
- No HTML5 re-parenting in `PlainText` or `CanonicalHTML` (A3).
- No change to the sanitizer.

### Risks

- The reserved list is hand-kept. The route-table test is the guard: a
  new literal under `/admin/posts/` fails it until the list grows.
- "Slug is reserved" is not a Prose message. It appears only for a typed
  `new`.
- If the framework later serves `new/edit`, `Slug.reserved` and its three
  tests should be removed in that change; the gap issue says so.

### Complexity of the amendment

**low** — one model file, about eight tests and three documents, all
prototyped or probed; no framework change.
