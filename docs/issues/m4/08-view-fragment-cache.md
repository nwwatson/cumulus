---
title: "View: fragment caching of a rendered template region, with the form-token rule enforced (per the ADR from draft 02)"
labels: [complexity:high, area:view, area:templates, kind:feature]
depends_on: [02-design-cache-store-and-fragment-caching, 07-cache-store]
---
## Milestone & why now
M4. Prose fragment-caches the post card (`posts/_post.html.erb:2-3`).
This implements the fragment half of draft 02's ADR. **It is
conditional.** If that ADR's measurement gives the verdict "not built",
close this issue as not planned, linking the ADR, and close draft 15
with it.

If the ADR chooses a template directive, this is template compiler work.
It goes through `/golden`, which is why it is labelled `area:templates`
and sized high.

## App-developer API
As accepted in draft 02's ADR. One candidate:
```html
@template(post: Post, showExcerpt: Bool)
@cache(post.cacheKey, showExcerpt)
  <article class="post-card">…</article>
@end
```

## Rails analogue / deliberate divergence
`<% cache [post, …] do %> … <% end %>`. The divergence is that keys are
typed, and a region that renders a form token is refused, as ADR 0041
decision 3 requires.

## Acceptance Criteria
- [ ] A cached region renders once per key. The second render with the
      same key does not evaluate the region's expressions (proved with a
      counter prop). Test `cachedRegionRendersOncePerKey`.
- [ ] Changing any key component, including the model's `updatedAt`
      version, re-renders the region. Test `keyVersionInvalidates`.
- [ ] A cached region containing `context.csrfTokenField` or
      `context.csrfMetaTags` is refused at the point the ADR chose
      (compile diagnostic naming the template line, or a render-time
      failure). Golden or unit test `tokenInsideCacheIsRefused`.
- [ ] A cached region never serves one visitor's token to another. An
      integration test renders the same cached page for two `TestBrowser`
      sessions and asserts that each page's token field is its own.
- [ ] If it is a directive: golden files cover nesting, a component
      inside the region, and an unterminated `@cache` diagnostic.
      ADR 0002 is amended.

## Tests
Golden (if it is a directive), unit and integration.

## Out of scope
- Collection caching (`render partial:, cached: true`).
- Touch propagation from children to parents.
