# 0048 — `Post` is renamed `PostRoute`: a route value must not take a Prose model's name

**Status:** accepted · 2026-12-09 · amends 0044 (the type's name only) · extends 0024

Issue #331. Found porting #311 in prose-swift.

## Pulling need (M3)

ADR 0044 added the route value `CumulusCore.Post<C>`. Prose's central model is
`Post` (`app/models/post.rb`), and prose-swift declares it as `App.Post`. The
two names collide in two places:

- **The app target.** A module's own declarations shadow its imports, so in
  prose-swift `Post` always means the model. The routes file ADR 0044 gives
  #308 does not compile:

  ```swift
  // prose-swift: app/config/routes.swift
  Group(formToken: .skip) {
      Get("unsubscribe", UnsubscribesController.show)
      Post("unsubscribe", UnsubscribesController.create)   // App.Post.init — error
  }
  ```

  The only spelling that compiles is `CumulusCore.Post(...)`.
- **Test files.** A file with `@testable import App` and `import CumulusCore`
  finds `Post` ambiguous. When cumulus `master` gained 0044, prose-swift's test
  target stopped building (`'Post' is ambiguous for type lookup`, then
  `cannot infer contextual base` at every `.published`). prose-swift#18
  restored it with `typealias Post = App.Post` in the test target.

A blog's model is called `Post` in Prose and in the canonical Rails example,
so every app of the kind Cumulus is built for hits this on its first model.

## The surface

```swift
// prose-swift: app/config/routes.swift (#308)
Group(before: LoadSiteContext(), StartFormToken(), ResumeSubscriberSession()) {
    Root(PagesController.home)
    Resources("subscriptions", create: SubscriptionsController.create)
    Group(formToken: .skip) {
        Get("unsubscribe", UnsubscribesController.show)
        PostRoute("unsubscribe", UnsubscribesController.create)   // answers 200: RFC 8058
    }
}
```

```swift
// a test file: no typealias, no qualification
@testable import App
import CumulusCore

let post = Post(authorID: identity.id)   // the model; nothing else is called Post
```

`cumulus routes` is unchanged; it prints the HTTP method, not the type name:

```
POST  /unsubscribe  UnsubscribesController (App/routes.swift:6)  LoadSiteContext, StartFormToken, ResumeSubscriberSession, formToken: .skip
```

## Rails analogue and divergence

Rails: `post "unsubscribe" => "unsubscribes#create"`. Rails' route DSL is
lowercase methods on the routing mapper, which never share a namespace with
model constants. Cumulus's route values are types built inside a result
builder (ADR 0010), so they share the module-level type namespace with the
app's models. That is why the name has to avoid the models, and the Rails
spelling `post` cannot be copied. A lowercase free function `post(...)` beside
the capitalised `Get(...)`, `Resources(...)` and `Group(...)` would make one
route type look unlike the rest.

## Decisions

1. **`Post<C>` is renamed `PostRoute<C>`.** Its initializers, its `.skip`-only
   rule and everything else in ADR 0044 are unchanged. No `Post` typealias is
   kept for compatibility, because a typealias with that name keeps the
   clash. It is a source break, and it has no callers outside this repository:
   prose-swift has not ported #308, and only cumulus tests and the generated
   README use the type.
2. **The error case keeps its name.** `RouteError.postChecksFormToken`
   describes the HTTP method, which is still POST. Its message now names the
   type: `PostRoute("/unsubscribe") is outside Group(formToken: .skip); …`.
3. **`Get` is not renamed.** No Prose model is called `Get`. Renaming it for
   symmetry answers no need (prime directive 2), and `Get` is the most used
   route value in every app.
4. **Pin: no public Cumulus type takes a Prose model's name.**
   `PublicTypeNameTests` (ADR 0024) gains a check:
   - The names its scanner finds must not intersect Prose's model names,
     except the accepted set.
   - The model names are a list committed in the test: the class names of
     `prose-rails/app/models/*.rb` as of 2026-12-09. They are Prose's real
     models, not guesses about other apps.
   - A new collision fails with both names. The remedy is a rename through
     `/design-api`, or a written acceptance that widens the accepted set.
5. **Accepted clash: `Model`.** CumulusData's `Model` protocol shares its name
   with Prose's `Model` class (`app/models/model.rb`, RubyLLM's
   `acts_as_model` registry behind the admin chat). That model is M5's to port. Renaming
   the protocol at the centre of the ODM, the macro and every expansion
   answers no M3 need. M5's port decides the spelling of the app type, for
   example `AIModel`, or writes `CumulusData.Model` in its few conformances.
   Until then `Model` is the one name in the accepted set.
6. **`Group` stays as ADR 0024 left it.** It already clashes with
   `MongoKitten.Group`, accepted there. No Prose model is called `Group`.

## Rejected

- **`Webhook(...)`, named for its intent.** ADR 0044's only callers do carry
  no token. But the RFC 8058 confirmation page's browser form also posts to
  this route, so the name would misdescribe it.
- **Keeping `Post` and documenting `CumulusCore.Post(...)` plus the test
  typealias.** Every blog-shaped app would pay a workaround line forever to
  save one rename today, while the rename is still free.
- **Renaming all route values (`GetRoute`, `RootRoute`, …) for symmetry.**
  This churns every app's routes file for clashes that do not exist.
- **A lowercase `post(...)` function, the Rails spelling.** It is one
  function among types, and a result builder's expressions read as types
  everywhere else in the DSL.

## Consequences

- **CumulusCore:** rename `Routing/Post.swift` to `Routing/PostRoute.swift`
  and the type to `PostRoute`, and update the doc examples in it and in
  `Group.swift`. Update `RouteError.postChecksFormToken`'s message.
- **Tests:** rename `PostRouteTests` uses, the stand-in in
  `CumulusFixturesTests/PublicFormTokenTests.swift`, and update the boot error
  message pin. Add decision 4's check to
  `CumulusDataTests/PublicTypeNameTests.swift`.
- **Generator:** `Sources/cumulus/AppTemplate/README.md` shows
  `PostRoute(...)`. A generated app's template tests that read it are updated.
- **prose-swift:** once this lands, drop
  `Tests/AppTests/Support/PostName.swift` (prose-swift#18's typealias).
- **ADR 0044, 0041 decision 4 and ADR 0032's sketch** read `PostRoute` where
  they say `Post(...)`. Accepted ADRs are not edited (`docs/adr/README.md`);
  this record is the substitution table:

  | ADR | Written | Read as |
  |---|---|---|
  | 0032 | `Post("webhooks/stripe", StripeWebhooks.receive)` | `PostRoute("webhooks/stripe", StripeWebhooks.receive)` |
  | 0041 decision 4 (as amended by 0044) | `Post("unsubscribe", UnsubscribesController.create)` | `PostRoute("unsubscribe", UnsubscribesController.create)` |
  | 0044 | `Post(_ pattern:, _ action:)`, `Post.swift` | `PostRoute(_ pattern:, _ action:)`, `PostRoute.swift` |

- **#308** ports unsubscribe with `PostRoute`.
- No dependency. No storage or migration.
