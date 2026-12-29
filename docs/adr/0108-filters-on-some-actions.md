# 0108 — `Resources.before(_:except:)`: a filter on some of a resource's actions

**Status:** accepted · 2026-12-26 (owner) · amends 0010 §7

Issue #658. It serves M6: the Getting Started blog lets anyone read posts
and only signed-in users write them.

## The need

Rails says it in the controller:

```ruby
before_action :require_authentication, except: %i[index show]
```

In Cumulus a filter covers a whole `Group`, so the blog needed two
`Resources` for one controller, one public and one inside the signed-in
group. Every link then had to pick the right one. In the dry run
`Routes.posts.newPath()`, on the public value, compiled, and the first visit
stopped the server at an `assert`. In a release build the assert is gone and
the link is a 404.

## The app developer's code

```swift
// app/config/routes.swift
static let posts = Resources(
    index: PostsController.index, new: PostsController.new,
    create: PostsController.create, show: PostsController.show,
    edit: PostsController.edit, update: PostsController.update,
    destroy: PostsController.destroy
).before(RequireAuthentication(), except: .index, .show)

static var body: RouteList {
    Group(before: StartFormToken()) { posts }
}
```

`Routes.posts` now has every path: `path()`, `path(id)`, `newPath()` and
`editPath(id)`. For a filter on a few actions, name them:
`.before(RequireAdmin(), only: .destroy)`.

## Decision

1. **`before(_:except:)` and `before(_:only:)` on `Resources`.** Each
   returns a copy, as `acceptingUploads(upTo:)` does. The filters run after
   the groups' filters, in the order written; a second call adds to the
   first.
2. **Actions are an enum**, `ResourceAction`, so a misspelt action does not
   compile. Rails takes symbols and only since 7.1 raises on an unknown one.
3. **One of `except:` or `only:` is required.** A filter on every action is
   `Group(before:)`, which already says it.
4. **A hidden route has its action's filters.** A form's `_method` POST runs
   the filters of `update` or `destroy`, and `GET /posts/new/edit` (ADR 0037)
   those of `edit`. `cumulus routes` lists each row's own filters.
5. **A path nobody serves is logged, not asserted.** `path()`, `newPath()`
   and `editPath(_:)` on `Resources`, and the same helpers on `Resource`,
   `NestedResources` and `NestedResource`, log an error naming the
   controller and the declaration's file and line, in every build. They
   return the path as before, so the link 404s and the page still renders.
   This replaces the debug assertion of ADR 0010 §7: one bad link must not
   end a process that serves other requests.

## Where Swift makes it different

The filter stays in the routes file and not in the controller, as ADR 0010
§4 decided: a controller is a plain struct with no class body to run
`before_action` in. The action names are checked by the compiler.

## Rejected

- **Phantom types for the declared actions**, so `newPath()` would not
  compile without `new`: seven roles make it combinatorial (ADR 0010 §7).
- **Checking links at boot.** Templates call the helpers while rendering, so
  there is nothing to check before a request.
- **The same on `Resource`, `NestedResources` and `NestedResource`.** Nothing
  has asked for it. Those are listed in the group they need.
  *(Amended by ADR 0116: `Resource` has both, for the sign-in limit.)*
