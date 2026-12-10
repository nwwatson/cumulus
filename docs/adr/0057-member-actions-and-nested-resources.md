# 0057 — `Member` and `NestedResources`: custom member writes and nested writes that check the form token

**Status:** accepted · 2026-12-10 · extends 0010, 0027 · leaves 0044/0048 (`PostRoute`) unchanged

Issue #351. Found by the #309 port survey.

## Pulling need (M3)

Prose's `config/routes.rb`, inside `namespace :admin`:

```ruby
resources :newsletters do
  member do
    post :send_newsletter      # #310
    post :schedule             # #310
    get :preview               # #310
  end
end
resources :segments do
  member { get :count }        # #309
end
resources :subscribers, only: [ :index, :show ] do
  resources :subscriber_labelings, only: [ :create, :destroy ]   # #309
end
```

`Admin::SubscriberLabelingsController#create` reads `params[:subscriber_id]`
from the path and `params[:subscriber_label_id]` from the body, then redirects
to `admin_subscriber_path(@subscriber)`. `#destroy` reads both ids from the
path. `Admin::NewslettersController#send_newsletter` and `#schedule` load
`params[:id]` and redirect.

Today Cumulus serves member GETs (`Get("admin/segments/:id/count", …)`), but
it has no form-token-checked write that is not one of `Resources`' seven
actions:

- `Resources` and `Resource` declare only `create`, `update` and `destroy`.
- `PostRoute` is collection-only, and boots only inside
  `Group(formToken: .skip)` (ADR 0044 decision 2). It is for callers that
  send no token, so it is the wrong tool for an admin's button.

## The surface

```swift
// prose-swift: app/config/admin_newsletters_routes.swift (#310)
extension Routes {
    static let adminNewsletters = Resources(
        in: admin,
        index: Admin.NewslettersController.index,
        new: Admin.NewslettersController.new,
        create: Admin.NewslettersController.create,
        show: Admin.NewslettersController.show,
        edit: Admin.NewslettersController.edit,
        update: Admin.NewslettersController.update,
        destroy: Admin.NewslettersController.destroy)
    /// `POST /admin/newsletters/:id/send_newsletter`. Rails analogue:
    /// `member { post :send_newsletter }`, `send_newsletter_admin_newsletter_path`.
    static let sendAdminNewsletter = Member(
        of: adminNewsletters, post: "send_newsletter", Admin.NewslettersController.sendNewsletter)
    static let scheduleAdminNewsletter = Member(
        of: adminNewsletters, post: "schedule", Admin.NewslettersController.schedule)
    /// A member GET is a `Get`, as `segments#count` already is (decision 5).
    static let previewAdminNewsletter = Get(
        "admin/newsletters/:id/preview", Admin.NewslettersController.preview)
}

// prose-swift: app/config/admin_subscribers_routes.swift (#309)
extension Routes {
    static let adminSubscribers = Resources(
        in: admin, index: Admin.SubscribersController.index, show: Admin.SubscribersController.show)
    /// `POST   /admin/subscribers/:id/subscriber_labelings`
    /// `DELETE /admin/subscribers/:id/subscriber_labelings/:label_id`
    /// Rails analogue: `resources :subscribers do resources :subscriber_labelings,
    /// only: [:create, :destroy] end`.
    static let adminSubscriberLabelings = NestedResources(
        under: adminSubscribers, param: "label_id",
        create: Admin.SubscriberLabelingsController.create,
        destroy: Admin.SubscriberLabelingsController.destroy)
}

// in Routes.body, inside the signed-in admin group:
Group(before: RequireAuthentication(), LoadAdminLayout()) {
    adminRoot
    adminPosts
    adminNewsletters
    sendAdminNewsletter
    scheduleAdminNewsletter
    previewAdminNewsletter
    adminSubscribers
    adminSubscriberLabelings
}
```

```swift
// prose-swift: app/controllers/admin/AdminNewslettersController.swift (#310)
extension Admin.NewslettersController {
    func sendNewsletter(_ req: Request, id: ObjectId) async throws -> FormOutcome {
        let newsletter = try await Newsletter.find(\.id, id, on: req.db)
        guard newsletter.canSend else {
            return .redirect(to: Routes.adminNewsletters.editPath(id), alert: "This newsletter cannot be sent.")
        }
        try await newsletter.send(on: req)
        return .redirect(to: Routes.adminNewsletters.path(), notice: "Newsletter is being sent.")
    }
}

// prose-swift: app/controllers/admin/AdminSubscriberLabelingsController.swift (#309)
extension Admin {
    struct SubscriberLabelingsController: Controller {
        struct Labeling: Decodable { let subscriberLabelID: ObjectId }

