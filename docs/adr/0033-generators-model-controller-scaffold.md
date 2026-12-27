# 0033 — Generators: `cumulus g model|controller|scaffold`, and form-token opt-outs in `cumulus routes`

**Status:** accepted · 2026-12-07 · extends 0029 decision 5 (one write
policy for every generator); builds on 0026, 0027, 0028, 0032

Issue #213 (`needs-adr`), and the ADR 0032 follow-up on the M2 checklist:
`cumulus routes` shows which routes skip the form-token check.

## The Prose need (M2)

M2's acceptance line is #218, the admin posts CRUD. #218 starts from
`cumulus g scaffold Post … --namespace admin` output and records each edit it
needs to reach Prose, as evidence about the generator. Nothing else in M2
needs the generators; the 2026-12-01 decision kept them in M2 for that port
and for PRD Goal 2's inner loop (`cumulus g scaffold post`).

Two facts about that port shape this record:

- **`Post` already exists** in prose-swift (M1's read-only model, with
  fields no form edits: `bodyPlain`, `tableOfContents`, `lovesCount`, …).
  The scaffold must run next to a model it did not write.
- **`cumulus g auth` already wrote** `app/controllers/admin/Admin.swift`
  and `app/views/components/form_errors.html`. A namespaced scaffold needs
  both files too.

## The surface

### Commands

```bash
cumulus g model Post title:string body:text published_at:datetime? slug:string:unique
cumulus g controller Admin::Posts index show
cumulus g scaffold Post title:string body:text published_at:datetime? --namespace admin
```

Each takes `--directory <path>` (default `.`, resolved as `g auth`
resolves its positional directory; the positional slots hold the field
specs here), plus `--force` and `--skip` (decision 2).

### Field specs: `name[:type[?]][:modifier]`

| Spec type | Swift type | Form control | Index / validation |
|---|---|---|---|
| `string` (default) | `String` | `<input type="text">` | `.presence` |
| `text` | `String` | `<textarea>`, value on the next line (ADR 0028 decision 6) | `.presence` |
| `int` | `Int` | `<input type="number" step="1">` | — |
| `double` | `Double` | `<input type="number" step="any">` | — |
| `bool` | `Bool` | one checkbox, `value="1"` (absent is false, ADR 0027 decision 3) | — |
| `datetime` | `Date` | `<input type="datetime-local" step="1">` with `.datetimeLocal` (ADR 0028 decision 5) | — |
| `references` | `ObjectID`, field named `<name>ID` | text input of `.hexString` | `Index(\.<name>ID)` |

*(Amended by ADR 0105: a non-optional `int`, `double` or `datetime` input is
`required`. Amended by ADR 0106: a non-optional reference is `required` too,
and is empty on the new form.)*

- **`?` makes the field optional** (`published_at:datetime?` →
  `var publishedAt: Date?`). A non-optional `String` gets `.presence`; an
  optional one gets nothing. Blank becomes nil for optionals only (ADR 0027
  decision 3), so the type is the presence rule.
- **Modifiers:** `unique` adds `Index(\.x, unique: true)` and `.unique(\.x)`;
  `index` adds `Index(\.x)`. Rails spells the first `uniq`; Cumulus uses the
  word its `Index` and `ValidationRule` use.
- **Names:** `published_at` becomes `publishedAt`; a camelCase name is kept
  as typed, so `bodyHTML:text` stays `bodyHTML` (Prose's acronyms).
- **Refused, as a usage error that lists the accepted types:** any other
  type, including `date` (no day-only widget or decoder in M2 — use
  `datetime`), enums such as `status:Post.Status` (decision 4), and a name
  that is not a Swift identifier or is `id`, `createdAt` or `updatedAt`.
- **The model name** is singular PascalCase (`Post`). The plural is English's
  regular rules (`s`; `y` after a consonant → `ies`; `s`, `x`, `z`, `ch`,
  `sh` → `es`): `Category` → `categories`. An irregular plural comes out
  wrong and is renamed by hand; no inflection table is added for it.

### `cumulus g model Post title:string body:text published_at:datetime? slug:string:unique`

Writes one file and prints the `app.cumulus.models` line when the model has
an index.

`app/models/Post.swift`:

```swift
import CumulusData
import Foundation

/// A post. Rails analogue: `app/models/post.rb`, from `bin/rails generate
/// model`.
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var publishedAt: Date?
    var slug: String
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }

    static var validations: [ValidationRule<Post>] {
        [.presence(\.title), .presence(\.body), .presence(\.slug), .unique(\.slug)]
    }
}

