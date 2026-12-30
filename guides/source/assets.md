# Assets

This guide shows how to give your pages style sheets, JavaScript and pictures,
in development and in production.

After reading this guide, you will know:

- which folder each file goes in, and how a page links to it
- how to style pages with your own CSS or with Tailwind
- how to add JavaScript to a page, and how to use a library
- which files need an address that never changes
- what happens to your files in production

## Before you start

You need a Cumulus app. [Getting Started](getting-started.md) builds one, and
[Layouts and components](layouts-and-components.md) explains the layout that is
around every page. The examples use a blog's `Post`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var body: String
}
#
# extension Post {
#     init() { self.init(id: ObjectID(), title: "", body: "") }
# }
```

You do not need Node, and there is no bundler, a tool that joins many files into
one. The browser loads the files you write.

## Know where files go

An asset is a file that a page loads: a style sheet, a script, a picture or a
font. Put each kind in its own folder:

- `app/assets/stylesheets` for CSS
- `app/assets/images` for pictures
- `app/javascript` for JavaScript you write
- `vendor/javascript` for JavaScript that others wrote

A new app has the last two. Make the others when you need them. The names
`stylesheets` and `images` are only a habit: every folder directly inside
`app/assets` works in the same way. The exception is `app/assets/tailwind`,
which holds [the source of your Tailwind styles](#style-pages-with-tailwind).

A page names an asset by its path inside that folder. The folder itself is not
part of the name:

- `app/assets/images/logo.png` is `logo.png`
- `app/assets/images/icons/star.svg` is `icons/star.svg`

> **Note:** all these folders share one set of names. If `logo.png` is in two of
> them, every page shows an error in development, and the build for production
> stops. Both name the two files.

> **Coming from Rails:** this is Propshaft, with the same folders and names. Two
> files with one name are an error here, where Propshaft takes the first.

## Add a style sheet

Put your CSS in `app/assets/stylesheets/application.css`:

```css
.post-body {
  line-height: 1.6;
  max-width: 40rem;
}
```

Link to it from the `<head>` of the layout, in
`app/views/layouts/application.html`:

```html app/views/layouts/application.html
@template(title: String, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>{ title }</title>
    { context.csrfMetaTags }
    <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
    <link rel="stylesheet" href={ context.assetPath("application.css") } data-turbo-track="reload">
    { context.importmapTags }
  </head>
  <body><main>@children</main></body>
</html>
```

`context.assetPath` turns the name into the address of the file. Always use it,
because [the address changes in production](#build-for-production).
`data-turbo-track="reload"` is for visitors who have a page open while you
deploy: when the style sheet has changed, the next link they follow loads the
whole page, and with it the new styles.

Save the CSS and reload the page. `cumulus dev` does not have to build anything
for a change to a style sheet, a script or a picture.

## Style pages with Tailwind

[Tailwind](https://tailwindcss.com) writes CSS for the class names it finds in
your pages. A new app is ready for it, and [Installing
Cumulus](installing-cumulus.md#add-tailwind) shows how to get the program. Then
use its classes in any template:

```html app/views/components/post_card.html
@template(post: Post)
<article class="rounded border border-gray-200 p-4">
  <h2 class="text-xl font-semibold">{ post.title }</h2>
  <p class="mt-2 text-gray-700">{ post.body }</p>
</article>
```

While `cumulus dev` runs, it also runs Tailwind, which writes
`app/assets/builds/tailwind.css`. That file is an asset like any other, and the
layout of a new app links to it. Git ignores it, because it is made again each
time.

Tailwind removes the browser's own look, so a heading without classes is plain
text. `app/assets/tailwind/application.css` gives headings, links, lists, form
fields and buttons simple styles to start with. A Tailwind class on an element
wins over them, and you can change or delete them.

Your own Tailwind settings, such as a color, go in the same file, after its
first line:

```css
@import "tailwindcss";

@theme {
  --color-brand: #0b5cad;
}
```

`text-brand` and `bg-brand` now work in your pages.

> **Note:** Tailwind reads your files as text and does not run them. It finds
> `text-red-700` only if a file has the whole name in it. A name that you put
> together, such as `"text-\(color)-700"`, gets no CSS. Write out each name you
> need.

If you do not want Tailwind, delete `app/assets/tailwind/application.css` and
the line with `tailwind.css` in the layout. A test in
`Tests/AppTests/AppTests.swift` looks for that line, so change it too.

## Show a picture

Put the file in `app/assets/images`, and name it in the page:

```html app/views/components/site_logo.html
<img src={ context.assetPath("logo.png") } alt="My blog" width="120" height="40">
```

With `width` and `height`, the browser keeps the space free while the picture
loads, so the text does not jump.

This is for pictures that belong to your app. A picture that a visitor uploads
is not an asset: [Attachments](attachments.md) is about those.

> **Coming from Rails:** there is no `image_tag` and no `stylesheet_link_tag`.
> You write the HTML, and `context.assetPath` is `asset_path`.

### Use a picture in CSS

Cumulus does not change the addresses inside a CSS file. A picture that you name
in one needs [an address that stays the same](#keep-an-address-the-same), so put
it in `public/images` and not in `app/assets`:

```css
.masthead {
  background-image: url("/images/paper.png");
}
```

> **Warning:** `url("paper.png")` with a file from `app/assets/images` works in
> development and not in production, where the file has another name. The same
> is true of a font, and of a style sheet that you load with `@import`.

## Add JavaScript to a page

A new app has [Stimulus](https://stimulus.hotwired.dev), a small library that
connects HTML to JavaScript. You write a controller, a class that looks after
one part of a page. It is not the controller that answers requests.

This one counts the characters in a title while someone types. Put it in
`app/javascript/controllers/character_count_controller.js`:

```js
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "count"]

  connect() {
    this.update()
  }

  update() {
    this.countTarget.textContent = this.inputTarget.value.length
  }
}
```

The HTML says which part of the page it looks after:

```html app/views/components/title_field.html
@template(post: Post)
<div data-controller="character-count">
  <label for="title">Title</label>
  <input id="title" type="text" name="title" value={ post.title }
         data-character-count-target="input" data-action="character-count#update">
  <p><span data-character-count-target="count"></span> characters</p>