        func create(_ req: Request, subscriberID: ObjectId) async throws -> FormOutcome {
            var subscriber = try await Subscriber.find(\.id, subscriberID, on: req.db)
            let label = try await SubscriberLabel.find(\.id, try req.form(Labeling.self).subscriberLabelID, on: req.db)
            ...
            return .redirect(to: Routes.adminSubscribers.path(subscriberID))
        }

        func destroy(_ req: Request, subscriberID: ObjectId, labelID: ObjectId) async throws -> FormOutcome {
            ...
            return .redirect(to: Routes.adminSubscribers.path(subscriberID))
        }
    }
}
```

```html
<!-- app/views/admin/newsletters/edit.html: a plain form, token from RenderContext (ADR 0028) -->
<form action="{ Routes.sendAdminNewsletter.path(newsletter.id) }" method="post">
  <input type="hidden" name="authenticity_token" value="{ context.formToken }">
  <button>Send now</button>
</form>

<!-- app/views/admin/subscribers/show.html -->
<form action="{ Routes.adminSubscriberLabelings.path(subscriber.id, label.id) }" method="post">
  <input type="hidden" name="_method" value="delete">
  <input type="hidden" name="authenticity_token" value="{ context.formToken }">
  <button>Remove</button>
</form>
```

`cumulus routes`, with no change to its format:

```
POST    /admin/newsletters/:id/send_newsletter              NewslettersController (App/admin_newsletters_routes.swift:16)  …, RequireAuthentication, LoadAdminLayout  ObjectId
POST    /admin/subscribers/:id/subscriber_labelings          SubscriberLabelingsController#create                         …, RequireAuthentication, LoadAdminLayout  ObjectId
DELETE  /admin/subscribers/:id/subscriber_labelings/:label_id  SubscriberLabelingsController#destroy                     …, RequireAuthentication, LoadAdminLayout  ObjectId, ObjectId
```

## Rails analogue and divergence

Rails: `resources :x do member { post :y } end` and
`resources :x do resources :z end`, with the helpers
`y_x_path(x)`, `x_z_path(x)` and `x_z_path(x, z)`. Routes nest inside a
block, and the helpers are generated by name.

Cumulus diverges in four places:

- **The parent is a value, not a block.** A route's path helpers are methods
  on its own value (ADR 0010 §5), so a member or nested route takes its
  parent as an argument (`of:`, `under:`), as `Resources` takes a `Namespace`
  as `in:`. It reads the parent's base path, `param` name and `P`, so
  nothing is retyped and the placeholder names cannot drift.
- **The parent's placeholder keeps its name.** Rails renames it
  (`/subscribers/:subscriber_id/…`). Vapor's trie keeps one name per
  placeholder position and the boot check refuses two
  (`conflictingParameterNames`). So a nested route reuses the parent's
  `:id`, and the child's own placeholder needs a different name, given as
  `param:`. Cumulus has no singularizer to derive `subscriber_labeling_id`
  (ADR 0027 decision 1). The names show only in `cumulus routes` and
  `req.parameters`; actions receive both values typed and positional.
- **The member action's segment is a string.** Swift cannot read a method's
  name from a function value (ADR 0010 §6), so `post: "send_newsletter"` is
  the literal path segment, as a `Get` pattern is. The `routeTable` row
  names the declaration site, as `Get` and `PostRoute` rows do, not
  `#send_newsletter`, which is not the Swift method's name.
- **Writes return `FormOutcome`.** As `create`/`update`/`destroy` do (ADR
  0027 decision 4), so a Turbo form gets its redirect and a 200 is a compile
  error. A write that must answer 200 stays a `PostRoute` under `.skip`.

## Decisions

1. **`Member<C, P>`: one custom member write.**
   `Member(of: parent, post: segment, action)`, where `parent` is a
   `Resources<_, P>` and `action` is `(C) -> (Request, P) async throws ->
   FormOutcome`. It serves `POST <parent base>/:<parent param>/<segment>`.
   `segment` may contain `/` (Prose's `post "memberships/comp"` under
   subscribers); each piece is literal. `Routes.x.path(value)` returns the
   path with `value` percent-encoded. `POST` only: Prose's other member verb,
   `patch :move` on navigation items (M4), is a fetch from Stimulus, not a
   form, and is not pulled now.
