---
name: cumulus-port-view-facts
description: Verified facts for planning any port issue that writes layouts/components (#123–#125, M2 admin views) — compiler probe recipe, `<style>` escaping gap, CSS braces, custom elements, Swift `Template` conformances for script/style components, route values need real actions (placeholder controllers), absolute-URL origin never decided, issue-body API spellings that are stale, port test-DB coupling
metadata:
  type: project
---

Verified 2026-10-28 while planning #123 (public layout). Re-probe the
compiler facts after any CumulusTemplates change.

**Compiler probe recipe (no test run needed):** `swift build --product
cumulus-template-compiler`, then
`"$(swift build --show-bin-path)/cumulus-template-compiler <in.html> <out.swift> <view-path>`
(e.g. `components/x.html`); `grep buffer\. out.swift` shows raw-vs-text
per interpolation; a refusal prints the diagnostic and exits 1.

**Template facts the ADRs don't spell out:**
- `{ expr }` inside `<style>` compiles (ADR 0008: verdict *plain*) and is
  HTML-escaped via `buffer.text` — but RAWTEXT is never entity-decoded, so
  `"Playfair Display"` renders `&quot;…&quot;`, invalid CSS, silently. Gap
  filed from the #123 plan (extends-0005 question: refuse like `<script>`,
  or CSS-escape). Until it lands, no port template may interpolate inside
  `<style>`.
- CSS braces inside a template must be `\{ \}` — an unescaped
  `:root { --x: { v }; }` is lexed as ONE interpolation.
- Lowercase hyphenated elements (`<turbo-frame id="posts_page_{ n }">`)
  are plain HTML; only a capitalised ASCII name opens a component.
  Inline `<svg>` with `stroke-width`/`<path d=…/>` passes through.
- Mixed quoted attributes (`title="{ name } RSS Feed"`) and nested braces
  in an expression (`{ t.map { "\($0) — \(n)" } ?? n }`) are legal.
- Components that must emit dynamic `<script>`/`<style>` content
  (JSON-LD, theme `<style>`s) are hand-written Swift `struct X: Template`
  in app code, invoked as `<X data={ … } />` — codegen emits
  `X(data: …).render(into: &buffer, context: context)`, so any type with
  that shape works; trust is one `SafeHTML(trusted:)` with a proof
  comment (JSON `<>&` → `<…`, CSS values allow-listed). ADR 0009
  explicitly left `JSONLD` to #123 on these terms.

**Routing/port shape facts:**
- A path helper is a method on a route value (ADR 0010 §7), and a route
  value needs a real action reference — a layout that links
  `Routes.posts`/`Routes.page` before #124/#125 exist needs placeholder
  controllers (`throw Abort(.notFound) // TODO(#n)`), fenced by a
  `placeholderRoutesAre404` test. `Routes.posts.path()` asserts in debug
  that `index:` was declared.
- Absolute URLs: ADR 0010 §7 deferred the origin to #118; ADR 0012 then
  sketched `site.baseURL` / `Current.site.blockCrawlers` that no model or
  API has. Decided app-side in #123: `Current.baseURL = RequestLocal<String>`
  set by the filter from `X-Forwarded-Proto` + `Host` (Rails
  `request.base_url`). Not framework API; no ADR.
- Issue bodies for #123–#126 carry pre-implementation spellings: write
  `Current.site.value.name` (not `.site.name`), `context.assetPath`
  (not `context.asset`), `Routes.page.path(slug)` (not `Paths.page(slug:)`),
  `SiteSetting.ThemeMode` raw values `light/dark/visitorChoice`.
- Prose's `shared/_*.html.erb` are all admin form controls (M3); the five
  public Stimulus controllers are theme_toggle, infinite_scroll, toc,
  code_highlight (imports the `highlight.js` CDN pin), x_post_widget.
  `test/helpers/` has no `site_helper` test — pinned strings are derived
  by reading the Ruby.

**Port test-database coupling:** `prose_swift_test` has no delete API;
`ScopeTests.siteSettingSingleThrowsWhenEmpty` (#121) depends on
*absence* of `site_settings`, while any HTTP test through
`Group(before: LoadSiteContext())` must seed one. The importer's
`ImportTestDatabase.withApp` (`connect(to:)` a renamed database +
`ImportDatabase.drop`) is the isolation pattern; #123 moves the absence
test onto it. `SiteSetting.single` is `first(on:)` in natural order —
the first-ever seeded document wins on a machine, so HTTP tests read it
back rather than pin a name.

**Why:** #123's planning re-derived all of this from probes and three
repos; #124/#125 render through the same layout and hit the same
constraints.

**How to apply:** cite for every `area:port` view issue and any M2 admin
layout; re-probe the `<style>` fact once its gap closes. Related:
[[cumulus-port-repo-facts]], [[prose-rails-render-facts]],
[[cumulus-routes-dsl-facts]], [[cumulus-codegen-contract]].