</div>
```

- `data-controller` names the file, without `_controller.js` and with `-` for
  each `_`. A file in a folder, such as `posts/preview_controller.js`, is
  `posts--preview`.
- A target is an element that the controller uses. `inputTarget` is the one with
  `data-character-count-target="input"`.
- `data-action` runs a method when something happens. For a text field, that is
  typing.

Reload the page and type. You do not have to list the file for the browser:
every file in `app/javascript/controllers` whose name ends in `_controller.js`
is found.

> **Note:** a new app has a test that lists the scripts by name, in
> `Tests/AppTests/AppTests.swift`. After you add a script, `bin/check` fails
> there. Add its name to the list, such as
> `"controllers/character_count_controller"`.

> **Warning:** the number is a help for the writer and not a check. Anyone can
> send your form without the script. [Validations and
> callbacks](validations-and-callbacks.md#limit-the-length) shows how to refuse
> a title that is too long.

> **Coming from Rails:** the files that start Stimulus are the ones that
> stimulus-rails writes, so your controllers work here without a change.

## Name your scripts

The browser has to know which file `import "@hotwired/stimulus"` means. That is
in the import map, a list of names and files. Yours is in
`app/config/importmap.swift`:

```swift app/config/importmap.swift
import CumulusAssets

let importmap: Importmap = [
    .pin("application"),  // app/javascript/application.js
    .pin("@hotwired/turbo", to: "turbo.min.js"),  // vendor/javascript/
    .pin("@hotwired/stimulus", to: "stimulus.min.js"),
    .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
    .pinAll(from: "app/javascript/controllers", under: "controllers"),
]
```

- `pin` gives one file a name. Without `to`, the file is the name with `.js`.
- `pinAll` gives a name to every script in a folder. That is why a new
  controller needs no line of its own.

`context.importmapTags` in the layout writes the list into the page and starts
`app/javascript/application.js`. That file runs on every page, so a script that
is not about one part of a page can start there.

```swift app/config/configure.swift
# import CumulusCore
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try app.cumulus.assets.configure(importmap: importmap)
# }
```

## Share code between scripts

Say you write `app/javascript/dates.js`, with a function that several
controllers use. Give it a name in the import map:

```swift app/config/importmap.swift again
# import CumulusAssets
#
# let importmap: Importmap = [
#     .pin("application"),
#     .pin("@hotwired/turbo", to: "turbo.min.js"),
#     .pin("@hotwired/stimulus", to: "stimulus.min.js"),
#     .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
    .pin("dates"),
