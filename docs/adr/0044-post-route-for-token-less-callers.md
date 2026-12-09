# 0044 — `Post`: a route for callers that send no form token, and that can answer 200

**Status:** accepted · 2026-12-09 · amends 0041 decision 4 · spells out 0032's `Post` sample

Found while building #302. Consequences fall on #308.

## Pulling need (M3)

Prose's `UnsubscribesController#create` unsubscribes and then runs `render :create`.
The mail provider's one-click POST (RFC 8058) arrives at the same URL.
ADR 0041 decision 4 keeps that shape: `POST /unsubscribe?token=` "renders the
'done' page", inside `Group(formToken: .skip)`.

Today Cumulus cannot express it:

- ADR 0041's sample declares `unsubscribe` as a `Resource` with `create:`.
  Every `create:`, `update:` and `destroy:` must return `FormOutcome`, which
  is a 303 or a 422 (ADR 0027 decision 4). No write action can answer 200.
- Redirecting to a GET "done" page is not allowed either. RFC 8058 §3.1 says
  the mail sender "MUST NOT return an HTTPS redirect".
- ADR 0032's motivation already sketched `Post("webhooks/stripe", to: …)`
  under `.skip`, but no `Post` route exists.

## The surface

```swift
// prose-swift: app/config/routes.swift
Group(before: LoadSiteContext(), StartFormToken(), ResumeSubscriberSession()) {
    Root(PagesController.home)
    Resources("subscriptions", create: SubscriptionsController.create)
    Group(formToken: .skip) {
        Get("unsubscribe", UnsubscribesController.show)
        Post("unsubscribe", UnsubscribesController.create)
    }
}

// prose-swift: app/controllers/UnsubscribesController.swift
struct UnsubscribesController: Controller {
    @Sendable func create(_ req: Request) async throws -> any AsyncResponseEncodable {
        guard let subscriber = try await subscriber(from: req) else {
            return FormOutcome.redirect(to: Routes.root.path(), alert: "That link is invalid.")
        }
        try await subscriber.unsubscribe()
        return render(UnsubscribesCreate())   // 200: RFC 8058 forbids a redirect here
    }
}
```

```html
<!-- app/views/unsubscribes/show.html: Turbo turned off, because the answer is a 200 page -->
<form action="{ Routes.unsubscribe.path() }?token={ token }" method="post" data-turbo="false">
  <button>Yes, unsubscribe me</button>
</form>
```

`cumulus routes` prints the row the way it prints a `Get`:

```
POST  /unsubscribe  UnsubscribesController (App/routes.swift:6)  LoadSiteContext, StartFormToken, ResumeSubscriberSession, formToken: .skip
```

## Rails analogue and divergence

Rails: `post "unsubscribe" => "unsubscribes#create"` together with
`skip_forgery_protection only: :create`. Any action can `render`.

Cumulus diverges in two places:

- **`Post` takes any `AsyncResponseEncodable`, as `Get` does.** This is the
  one route on which a write can answer 200.
- **`Post` boots only inside `Group(formToken: .skip)`.** Anywhere else, boot
  throws `RouteError.postChecksFormToken`. A route that checks the form token
  serves a browser form, and Turbo's top-level form submit requires a redirect
  (Turbo 8.0.23 sets `mustRedirect`, ADR 0027 decision 4). Such routes keep
  `Resource`/`Resources` and `FormOutcome`, whose compile-time guard against
  the 200 mistake stands. `Post` is for callers that carry no token:
  webhooks, and a mail provider's RFC 8058 POST.

  Swift cannot see the enclosing `Group` at compile time, because result
  builders do not carry context. So this is a boot-time refusal, like the
  other route-table checks (ADR 0010 §3).

## Decisions

1. **`Post(_ pattern:, _ action:)`** is a `RouteContent`, beside `Get`.
   - Collection actions only: `(Request)`, with no placeholder. Both callers
     known today (webhooks, `/unsubscribe?token=`) have no path parameter. A
     pattern with a placeholder fails the existing `placeholderCount` check
     at boot.
   - It has a `some` initializer and an `any` initializer, kept separate for
     the reason `Get` gives (#194, #208).
   - `Routes.x.path()` returns the pattern's path, as on `Get`.
2. **Only under `.skip`.** If a `Post` row still checks the form token after
   collection, boot throws
   `RouteError.postChecksFormToken(path:file:line:)`, and nothing is
   registered.
3. **The route table** lists it as a `Get` is listed: the controller and the
   declaring `file:line` (there is no action name), the filters, and
   `formToken: .skip`.
4. **The filters still run**, as they do for every route under `.skip`
   (ADR 0032 decision 3), so `GET /unsubscribe` and `POST /unsubscribe` both
   start the form token and resume the session. A non-GET route still needs
   `secrets.configure()` (`RouteError.secretsNotConfigured`).
5. **ADR 0041 decision 4 is amended.** `unsubscribe` is `Get` plus `Post`
   inside `.skip`, not a `Resource`. The POST answers 200 with the done page.
   The confirmation page's form sets `data-turbo="false"`. The invalid-link
   redirect stays, as #308 decision 1 says. That branch is not a successful
   one-click unsubscribe, and the confirmation-page browser needs the alert.

## Rejected

- **`FormOutcome.page(_:)`, a 200 outcome.** It reopens the 200 mistake for
  every write action, which is exactly what ADR 0027 decision 4 made a
  compile error.
- **Redirecting to a GET done page.** RFC 8058 §3.1 forbids it for the
  provider's POST.
- **A `Resource`/`Resources` overload whose `create:` returns `any`.**
  Overload resolution would quietly pick it whenever the action's type is
  ambiguous, and nothing would tie it to `.skip`. This is more magic than
  it's worth.
- **`Post` allowed anywhere.** A Turbo form posting to it with a token would
  fail at runtime with "Form responses must redirect".
- **Member actions on `Post` (`Post("hooks/:id", …)`).** No caller needs one,
  so it is not added (prime directive 2).

## Consequences

- **CumulusCore:** new `Post.swift`, one `RouteError` case and one
  validation step. Tests in `PostRouteTests`. No dependency.
- **#302:** the unsubscribe stand-in in `PublicFormTokenTests` moves to
  `Get` plus `Post`. The README that `cumulus new` generates shows that
  shape.
- **#308:** ports `UnsubscribesController` with this shape. Its issue text,
  which says `Resource`, is superseded here.
- **ADR 0032:** its sketch `Post("webhooks/stripe", to:)` is spelled
  `Post("webhooks/stripe", StripeWebhooks.receive)`.
