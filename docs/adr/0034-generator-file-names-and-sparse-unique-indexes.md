# 0034 — Generators: controller file names, sparse unique indexes, refused model names

**Status:** accepted · 2026-12-07 · amends 0033 (the scaffold and controller
file tables; the `unique` modifier; the `apply` sample; the refused names)

Issue #213. The review of PR #248 built ADR 0033's generators with argument
sets its samples did not cover. Four of its findings change what 0033
decided or showed.

## Decisions

### 1. A namespaced controller's file carries the namespace in its name

| | ADR 0033 | Now |
|---|---|---|
| `g scaffold Post --namespace admin` | `app/controllers/admin/PostsController.swift` | `app/controllers/admin/AdminPostsController.swift` |
| `g controller Admin::Posts` | the same | the same |
| without a namespace | `app/controllers/PostsController.swift` | unchanged |

The type is still `Admin.PostsController`, and every other name in 0033
decision 6 stands.

Swift refuses two source files with the same basename in one module
(`filename "PostsController.swift" used twice`). A public site and its admin
both having a `PostsController` is the ordinary case, not an edge: a
`cumulus new` app has `PagesController.swift`, and prose-swift already has
`app/controllers/PostsController.swift`, the very name #218's scaffold
would write. Rails has no such rule, because Ruby files are not compiled
into one module.

No other generated file needs this. Models and tests are flat directories,
the routes file already carries the namespace, and the namespace enum can
only meet a file named for a type that would clash anyway.

For what a name cannot prevent, every generator refuses a run that would
leave two `.swift` files with one basename under `app/`, naming both paths,
whatever `--skip` or `--force` says.

`cumulus g auth`'s own controllers (`admin/SessionsController.swift`, …)
keep their names; they are caught by the refusal if an app has a top-level
twin.

*Rejected:* only refusing. #218 would then start with a rename by hand, and
so would every app with a public and an admin controller for one resource.

### 2. `unique` on an optional field is a sparse unique index

`code:string?:unique` generates `Index(\.code, unique: true, sparse: true)`.
A required field keeps `Index(\.slug, unique: true)`.

`@Model` leaves a nil optional out of the document, and a plain unique
index treats every document without the field as the same key, so the
second record with no value was refused with "has already been taken" once
`db prepare` had run. Rails' unique index on a nullable column admits any
number of NULLs; a sparse index is the same promise. `.unique` already
skips nil (ADR 0030 §4), so the rule and the index now agree.

An optional field with `index`, and a `references` field, stay non-sparse.

### 3. `apply` assigns through `self`

`self.title = draft.title`, on every line. A field named `draft` is
ordinary, and without `self` it assigns to the parameter.

### 4. Model names the generated code cannot carry are usage errors

Refused, with the reason in the message:

- a name whose variable form is a Swift keyword (`Case`, `Class`) or a name
  the generated controller and pages already bind (`Req`, `Id`, `Errors`,
  `Context`, …);
- a name the generated app code spells as a type (`Request`, `Controller`,
  `Routes`, `Draft`, `Date`, …, and the namespace's own type), which the
  model would shadow.

Not refused: a name another module also exports (`Flag`, `File`, `Session`,
`Tag`). The generated tests write the model as `App.<Type>`, as the
generated `AuthTests` write `App.Session`, and name their record `record`,
so no model name meets a test local.

### 5. Quote a spec that ends in `?`

zsh expands `?` and stops with `no matches found` before `cumulus` runs.
The commands' help says so. ADR 0033's samples are unquoted; write
`'published_at:datetime?'`.

## Consequences

- The goldens and `GeneratorNames.controllerPath` change; an app scaffolded
  before this keeps building, with the old file name.
- #218's command is unchanged and no longer collides with
  `app/controllers/PostsController.swift`.
- No framework change, no new dependency.