2. **`NestedResources<C, Q, P>`: `resources` under a member of a
   `Resources<_, Q>`.** `NestedResources(under: parent, param:, create:,
   destroy:)`. The base is `<parent base>/:<parent param>/<segment>`, the
   segment derived from `C` as `Resources` does. `create` is
   `(Request, Q) -> FormOutcome`; `destroy` is `(Request, Q, P) ->
   FormOutcome`. A browser form reaches `destroy` by POST with
   `_method=delete` (ADR 0027 decision 2) behind the same filters. Helpers:
   `path(_ parent: Q)` and `path(_ parent: Q, _ value: P)`. Only `create`
   and `destroy` exist now; `index`, `new`, `show`, `edit` and `update` are
   added, as labelled optional arguments, when a port pulls them (webhook
   deliveries and post versions are the known candidates). Adding them is
   source-compatible.
3. **`param:` is required, and must differ from the parent's.** A
   `NestedResources` with the same placeholder name twice would make
   `req.parameters` read one value for both; boot refuses it with
   `RouteError.duplicatePlaceholder(path:name:file:line:)`, and nothing is
   registered.
4. **Both check the form token** unless listed inside
   `Group(formToken: .skip)`, exactly like `Resources`' writes. They need
   `secrets.configure()` like every non-GET route. A param that does not
   parse is a 404 before the token check's result matters to the action, and
   before any filter runs (ADR 0010 §2); with two params, either failing is
   a 404.
5. **A member GET stays a `Get`.** `Get("admin/newsletters/:id/preview", …)`
   and `Get("admin/segments/:id/count", …)` already work, and the boot check
   catches a placeholder named unlike the parent's. `Member(get:)` would be
   a second spelling for the same route.
6. **Filters come from where the route is listed**, not from its parent. A
   `Member` or `NestedResources` is a separate `static let` listed in `body`
   (ADR 0010 §6); list it in the same group as its parent. Rails behaves the
   same: nesting in `routes.rb` adds no `before_action`.
7. **ADR 0037's `new` alias is not extended.** A member or nested route
   under a parent that declares `new` is unreachable for the member value
   `"new"`: `/admin/newsletters/new/send_newsletter` meets the literal
   `new`. Every parent in Prose that takes one of these routes is keyed by
   `ObjectId` or a slug that cannot be `new`, so no alias is registered.
8. **#309 waits for this** and ports `subscriber_labelings` as a nested
   resource, keeping Rails' URLs, rather than overloading
   `PATCH /admin/subscribers/:id` with `add_label_id`/`remove_label_id`.
   With labels stored on the subscriber (#309 decision 1), `destroy`'s
   second param is the label's id, not a labeling's.

## Rejected

- **`PATCH /admin/subscribers/:id` with add/remove fields for #309.** It
  works for #309 alone, but #310's `send_newsletter` and `schedule` still
  need member writes, and it bends `update` into two unrelated actions.
- **`Resources(…, members: [.post("send_newsletter", …)])`.** The extra
  routes would have no value to hang a path helper on, so links would be
  spelled with strings (`memberPath(id, "send_newsletter")`).
- **`adminNewsletters.member(post: …)`, a method on the parent.** It reads
  closer to Rails' block, but every other route value is constructed as a
  type (`Get`, `Resources`, `PostRoute`), with its context passed as an
  argument (`in:`). One shape for all of them.
- **`Resources(under: parent, …)`.** A type's initializer cannot return
  another type, and the nested actions take two values, so `Resources`'
  stored closures and path helpers do not fit.
- **Defaulting the child placeholder (`"nested_id"`, `"<segment>_id"`).**
  Without a singularizer the default is either wrong-looking
  (`subscriber_labelings_id`) or meaningless. More magic than it's worth.
- **Allowing `PostRoute` with a placeholder, outside `.skip`.** It would give
  up `FormOutcome`'s compile-time redirect guarantee that ADR 0044 kept.

## Consequences

- **CumulusCore:** new `Routing/Member.swift` and
  `Routing/NestedResources.swift`. `RouteHandler` gains a two-value member
  handler. `RouteError` gains `duplicatePlaceholder`. `RouteEntry.parameter`
  documents that a two-param row lists both type names, comma-separated, in
  path order. The `routeTable` format and `cumulus routes` are unchanged;
  the CLI and the generators do not change.
- **Tests:** `MemberRouteTests`, `NestedResourcesTests` (paths, typed args,
  404 on either unparseable param, form-token 422, `.skip`, `_method`
  delete, route-table rows, boot refusal). `PublicTypeNameTests` (ADR 0024,
  0048 decision 4) covers the two new names; neither is a Prose model.
- **#309** ports `subscriber_labelings` with `NestedResources`; **#310**
  ports `send_newsletter` and `schedule` with `Member`, and `preview` with
  `Get`.
- No dependency, no storage, no migration.