extension Post {
    /// A post with every field empty or nil: the new form's starting point.
    /// Rails analogue: `Post.new`.
    init() {
        let now = Date()
        self.init(
            id: ObjectID(), title: "", body: "", publishedAt: nil, slug: "", createdAt: now,
            updatedAt: now)
    }
}
```

`createdAt`/`updatedAt` are always generated (Rails' `t.timestamps`); ADR
0026 decision 8 stamps them. No model test is generated: Rails writes an
empty one, and an empty test proves nothing.

### `cumulus g scaffold Post title:string body:text published_at:datetime? --namespace admin`

| File | Holds |
|---|---|
| `app/models/Post.swift` | as `g model` |
| `app/models/Post+Draft.swift` | `Post.Draft` and `apply(_:)` |
| `app/controllers/admin/Admin.swift` | `enum Admin {}` — byte-identical to `g auth`'s |
| `app/controllers/admin/PostsController.swift` | the seven actions |
| `app/config/admin_posts_routes.swift` | `extension Routes { static let adminPosts }` |
| `app/views/admin/posts/{index,show,new,edit}.html` | the pages |
| `app/views/components/admin/post_item.html` | `AdminPostItem`, one post's fields (Rails' `_post.html.erb`) |
| `app/views/components/admin/post_fields.html` | `AdminPostFields`, the form fields new and edit share (ADR 0028) |
| `app/views/components/form_errors.html` | the error box — byte-identical to `g auth`'s |
| `Tests/AppTests/AdminPostsTests.swift` | request tests against Mongo, through `TestBrowser` |
| `Tests/AppTests/AdminPostsFormTests.swift` | `RenderedForm` round trips for new and edit |

Without `--namespace`, the `admin` segments drop out: `PostsController`,
`app/views/posts/`, `components/post_item.html`, `posts_routes.swift`,
`Routes.posts` (decision 6).

`app/models/Post+Draft.swift` — the permitted fields, visible as code
(ADR 0027 rejected a macro for this):

```swift
import CumulusCore
import CumulusData
import Foundation

extension Post {
    /// What the post form sends. Rails analogue:
    /// `params.expect(post: [:title, :body, :published_at])`.
    struct Draft: Decodable, Sendable {
        var title: String
        var body: String
        var publishedAt: Date?
    }

    /// Copies every field of `draft`. A field the form leaves out is reset
    /// (ADR 0027 decision 3). Rails analogue: `assign_attributes(post_params)`.
    mutating func apply(_ draft: Draft) {
        title = draft.title
        body = draft.body
        publishedAt = draft.publishedAt
    }
}
```

`app/controllers/admin/PostsController.swift`:

```swift
import CumulusCore
import CumulusData
import Vapor

