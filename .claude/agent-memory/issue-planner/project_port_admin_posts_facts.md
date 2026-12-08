---
name: cumulus-port-admin-posts-facts
description: Facts probed or read while planning #218 (port admin posts CRUD) — a local Rails oracle exists (mise Ruby 4.0.10 runs Prose's TocExtractor and Action Text's plain-text conversion standalone), what Lexxy 0.9.32 does to stored bodies, how `g scaffold --skip` fails against an existing model (error waves, and one silent SafeHTML-in-textarea), HTMLSanitizer output facts an app-side scanner can rely on, Post.authorID is an Identity id, Rails post-save behaviour issue bodies summarise wrongly
metadata:
  type: project
---

Planned 2026-12-07 (cumulus e63858f, prose-swift 6680dc7, prose-rails c176ff7). Re-check before citing.

**A Rails oracle runs on this machine (new; earlier notes said Rails can only be read):**
- `~/.local/share/mise/installs/ruby/4.0.10/bin/ruby` has `rails`/`actiontext`/`activemodel`
  8.1.4.1, `nokogiri` 1.19.7, `loofah` 2.25.3. No Prose bundle, so the app cannot boot, but
  single files load: `load "prose-rails/app/services/toc_extractor.rb"` after `require
  "active_support/core_ext"` and `"nokogiri"`; `require "action_text"` +
  `"action_text/plain_text_conversion"` gives
  `ActionText::PlainTextConversion.node_to_plain_text(Nokogiri::HTML5.fragment(html))`;
  ActiveModel validations run in a plain class.
- **Set `LC_ALL=en_US.UTF-8`**: without it stdin is US-ASCII and `JSON.parse` dies on the
  first non-ASCII byte.
- Versions are one patch ahead of Prose's lock (8.1.3.1, nokogiri 1.19.4): diff the file that
  matters against the pinned gem from rubygems (`plain_text_conversion.rb` was identical).
- Use it to turn "Rails does X" into a fixture table in the plan, and plan a committed
  oracle script plus generated fixture in prose-swift (`script/` already holds Ruby).

**Rails post-save behaviour (oracle-run unless marked read):**
- `body_plain` is Action Text `to_plain_text`, not tag stripping: only `p`/`h1` are blocks
  (`\n\n`), `div` adds `\n`, `br` is `\n`, `li` gets `• `/`N. ` and two-space nesting,
  `blockquote` gets curly quotes, `figcaption` is `[…]`; **`h2`–`h6`, `pre`, tables join with
  no separator** (`<h2>Title</h2><p>One</p>` → `TitleOne`). Reading time counts
  `body_plain.split` (ASCII whitespace only; NBSP joins words).
- `TocExtractor`: every h2–h4 (nested ones too), `text.strip`, id = downcase, drop all but
  `[a-z0-9\s-]` (Ruby `\s` is ASCII, so NBSP is dropped: `A&nbsp;B` → `ab`; decomposed `é`
  keeps the `e`, precomposed loses it), whitespace runs → `-`, `heading` when empty, `-2`
  suffixes. Anchors are written only when `show_toc && headings >= 3` (read:
  `posts/show.html.erb`, export script); the export's `toc` lists headings unconditionally.
- A blank slug gives two messages (presence, then the format message: no `allow_blank`);
  Cumulus `.format` passes blank, so parity needs a `.custom` rule. Order: title, meta
  description, slug presence, uniqueness, format.
- `parameterize`: `Café au lait` → `cafe-au-lait`, `snake_case tips` → `snake_case-tips`,
  `???` → `""`. CumulusCore's `String.parameterized` has no transliteration and turns `_`
  into `-`.
- Read at c176ff7: nothing on the admin path sets `published_at` (only `publish!`), and
  `Post.live` is `status in (published, scheduled) AND published_at <= now`. The post form is
  split: writing area in `_form.html.erb`, settings in a drawer with `form="post_form"`;
  delete is `button_to … method: :delete` with `turbo_confirm` (a form, as sign-out was).

**Lexxy 0.9.32 (read from the pinned gem, sha256 `f4139804…`; not run):**
- One 1.0 MB ES module (625 KB min), no static imports, one dynamic
  `import('@rails/activestorage')`; `lexxy.css` `@import`s two siblings.
- `<lexxy-editor>` is form-associated (`setFormValue`), value from its `value` attribute;
  `RenderedForm` cannot read it.
- `importDOM` turns every `<img>` into an `ActionTextAttachmentNode`, exported as
  `<action-text-attachment>` (stripped by ADR 0031 until M5); there is **no iframe node**. So
  opening a stored body in Lexxy and saving would drop its images and YouTube embeds.
  Lexxy is not viable before attachments exist.