#     .pinAll(from: "app/javascript/controllers", under: "controllers"),
# ]
```

Then a controller can use it:

```js
import { formatDate } from "dates"
```

> **Warning:** always import by a name from the import map. `import
> "./dates.js"` works in development and not in production, where the file has
> another name.

## Use a library

There are two ways to use a library that someone else wrote. Both need its
build for browsers, often called ESM.

- **Keep a copy.** Download the file into `vendor/javascript` and pin it like
  one of your own. Your site then needs no other site to work, and the file
  changes only when you change it.
- **Load it from another site.** Give the pin an address with `url`.

This pins a library that colors code, in both ways. Use one of them:

```swift app/config/importmap.swift again
# import CumulusAssets
#
# let vendored: Importmap = [
#     .pin("application"),
    .pin("highlight.js", to: "highlight.min.js"),
# ]
#
# let importmap: Importmap = [
#     .pin("application"),
    .pin(
        "highlight.js",
        url: "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/highlight.min.js",
        preload: false),
# ]
```

A browser loads the scripts in the import map early, on every page. With
`preload: false` it waits until a script asks for this one, which is better for
a large library that few pages use.

> **Warning:** a script from another site can do everything that your own
> scripts can. Choose a site you trust, and put the exact version in the
> address.

> **Coming from Rails:** this is `config/importmap.rb` with `pin` and
> `pin_all_from`. There is no `bin/importmap pin` that downloads a file, so use
> `curl`. `vendor/README.md` says how to update Turbo and Stimulus.

## Keep an address the same

Some files are asked for by a fixed address, such as `/robots.txt` or
`/favicon.ico`. Put them in `public`. A file there has the address of its path:
`public/images/paper.png` is `/images/paper.png`.

Write the address into the page yourself. `context.assetPath` is not for these
files:

```html app/views/components/site_icon.html
<link rel="icon" href="/icon.png">
```

> **Warning:** anyone can open a file in `public` or an asset. Never put
> something private in either.

A browser asks each time whether a file in `public` has changed, so a new
version is seen at once. An asset is faster, because the browser does not ask.

## Find a name that is wrong

Names of assets are text, so the compiler does not check them. The page is shown
without the file, and the log of `cumulus dev` says what is missing:

```text
[ WARNING ] asset "logo.pgn" not found in any asset load path (searched: app/assets/builds, app/assets/images, app/assets/stylesheets, app/javascript, vendor/javascript)
```

A wrong file in the import map gives a warning too, each time a page is shown.
In production the app does not start with one, and the error names the pin.

A test can ask for a file that must be there:

```swift Tests/AppTests/AssetTests.swift
# import Testing
# import Vapor
# import VaporTesting
#
# struct AssetTests {
    @Test("the style sheet is there")
    func servesTheStyleSheet() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(.GET, "assets/application.css") { response in
                #expect(response.status == .ok)
            }
        }
    }
# }
```

## Build for production

In production, a visitor's browser keeps each asset for a year and does not ask
for it again. So that it still sees your changes, the name of the file holds a
short code made from what is in it, such as
`application-4f1c22d09b7e6a35.css`. When the file changes, so does its name.

One command makes these files:

```bash
swift run App assets build
```

It does this:

- It runs Tailwind, if your app uses it, and makes the CSS small.
- It copies every asset into `public/assets` under its new name, and deletes the
  copies that are no longer used.
- It makes a compressed copy of your scripts, your CSS and your SVG pictures.
  Browsers download the copy, often a third of the size or less.
- It writes a list of the old and new names, which `context.assetPath` reads.

The `Dockerfile` of your app runs the command, so you do not need it when you
deploy with containers. If you build in another way, run it after
`swift build -c release`, with the app you built:

```bash
.build/release/App assets build
```

It does not need MongoDB. In production the app does not start without the list,
and the error says to run this command.

You can try the command on your own machine. In development the app ignores what
it made, and git does too, so nothing can go stale.

The copies need the `gzip` program, which macOS and the `Dockerfile` of your app
have. Without it the command says so, and browsers download the whole files.

Cumulus does not rewrite your scripts or your own CSS, or make pictures such as
PNG and JPEG files smaller. Save pictures at the size you show them, and download
libraries in their small form, often named `.min.js`.

## What's next

- [Layouts and components](layouts-and-components.md) shows how one page can add
  something to the `<head>` of the layout.
- [Forms](forms.md) has the rest of the form that the title field belongs to.
- [Getting Started](getting-started.md#run-it-in-containers) runs an app as it
  runs in production.