extension Admin {
    /// Lists, shows, creates, edits and deletes posts. Rails analogue:
    /// `Admin::PostsController` from `bin/rails generate scaffold`.
    struct PostsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminPostsIndex(posts: try await Post.all(on: req.db)))
        }

        func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminPostsShow(post: try await Post.find(\.id, id, on: req.db)))
        }

        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminPostsNew(post: Post(), errors: []))
        }

        func create(_ req: Request) async throws -> FormOutcome {
            var post = Post()
            post.apply(try req.form(Post.Draft.self))
            do {
                try await post.create(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(render(AdminPostsNew(post: post, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.path(post.id), notice: "Post was successfully created.")
        }

        func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminPostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
        }

        func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            var post = try await Post.find(\.id, id, on: req.db)
            post.apply(try req.form(Post.Draft.self))
            do {
                try await post.save(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(render(AdminPostsEdit(post: post, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.path(post.id), notice: "Post was successfully updated.")
        }

        func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            try await Post.find(\.id, id, on: req.db).delete(on: req.db)
            return .redirect(to: Routes.adminPosts.path(), notice: "Post was successfully destroyed.")
        }
    }
}
```

`app/config/admin_posts_routes.swift` — declared in a file of its own, as
`g auth` does (#194), with the namespace inline so the file compiles whether
or not `g auth` declared `Routes.admin`:

```swift
import CumulusCore

extension Routes {
    /// `/admin/posts`. Rails analogue: `namespace :admin do resources :posts end`.
    static let adminPosts = Resources(
        in: Namespace("admin"),
        index: Admin.PostsController.index, show: Admin.PostsController.show,
        new: Admin.PostsController.new, create: Admin.PostsController.create,
        edit: Admin.PostsController.edit, update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy)
}
```

The route param is the `ObjectID` (`/admin/posts/<hex>`), Rails' `:id`;
`ObjectID` is `LosslessStringConvertible`, so `Resources` parses it.

`app/views/components/admin/post_fields.html`:

```html
@template(post: Post)
<label for="title">Title</label>
<input id="title" type="text" name="title" value={ post.title }>

<label for="body">Body</label>
<textarea id="body" name="body">
{ post.body }</textarea>

<label for="publishedAt">Published at</label>
<input id="publishedAt" type="datetime-local" step="1" name="publishedAt"
       value={ post.publishedAt?.datetimeLocal }>
```

`app/views/admin/posts/edit.html` (new is the same, posting to
`Routes.adminPosts.path()` with no `_method`, and a "Create post" button):

```html
@template(post: Post, errors: [String])
@layout(Layouts.Application(title: "Editing post"))
<h1>Editing post</h1>
<form id="post_form" action={ Routes.adminPosts.path(post.id) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  <FormErrors messages={ errors } />
  <AdminPostFields post={ post } />
  <button>Update post</button>
</form>
<a href={ Routes.adminPosts.path(post.id) }>Show this post</a>
<a href={ Routes.adminPosts.path() }>Back to posts</a>
```

`index.html` and `show.html` print `context.flash.notice` at the top, as
Rails' scaffold views do (the `cumulus new` layout shows no flash).
`show.html` ends with Rails' `button_to "Destroy this post"`: a form with
`id="delete_post_form"`, `_method=delete` and the token field. Values print
by type: a `Bool` as Yes/No, a `Date` as `.datetimeLocal`, a reference as
`.hexString`, `nil` as nothing.

Printed after the `create` lines (nothing existing is edited, ADR 0029
decision 5):

```text
Next steps:

1. In app/config/routes.swift, add inside `body` (or put `adminPosts` in
   the `RequireAuthentication` group from `cumulus g auth`, to require sign-in):

        Group(before: StartFormToken()) { adminPosts }

2. In app/config/configure.swift, add Post.self to `app.cumulus.models`.

3. In app/config/configure.swift, before `try app.cumulus.routes(Routes.self)`, add:
        try app.cumulus.secrets.configure()
   (printed only when configure.swift does not already contain `secrets.configure()`)

4. Create the indexes: swift run App db prepare
```

### Generated tests

`AdminPostsTests` (`.serialized`; deletes every `posts` document first, as
`AuthTests` does for its collections): index, show, new, create valid (303 to
show, stored), create invalid (422, nothing stored, the error in the box —
only when the model has a `.presence` field), edit, update, destroy. Each
drives a `TestBrowser` with the form-token check on (ADR 0032), using private
`get`/`post`/`send` helpers in the file, as `AuthTests` does. The fixture is
`Post.filled` in the test file: every optional set, every `Bool` true, dates
in whole seconds.

`AdminPostsFormTests`: new and edit render, `RenderedForm(html, id:
"post_form")` decodes `Post.Draft`, `unsetFields` is empty, the token and
`_method` are right, and `apply` of the decoded draft gives back the fixture
(ADR 0028 decision 2). The delete form is checked for `_method=delete`.

### `cumulus g controller Admin::Posts index show about`

`Admin::Posts` and `admin/posts` are both accepted (Rails accepts both).

- REST read roles (`index`, `show`, `new`, `edit`) become one `Resources`
  in `admin_posts_routes.swift`; `show` and `edit` take `id: String`, since
  there is no model.
- Any other name becomes `static let adminPostsAbout = Get("admin/posts/about",
  Admin.PostsController.about)`.
- Each action renders `app/views/admin/posts/<action>.html`: Rails'
  `<h1>Posts#about</h1><p>Find me in app/views/admin/posts/about.html</p>`.
- `Tests/AppTests/AdminPostsControllerTests.swift` GETs each route and
  expects 200.
- `create`, `update` and `destroy` are a usage error: a write action needs a
  form and a `Draft`, which is the scaffold's job.

### `cumulus routes` shows the opt-out

```text
POST    /webhooks/stripe  StripeWebhooksController#create  formToken: .skip
PATCH   /admin/posts/:id  PostsController#update           StartFormToken
```

`RouteEntry` gains `public let checksFormToken: Bool`. In the filters column,
a non-GET row whose check is off ends with `formToken: .skip`, spelled as the
source spells it. GET and HEAD rows are never checked, so they never show
it. `rails routes` has no equivalent.

## Decisions

### 1. Output is written by Swift emitters, pinned by golden files and a nested build

The scaffold's output depends on its arguments, so `g auth`'s "copy a
checked-in tree byte for byte" cannot carry it. Each generated file is a
Swift function from the parsed arguments to a `String`, in `Sources/cumulus`.
`Tests/CumulusCLITests` pins each file's output for one argument set as a
golden file, and the gated nested build (`CUMULUS_GENERATOR_BUILD=1`)
generates `g auth` plus a scaffold covering every field type into a fresh
app, builds it and runs its tests against Mongo.

`Admin.swift` and `form_errors.html` have one source each, read from the
`AuthTemplate` resource, so the two generators cannot drift apart byte-wise.

*Rejected:* CumulusTemplates' text templates (ADR 0012) for the emitters.
Dogfooding, but the output is Swift and Cumulus templates, both full of
`{ … }`, so every brace would need escaping. More magic than it's worth.

### 2. One write policy for every generator: `create`, `identical`, `skip`, `force`

| The target… | Default | `--skip` | `--force` |
|---|---|---|---|
| doesn't exist | `create` | `create` | `create` |
| exists with the same bytes | `identical`, untouched | same | same |
| exists with other bytes | **refuse the whole run, write nothing** | `skip`, untouched | `force`, overwritten |

The refusal names every conflicting file and both flags. These are
Rails' words and flags; Rails prompts per file where Cumulus refuses, as `g
auth` already does. `--skip` and `--force` together are a usage error.
`g auth` moves to the same writer, so it gains `identical` and `--skip`;
its default is unchanged.

`identical` is what lets a scaffold run after `g auth`: the shared files
match, so no flag is needed. `--skip` is how #218 runs over the existing
`Post`.

**A skipped model breaks the build on purpose.** The controller calls
`Post()` and the tests build `Post.filled` from the generated field list.
Against a model the generator didn't write, those either don't exist or
don't match, and the compiler points at each line to fix. That is the
evidence #218 is asked to record.

*Rejected:* `--skip-model` alone, which still conflicts on `Admin.swift`;
and a separate `g scaffold_controller`, a fourth command for what `--skip`
already does.

### 3. Rails' seven actions, Rails' redirects

The scaffold generates index, show, new, create, edit, update and destroy.
Create and update redirect to show with Rails' notices ("Post was
successfully created."); destroy redirects to index. #218 has no show and
redirects to edit with Prose's notices; it deletes `show.html`, the route
role, the action and its test, and repoints two redirects. Generating for
the one consumer would fork the generator from Rails for one port.

### 4. A closed set of field types; enums are written by hand

The generator cannot know an enum's cases, and a template cannot name
`Post.Status` to list them (#166, not pulled into M2 by ADR 0028 decision 5).
A `status:enum(draft,published)` syntax would generate the enum, a
`CaseIterable` select and a `formOptions` member. **More magic than it's
worth:** #218's one enum needs custom options (the stored `scheduled` only
when the post has it, ADR 0028 decision 2), so it would be replaced anyway.

### 5. Tests don't know about authentication

The generated request tests run signed out. Wrapping `adminPosts` in
`RequireAuthentication` (as #218 must) makes them redirect, and they fail
until they sign in. Generated output depends only on the arguments, never on
which other files exist.

*Rejected:* detecting `Authentication.swift` (output changes with unrelated
files); an `--authenticated` flag (a helper that assumes `g auth`'s exact
`User` and routes, which #216 already changes for Prose).

### 6. Names come from the model and the namespace

From `Post` and `--namespace admin`:

| Thing | Name |
|---|---|
| collection | `posts` |
| controller | `Admin.PostsController`, `app/controllers/admin/` |
| route helper | `Routes.adminPosts`, file `admin_posts_routes.swift` |
| page types (ADR 0007) | `AdminPostsIndex`, `AdminPostsShow`, `AdminPostsNew`, `AdminPostsEdit` |
| components | `components/admin/post_item.html` → `AdminPostItem`, `components/admin/post_fields.html` → `AdminPostFields` |
| tests | `AdminPostsTests`, `AdminPostsFormTests` |

Rails' partial is `_post`, but without a namespace `components/post.html`
would compile to `Post`, the model's name. So the one-post component is
`post_item` (`PostItem`, `AdminPostItem`) in both cases. Fields are
`PostFields` / `AdminPostFields`. Only `admin`-style
single-segment namespaces are accepted, which is all `Namespace` needs in
M2.

Templates name only app types and `[String]` in `@template` props, never
`Date` or `ObjectID`, so #166 doesn't block any generated view.

### 7. `cumulus routes` prints the skip in the filters column

A sixth column would be empty on almost every row. The marker is spelled as
in source so it can be grepped for. `RouteEntry` gains one public stored
property; it is `Hashable` by its fields, so `hash(into:)` gains it too.

## Measured against #218

The port runs:

```bash
cumulus g scaffold Post title:text subtitle:text? bodyHTML:text slug:string? \
  published_at:datetime? category:references? featured:bool showTOC:bool \
  meta_description:text? --namespace admin --skip
```

Expected edits, each to be recorded on #213 or filed as a gap:

1. `Post.swift` is skipped; `Post()` and `Post.filled` don't compile.
   The port writes `Post(authorID:)` (ADR 0027) and its own fixture.
2. `status` is added to `Draft`, `apply` and the fields by hand (decision 4).
3. `apply` assigns `String` to the model's `SafeHTML` body: a compile error,
   fixed by calling #16's sanitizer — the edit #215 wants to be forced.
4. `param: "slug"` and `find(\.slug, …)` replace the id; the edit page gains
   `savedSlug` (ADR 0027).
5. Show is deleted; redirects go to edit with Prose's notices (decision 3).
6. The category text input becomes a select over `Category.ordered`.
7. `adminPosts` moves into the `RequireAuthentication` group; the tests sign
   in (decision 5).
8. The layout becomes #217's admin layout.
9. Index gains the status tabs and search; callbacks gain the derivations.

**Verdict.** The scaffold does not write #218: edits 3–9 are Prose's
behaviour, not boilerplate. What it gives the port is the parts that are
easy to get subtly wrong — the `Draft`/`apply` pair matching the fields
component, the token field, `_method`, the textarea newline, and the two
test files that prove them — and a compile error at each place the existing
model differs. That is worth keeping in M2. A scaffold that tried to absorb
edits 4–9 through flags would be more magic than it's worth.

## Rails analogue and the divergence

| Rails | Cumulus | Why it differs |
|---|---|---|
| `rails g model\|controller\|scaffold` | the same three commands | — |
| ERB generator templates, overridable in `lib/templates` | Swift emitters, not overridable | No runtime template lookup; customizing is out of scope (#213) |
| Prompts on a conflicting file | refuses the run unless `--skip`/`--force` | Non-interactive by default, as `g auth` |
| Edits `config/routes.rb` | writes `<name>_routes.swift`, prints the `body` line | ADR 0029 decision 5: no safe insertion point in Swift |
| Migration with column types | `@Model` struct; no migration | Schemaless; ADR 0026 defaults handle new fields |
| `post_params` in the controller | `Post.Draft` in its own file | ADR 0027: a typed struct is the permit list |
| `field:uniq` | `field:unique` | The word `Index` and `.unique` use |
| scaffold test without validations | `.presence` from non-optional `String`s, and a 422 test | In Swift the type says required |
| `belongs_to :category` from `references` | `categoryID: ObjectID` + index, no accessor | The referenced model may not exist yet; an accessor would not compile |
| generated code checked at boot | the nested build compiles and runs it | Templates and routes are Swift |

## Rejected (summary)

- Text templates via CumulusTemplates (decision 1).
- Editing `routes.swift` or `configure.swift` (settled by ADR 0029).
- A macro deriving `Draft` from the model (settled by ADR 0027).
- Enum field syntax (decision 4); auth-aware tests (decision 5).
- `--skip-model` / `g scaffold_controller` (decision 2).
- Per-file interactive prompts: unusable from tests and scripts.

## Consequences

- **CLI (`Sources/cumulus`):** `GenerateModel`, `GenerateController`,
  `GenerateScaffold`; a field-spec parser with typed usage errors; the
  English plural rules; one `GeneratedFile` writer used by all four
  generators, `g auth` included. `GeneratePending` stops answering `model`,
  `controller` and `scaffold`.
- **CumulusCore:** `RouteEntry.checksFormToken` and the filters-column
  marker. No other framework change.
- **Tests:** golden files per emitter; writer-policy tests (create,
  identical, refuse, skip, force); usage-error tests; the gated nested build
  generating `g auth` then a scaffold with every field type, then building
  and running its tests against Mongo. Also run under `swift:6.2-noble` for
  case-sensitive paths.
- **No new dependency.**
- **Not decided here:** `g job`, `g mailer` (M3); `g migration`; `cumulus d`;
  overridable templates; nested namespaces; irregular plurals.
- The #213 checklist box for the ADR 0032 follow-up is ticked when the
  `cumulus routes` change lands with #213, not by this record.