**`cumulus g scaffold … --skip` against prose-swift's existing `Post` (probed):**
- Errors come in waves (swiftc stops per batch): `Layouts.Application` missing → `Post()`
  (`missing argument for parameter 'from'`) → `String` to `SafeHTML` and `String?` to
  `String` in `apply` → the test fixture. Budget four or five rebuilds (7–10 s each warm).
- **`{ post.bodyHTML }` inside the generated `<textarea>` compiles and renders raw when the
  model's field is `SafeHTML`** — the one difference with no compile error, contrary to ADR
  0033's verdict text.
- `form_errors.html` is `skip` (prose-swift's has classes); `Admin.swift` is `identical`.
- A rough prototype of the whole CRUD (slug param, no show, hooks, validations) built and
  ran with no framework change; prose-swift's 226 tests still passed, because every
  existing test writes posts with `insert` (no hooks, no validations).
- Hooks and `validations` declared in an `extension Post` in another file work.

**HTMLSanitizer output, for app code that scans it (probed):** text holds only `&amp; &lt;
&gt; &nbsp;` (attributes add `&quot;`); `"`/`'` stay literal; other references are decoded;
a heading inside a heading stays nested; a stripped table's cell text is joined with nothing
between; `removals(in:)` for the Lexxy fidelity inputs: `dir`, `start`, `value`, `style`,
`data-language`, `data-highlight-language`, `spellcheck`, `target`, `rel`, and the table
elements incl. `colgroup`/`col` (the audit's planned-loss list omits the last four names).

**App facts:** `Post.authorID` is an **Identity** id (so "the current user" is
`Current.user.value.identityID`); a write-heavy admin suite needs its own database plus the
in-process `App db prepare` from `PostsTestDatabase` (text index, unique slug index); the
template form carries whole seconds, so a default timestamp set in a hook should be cut to
the second or it changes on the next edit.

**Why:** #218's issue body summarised Rails ("tag-stripping", "data-turbo-method", "vendor
Lexxy first") in ways the source contradicts; the oracle and the gem read replaced three
guesses with tables.

**How to apply:** cite for #219 (M2 demo), M3's scheduled posts and pages admin, M4's
Lexxy/autosave/versions, M5 attachments, and any plan with a "matches Rails' X" criterion
(run the oracle first). Related: [[cumulus-port-admin-layout-facts]],
[[cumulus-port-auth-facts]], [[cumulus-scaffold-generator-facts]],
[[cumulus-sanitizer-and-rails-gem-facts]], [[cumulus-port-repo-facts]],
[[re-probe-issue-claims]].

## Review-amendment facts (#218, 2026-12-07)

- **A `Resources` member whose param value is `new` is unreachable for
  GET `<base>/new/edit`.** routing-kit's trie takes the constant `new`
  first and never backtracks (ADR 0010 decision 3, settled). PATCH/DELETE
  `<base>/new` still work: Vapor's trie is per method. Settled by ADR
  0037 (#260, planned 2026-12-08): a `Resources` with both `new` and
  `edit` registers a hidden `GET <base>/new/edit` alias, so no app-side
  reserved-slug rule is needed once that lands (grep `member(fixed`
  before relying on it). `show` of `new` stays unreachable.
- `while try await set.contains(x) || query.exists(on:)` does not
  compile ("'async' call in an autoclosure that does not support
  concurrency"). Plan a small async helper with an early return.
- **Kill analysis is per mutant, not per pair.** Two redundant calls
  (sanitize in `apply`, sanitize again in the derive hook) each survive
  a request test that only fails when both are gone. Plan one pin per
  call: a 422 re-render for the first, a direct unit call on
  `SafeHTML(trusted:)` for the second. Probe each mutant alone.
- A body that makes cleaned and uncleaned derivations differ needs an
  entity or a comment (`<p>caf&eacute;</p><!--<h2>Ghost</h2>--><h2>A</h2>`
  differs in plain text). The TOC scanner is not fooled by a commented
  heading, so assert plain text, not a ghost entry. `onclick`/`<script>`
  bodies do not tell the two apart.
- The sanitizer keeps a block nested inside `<p>`; Rails' HTML5 parser
  re-parents it, so plain text differs (`"ab\nc"` vs `"a\n\nb\nc"`).
  Documented, not fixed.
- Review amendments: a dated section appended to the plan with its own
  Files/Order/Tests; original sections change only for names the build
  changed; reviewer memory files are staged by explicit path.
