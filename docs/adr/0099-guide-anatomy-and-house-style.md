# 0099 — Guide anatomy and house style: a fixed start and end, one blog, and failing code that is checked

**Status:** accepted · 2026-12-26 · M6, epic #560

ADR 0098 settled how a guide is built. This record settles what a guide
contains and how it is written. The guides are for people outside the
project: the repository becomes public when they launch.

## What a guide's author writes

A shortened guide, `guides/source/queries.md`:

`````markdown
# Queries

This guide shows how to read documents from MongoDB: one at a time, as a
filtered and sorted list, or as a count.

After reading this guide, you will know:

- how to find one document by any field
- how to filter, sort and limit a list
- which mistakes the compiler catches for you

## Before you start

Read [Models basics](models-basics.md) first. The examples use its `Post`.

## Find one post

Use `find` when exactly one post should match. It throws when none does, and
the reader gets a 404 page:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, slug: String) async throws -> String {
        let post = try await Post.find(\.slug, slug, on: req.db)
#         return post.title
#     }
# }
```

> **Coming from Rails:** this is `Post.find_by!(slug: slug)`. The field is a
> key path, not a symbol, so the compiler checks its name.

A misspelled field does not compile:

```swift app/controllers/PostsController.swift fails: value of type 'Post' has no member 'slugg'
# import CumulusCore
# …
        let post = try await Post.find(\.slugg, slug, on: req.db)
# …
```

## What's next

- [Writes](writes.md) saves and updates what you found.
- [Indexes, migrations and seeds](indexes-migrations-and-seeds.md) keeps
  these queries fast.
`````

(The two `# …` lines stand for the hidden lines of the block above. A hidden
block declares `Post`.)

**Rails analogue:** the Rails Guides and their guidelines: the introduction,
the "After reading this guide, you will know" list and the callout boxes.
**Divergence:** the fixed parts are checked, not only recommended. "Before you
start" and "What's next" are ours. Rails has no failing samples; the check
is rustdoc's `compile_fail`, with the error's text added.

## Decisions

The first four are the owner's choices, 2026-12-26.

1. **The reader is a Swift developer.** A guide assumes basic Swift, and
   explains web and MongoDB terms where they first appear. Rails is named only
   in a "Coming from Rails" box, and a reader can skip every one. Getting
   Started sends a reader who is new to Swift to *The Swift Programming
   Language*.
2. **A fixed start and end, with a free middle.** In order: the `#` title, an
   introduction, "After reading this guide, you will know:" with three to
   five points, `## Before you start`, the guide's own sections, and
   `## What's next` with links to two or three guides. `bin/guides check`
   refuses a guide where one is missing or out of place, with its file and
   line. While fewer than three guides exist, it asks only for links to those
   there are. Getting Started has the same parts; its middle is steps to
   follow in order.
3. **Code that is meant to fail is checked.** `fails:` after the file name,
   then part of the expected error. See the next section.
4. **One blog, and each guide stands alone.** Examples use the blog that
   Getting Started builds: posts, comments and authors. Each guide declares
   the models it needs, in hidden lines if they are not its subject, so ADR
   0098's one module per guide stands. The same field has the same name in
   every guide. A guide may use another example where the blog does not fit,
   and says so.
5. **Three boxes, and no others.** A block quote starts with
   `**Coming from Rails:**`, `**Note:**` or `**Warning:**`. Any other block
   quote is an error. A note is something the reader is likely to trip over. A
   warning is something that loses data, breaks the app or opens a security
   hole.
6. **No front matter.** The title is the `#` heading, and the introduction's
   first sentence describes the guide on the index page. The order and
   grouping of the guides belong to the site's layout issue.
7. **A link to another guide names its source file,** `writes.md` or
   `writes.md#a-section`, so it also works on GitHub. The generator turns it
   into the page's link and refuses one that leads nowhere.
8. **A code block's file name is the path the reader would use,** such as
   `app/models/Post.swift`, as `cumulus new` lays an app out.

## Code that is meant to fail

- The block takes the place of the file it names, for this check only. It is
  compiled alone with the guide's other files, so it does not affect
  them or another failing block.
- The check passes when compiling fails and every error contains the text
  after `fails:`. It fails when the code compiles, or when any error is a
  different one. So a block shows one mistake.
- The page labels the block "Does not compile" and shows the text the author
  wrote. Building the site needs no compiler output.
- It works for Swift and for templates. A template can fail in Cumulus's
  template compiler or later in swiftc, and both count.
