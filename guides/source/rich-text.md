# Rich text

This guide shows how to accept text with formatting, such as headings, links and
pictures, and how to show it without letting anyone put a script in your pages.

After reading this guide, you will know:

- how to store HTML that somebody wrote, and clean it first
- what cleaning keeps, and what it removes
- how to allow videos from a site you choose
- how to show comments that visitors write
- when you may trust HTML without cleaning it

## Before you start

Read [Models basics](models-basics.md) first, or know how to declare a model.
You also need to know how a form reaches an action, which [Getting
Started](getting-started.md#receive-the-form) shows. The examples use the posts
and comments of its blog.

## Why HTML has to be cleaned

A template [escapes every
`String`](the-template-language.md#trust-what-a-visitor-typed). If somebody types `<b>Hello</b>`, visitors
see those characters and not bold text. That is safe, and it is what you want
for a title.

It is not enough for the body of a post, where the writer needs headings and
links. Such a body is HTML, and the page must show it as HTML. But HTML can also
hold a script, and a script in a post runs in the browser of everyone who reads
it. It can act in their name on your site. This attack is called cross-site
scripting, or XSS.

So clean the HTML before you store it. Cleaning keeps a list of harmless tags
and removes everything else. Cumulus's `HTMLSanitizer` does this, and gives back
a value of the type `SafeHTML`. A template writes `SafeHTML` as HTML, and
nothing else.

> **Coming from Rails:** this is the `sanitize` helper. Rails cleans the HTML on
> every page view. Here you clean it once, when it is saved, and the type
> remembers that it is clean. There is no `html_safe` and no `raw`.

## Store a formatted body

Give the field the type `SafeHTML`:

```swift app/models/Post.swift
import CumulusData
import CumulusView
import Foundation

@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var bodyHTML: SafeHTML
    var createdAt: Date
    var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(
#             id: ObjectID(), title: "", bodyHTML: SafeHTML(trusted: ""), createdAt: now, updatedAt: now)
#     }
# }
```

The database holds it as ordinary text.

A form can only send a `String`, so the `Draft` has one. `apply` cleans it, in
`app/models/Post+Draft.swift`:

```swift app/models/Post+Draft.swift
import CumulusView

extension Post {
    struct Draft: Decodable, Sendable {
        var title: String
        var bodyHTML: String
    }

    mutating func apply(_ draft: Draft) {
        title = draft.title
        bodyHTML = HTMLSanitizer().sanitize(draft.bodyHTML)
    }
}
```

You cannot forget this step. A `String` does not fit in the field, so the app
does not build without it:

```swift app/models/Post+Draft.swift fails: cannot assign value of type 'String' to type 'SafeHTML'
# import CumulusView
#
# extension Post {
#     struct Draft: Decodable, Sendable {
#         var title: String
#         var bodyHTML: String
#     }
#
    mutating func apply(_ draft: Draft) {
        title = draft.title
        bodyHTML = draft.bodyHTML
    }
# }
```

> **Note:** clean HTML from everywhere, not only from forms. An import, or
> another program that sends posts to your app, needs the same line.

## Show it

A template writes a `SafeHTML` value as HTML:

```html app/views/posts/show.html
@template(post: Post)
<h1>{ post.title }</h1>
<div class="post-body">{ post.bodyHTML }</div>
```

In a `<textarea>` or an attribute, a tag inside the value could end the box
early. Cumulus refuses `SafeHTML` there. Write its `value`, which is a `String`
and is escaped:

```html app/views/components/post_fields.html
@template(post: Post)
<label for="title">Title</label>
<input id="title" type="text" name="title" value={ post.title }>
<label for="bodyHTML">Body</label>
<textarea id="bodyHTML" name="bodyHTML">
{ post.bodyHTML.value }</textarea>
```

The writer types HTML into this box. Cumulus has no editor with buttons for bold
text and headings. Several exist as JavaScript libraries, such as
[Trix](https://trix-editor.org), and they put the HTML they make into a form
field. Clean it in the same way: the browser is not under your control, so an
editor that only makes good HTML protects nothing.

## Know what is kept

`HTMLSanitizer()` keeps what an article needs:

- paragraphs, headings, lists, quotes, code and tables
- bold, italic, underlined, struck-out and marked text
- links, and pictures with their captions

It removes the rest. A tag that is not on the list goes away and its text stays,
such as the text on a `<button>`. A few go away with everything in them:
scripts, style sheets, drawings in SVG, text boxes and lists of options. For
example, this:

```text
<h2 onclick="steal()">Soup</h2><script>steal()</script><p style="color: red">Hot</p>
```

becomes this:

```text
<h2>Soup</h2><p>Hot</p>
```

Attributes have a list too:

- Links go only to `http`, `https`, `mailto` and `tel` addresses, or to a page
  of your own site. A link that starts with `javascript:` loses its address.
- `class` stays, so an editor's own classes still work. `style` goes.
- `id` stays only on headings from `<h2>` to `<h4>`.
- Attributes that start with `data-` go. The scripts on your pages may react to
  them.

You cannot add a tag to the list. If you need one, make a component for it and
keep the text in a field of its own.

> **Note:** cleaning also writes the HTML in one standard form, so what you
> store can differ a little from what was typed. Cleaning it again changes
> nothing.

> **Note:** the longest text it accepts is 4 MB. It cuts off the rest.

### See what was removed

`removals` says what cleaning would take away, so you can tell the writer:

```swift app/models/Post+Removals.swift
import CumulusView

extension Post {
    static func tagsRemoved(from html: String) -> [String] {
        HTMLSanitizer().removals(in: html).compactMap { removal in
            guard case .element(let name) = removal.kind else { return nil }
            return name
        }
    }
}
```

## Allow videos from one site

A video from another site is an `<iframe>`, a page inside your page. Cleaning
removes every one, because it could show anything. Name the sites you accept,
and give the sanitizer a name of its own, in
`app/models/HTMLSanitizer+Post.swift`:

```swift app/models/HTMLSanitizer+Post.swift
import CumulusView

extension HTMLSanitizer {
    static let post = HTMLSanitizer(embeds: [.youTube])
}

extension HTMLSanitizer.Embed {
    static let youTube = HTMLSanitizer.Embed(host: "www.youtube.com", pathPrefix: "/embed/")
}
```

This keeps an `<iframe>` whose address is `https://www.youtube.com/embed/` and
then the id of a video, and no other. An address with anything after the id,
such as `?start=30`, is removed as well.

Then use `HTMLSanitizer.post.sanitize(…)` in `apply`. With one name for the
rules, every part of your app cleans a post in the same way.

> **Note:** write the host in lower case, and start the path with `/`. A mistake
> here is not an error. It matches nothing, so every video is removed.

## Show what visitors write

Visitors need less than writers do. A common choice is Markdown, where
`**bold**` is bold text. Store what they typed, and make the HTML when you show
it:

```swift app/models/Comment.swift
import CumulusData
import CumulusView
import Foundation

@Model("comments")
struct Comment: Equatable {
    var id: ObjectID
    var postID: ObjectID
    var author: String
    var body: String
    var createdAt: Date
    var updatedAt: Date
}
```

```swift app/models/Markdown.swift
# enum Markdown {
#     static func html(from text: String) -> String { text }
# }
```

```swift app/models/Comment+BodyHTML.swift
import CumulusView

extension Comment {
    var bodyHTML: SafeHTML {
        HTMLSanitizer.comment.sanitize(Markdown.html(from: body))
    }
}
```

`Markdown.html(from:)` is a function you write yourself, with a library such as
Apple's [swift-markdown](https://github.com/swiftlang/swift-markdown). Cumulus
does not read Markdown. Libraries like this one pass on any HTML that is in the
text, so the cleaning is what keeps the page safe.

`HTMLSanitizer.comment` has a shorter list: paragraphs, bold and italic text,
struck-out text, code, lists, quotes, links and the three largest headings.
There are no pictures and no videos. It also changes every link. The link opens
in a new tab, and `rel="nofollow"` tells search engines not to count it, which
makes your comments less useful to people who post advertisements.

If your comments have no formatting, you need none of this. Write
`{ comment.body }`, and the template escapes it.

## Mix your own parts into a text

Some things in a text are more than HTML: a picture in several sizes, or a video
that your app has a record of. An editor can store such a thing as an
`<action-text-attachment>` tag that holds only an id. The rich text editor of
Rails uses the same tag. Say which kinds you accept:

```swift app/models/HTMLSanitizer+Attachments.swift
import CumulusView

extension HTMLSanitizer {
    static let article = HTMLSanitizer(attachments: [.recipe])
}

extension HTMLSanitizer.AttachmentKind {
    static let recipe = HTMLSanitizer.AttachmentKind("recipe")
}
```

This keeps a tag such as the one below. `sgid` holds the kind, a colon and the
id:

```text
<action-text-attachment sgid="recipe:42" content-type="text/html"></action-text-attachment>
```

When you show the text, `RichText` puts a component of yours in place of each
tag:

```html app/views/posts/article.html
@template(post: Post, recipes: [String: String])
<RichText html={ post.bodyHTML } attachment={ { recipeCard(for: $0, in: recipes) } } />
```

```html app/views/components/recipe_card.html
@template(name: String)
<aside class="recipe">{ name }</aside>
```

```swift app/models/RecipeCards.swift
import CumulusView

@Sendable func recipeCard(
    for attachment: RichText.Attachment, in recipes: [String: String]
) -> (any Template)? {
    guard attachment.kind == .recipe, let id = attachment.id, let name = recipes[id] else { return nil }
    return RecipeCard(name: name)
}
```

A template cannot wait for the database, so load the recipes in the action.
`RichText.attachments(in: post.bodyHTML)` lists the tags in a text, and with it
the ids to load. A tag whose answer is `nil` shows nothing.

> **Warning:** anyone who can write a post can put any id in such a tag. Check
> in your function, or in the query before it, that the reader may see the
> document.

## Trust HTML you made yourself

`SafeHTML(trusted:)` makes a `SafeHTML` value without cleaning anything. Use it
only for HTML that is written in your own code:

```swift app/models/SafeHTML+Separator.swift
import CumulusView

extension SafeHTML {
    static let separator = SafeHTML(trusted: "<hr class=\"wide\">")
}
```

> **Warning:** never put a value into the text you give to `trusted`, not even a
> name or a number from a form. If a value is needed, write a component, which
> escapes it.

To check an app, search its code for `trusted:`. Every place where unescaped
HTML can enter a page has that word in it, or comes from the sanitizer.

## Clean older posts again

Posts are cleaned when they are saved. If you make the rules stricter later, for
example by removing a video site, the stored posts do not change. Clean them
once more with a function like this one:

```swift app/models/Post+CleanAgain.swift
import CumulusData
import CumulusView

extension Post {
    static func cleanAgain(on db: Database) async throws {
        for try await var post in Post.where().each(on: db) {
            let html = post.bodyHTML.value
            guard !HTMLSanitizer.post.removals(in: html).isEmpty else { continue }
            post.bodyHTML = HTMLSanitizer.post.sanitize(html)
            try await post.save(on: db)
        }
    }
}
```

Documents that were written to the database by another program were never
cleaned. Cumulus reads them as `SafeHTML` all the same, so clean them too.

## Test the cleaning

Send the worst thing you can think of through `apply`, and look at what is left:

```swift Tests/AppTests/PostBodyTests.swift
# import CumulusView
# import Testing
#
# struct PostBodyTests {
    @Test("a script does not reach a post")
    func removesAScript() {
        var post = Post()
        post.apply(Post.Draft(title: "Soup", bodyHTML: "<p>Hot</p><script>alert(1)</script>"))
        #expect(post.bodyHTML == SafeHTML(trusted: "<p>Hot</p>"))
    }
# }
```

## What's next

- [Validations and callbacks](validations-and-callbacks.md) shows how to refuse
  a post, for example one without a body.
- [Models basics](models-basics.md) explains the fields of a model, and how to
  change one that has data.
- [Queries](queries.md) shows how to go through many posts one at a time.
