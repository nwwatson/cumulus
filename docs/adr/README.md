# Architecture Decision Records

Decisions that shape Cumulus. One file per decision, numbered, never edited
after acceptance — superseding decisions get new records. `/design-api`
sessions append here before implementation begins.

## Index

- [0001 — Own ODM on MongoKitten; no Fluent](0001-own-odm-on-mongokitten.md)
- [0002 — HTML-first templates compiled to Swift](0002-html-first-compiled-templates.md)
- [0003 — Jobs and cache on MongoDB; Hotwire adopted wholesale](0003-mongo-backed-jobs-cache-no-redis.md)
- [0004 — Slot syntax: `children: Slot` declared, `@children` rendered](0004-slot-syntax-for-layouts-and-components.md)
- [0005 — Where `{ expr }` is refused](0005-where-interpolation-is-refused.md)
- [0006 — `Controller` and the render bridge: `render(_:)` returns `Rendered<Page>`](0006-controller-and-render-bridge.md)
- [0007 — Type names from view paths](0007-type-names-from-view-paths.md)
- [0008 — Where `@children` is refused, and the header names generated templates reserve](0008-where-children-is-refused-and-reserved-prop-names.md)
- [0009 — Named slots: `name: Slot?` declared, `@slot(name)` rendered, `@fill(name) { … }` filled](0009-named-slots.md)
- [0010 — The routes builder: route values that are also their path helpers](0010-routes-builder.md)
- [0011 — Assets: digested paths through `RenderContext`, a Swift importmap, vendored Hotwire, Tailwind release build](0011-assets-importmap-and-render-context-paths.md)
- [0012 — XML and plain-text templates: the file extension picks the content type](0012-xml-and-text-templates.md)
- [0013 — The ODM surface: `@Model` macro, KeyPath queries, scopes as values, plain-id relations](0013-odm-surface.md)
- [0014 — `@slot(name)` reads the name in scope, not `self.name`](0014-slot-emission-reads-the-shadowing-local.md)
- [0015 — The MongoKitten boundary: audited inventory and the state of the fallback](0015-driver-boundary-inventory-and-fallback.md)
- [0016 — Text search: a text form of `Index`, and `Query.text(_:)` as a date-ordered filter](0016-text-search.md)
- [0017 — swift-syntax stays at 602.0.0: the plugin's "Internal Error … Corrupted JSON" line is known, harmless noise](0017-swift-syntax-602-termination-noise.md)
- [0018 — `App assets build` runs without a database: `connect()` skips for the `assets` command](0018-assets-build-runs-without-a-database.md)
- [0019 — `GET /up` pings the database: `Database.ping()` and an app-owned `HealthController`](0019-health-check-pings-the-database.md)
- [0020 — The generated file is named for the type it declares](0020-generated-file-named-for-its-type.md)
- [0021 — `{ expr }` inside `<style>` takes `SafeCSS`, not HTML escaping](0021-interpolation-inside-style-is-safecss.md)
- [0021 — An optional `@Embedded` property is not a compile-time error; paths through it trap at runtime](0021-optional-embedded-is-enforced-at-runtime.md)
- [0022 — `XMLBuffer.text` replaces characters XML forbids with U+FFFD](0022-xml-buffer-replaces-forbidden-characters.md)
- [0023 — `Condition<M>` and `SortDirection`: query type names that do not collide with Foundation](0023-query-type-names-avoid-foundation.md)
- [0024 — Public type names audited against Foundation and Vapor; the MongoKitten clashes are accepted](0024-public-type-names-audited.md)
- [0025 — Seeds: a compiled `app.cumulus.seeds` function, `Query.firstOrInsert`, and `db seed` that refuses production](0025-seeds.md)
- [0026 — ODM writes: `create`/`save`/`delete`, array-literal validations, protocol hooks, full replace](0026-odm-writes.md)
- [0027 — Forms: CRUD routes, router-level `_method`, `req.form`, `FormOutcome`](0027-form-requests-and-responses.md)
- [0028 — Forms are plain HTML, with CSRF values from `RenderContext`](0028-forms-are-plain-html.md)
- [0029 — Sessions, flash and auth: small framework tools, generated app code](0029-sessions-flash-auth.md)
- [0030 — `ValidationRule`: the rule type's name, and the validation details ADR 0026 left open](0030-validation-rule-names-and-semantics.md)
- [0031 — The HTML sanitizer: our own allowlist, canonical output, in CumulusView](0031-html-sanitizer.md)
- [0032 — Form tokens: the test browser, the failure page and the opt-out type](0032-form-token-test-browser-and-failure-page.md)
- [0033 — Generators: `cumulus g model|controller|scaffold`, and form-token opt-outs in `cumulus routes`](0033-generators-model-controller-scaffold.md)
- [0034 — Generators: controller file names, sparse unique indexes, refused model names](0034-generator-file-names-and-sparse-unique-indexes.md)
- [0036 — Scaffold form controls state their type: `as String` on `string` and `text` controls](0036-scaffold-form-controls-state-their-type.md)