- A block whose error text holds a backtick is fenced with `~~~`, because
  Markdown does not allow one after a ```` ``` ```` fence.

Tried by hand on 2026-12-26 with the products of a built guides package
(macOS, Swift 6.4), running `swiftc -typecheck`. A misspelled field, a value
of a type `{ }` does not accept, a misspelled field in a template and an
interpolation in the wrong place each gave the expected error. The Swift
samples took about 0.3 s each, a template with its model 0.6 s.

**Risks.** The check reads SwiftPM's build folder, whose layout is not a
public interface and can change with the toolchain. It has not been tried on
Linux. If it proves fragile, the fallback is one SwiftPM target per failing
block, which is slower. A new Swift version can also reword an error, and the
guide is then edited. Quoting only the telling part of an error makes that
rarer.

## A file that changes twice (added 2026-12-27)

Getting Started has the reader edit `routes.swift` in three steps. Blocks that
name one file are joined, so only its last version could be shown.

````markdown
```swift app/config/routes.swift again
````

- `again` starts the file over. The blocks before it are an earlier version.
- Each version is compiled with the other files as they stand at the end of
  its `##` section, which is what the reader has when they finish the step. So
  a section holds one version of a file.
- In a guide that uses `again`, a block that is meant to fail is also compiled
  with the files of its own section, and not with later ones.
- The package's build compiles the last versions. `bin/guides check` compiles
  the earlier ones as it does failing blocks, by reading the same build folder,
  with the same risk. `swift format` checks only the last versions.

## Following a guide (added 2026-12-27)

The check compiles a guide's code and runs none of it. `bin/guides follow
getting-started` does what the guide tells its reader:

1. It runs the guide's own `cumulus new` and `cumulus g` commands, with the
   checkout's CLI.
2. It writes the last version of every file the guide shows, then makes the
   guide's diffs. A file the guide compiles but never shows is a stand-in for a
   generated one, and the app keeps the real one.
3. It runs the app's own `bin/check`: format, build and tests.

A diff block changes a file no guide compiles, such as a generated test or
`compose.yaml`:

````markdown
```diff compose.yaml
-      # SECRET_KEY_BASE: …
+      SECRET_KEY_BASE: …
```
````

Its old lines must be in the app's file exactly once. A file under `app/`
cannot be a diff, so its code is still compiled by the gate.

`bin/check` does not run this, because it builds a whole app and needs
MongoDB. Run it when the guide or a generator changes, and say so in the pull
request.

## House style

- **Speak to the reader as "you",** in the present tense and the active voice.
- **Start a section with what the reader wants to do,** then the code, then
  what it did. Headings are short, in sentence case, and name the task: "Find
  one post", not "The find method".
- **One idea in a paragraph.** Short sentences and common words. Never
  "simply", "just", "easy" or "obviously".
- **Explain a term the first time it appears** in each guide, or link to the
  guide that does.
- **American spelling,** as in Swift's own API names and Rails' guidelines.
- **Be honest about limits.** Say what Cumulus does not do where a reader
  would look for it, and what to do instead. Promise nothing about the future.
- **Nothing internal.** No issue, ADR or milestone numbers, and no mention of
  Prose.
- **Show only the lines that matter.** Hide the rest with `# `, but never
  hide something the reader must type.
- **Shell commands and their output are separate blocks.** A command has no
  `$` in front, so it can be copied whole.
- **Wrap the Markdown at 80 columns.**

Nothing checks these; the reviewer of each guide does.

## What this touches

Only `guides/`: the generator's reader, `bin/guides`, the styles for the
boxes and the failing label, and the tests. No framework target changes and
there is no new dependency. `trial.md` gets the fixed parts and one failing
block, as the check's own example, until the first real guide replaces it.

## Rejected

- **Written for Rails developers first.** Longer guides that a Swift
  developer without Rails cannot follow easily.
- **No mention of Rails.** It leaves out why much of Cumulus looks as it does.
- **Rails Guides' own shape.** A reader who arrives from a search is not told
  what to read first.
- **One template for the whole guide.** Small subjects get padded, and
  explanations end up far from their examples.
- **Failing code with only a label.** It can become wrong unnoticed, which
  compiled guides exist to prevent.
- **No failing code.** Readers would never see the errors they will meet.
- **One app that grows through all the guides.** They would have to be read
  in order, and an early edit could break every later one.
- **A new example in each guide.** Readers learn new models every time.

## Not covered

The order and grouping of the guides, search, previous and next links and the
visual design. The checks described here are built before the first guide is
written.
