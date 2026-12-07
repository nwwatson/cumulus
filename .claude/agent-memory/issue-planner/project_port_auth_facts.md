---
name: cumulus-port-auth-facts
description: Facts probed or read while planning #216 (port admin auth via `cumulus g auth`) — the scratch-copy recipe for trying a generator against prose-swift, that g auth refuses on prose-swift's existing Current.swift but otherwise builds and passes there, which prose-swift pins break when models are added, firstOrInsert's sync make vs async setPassword, TestBrowser passing the token by header, and Rails auth behaviours issue bodies get wrong
metadata:
  type: project
---

Planned 2026-12-07 (cumulus 1c5647b, prose-swift 6945fce). Re-check before citing.

**Probe recipe (worked, 83 s build with a warm cumulus `.build`):** `rsync -a --exclude .build
--exclude .git prose-swift/ <scratch>/prose-swift/`, `sed` the manifest's `path: "../cumulus"` to the
worktree's absolute path, run the worktree's `.build/out/Products/Debug/cumulus g …` on it, apply the
printed steps, `swift build --build-tests`, then `swift test --skip-build`. The port's suites use
their own named databases on the test server whatever `CUMULUS_TEST_MONGO_URL` names, so a probe run
writes the real `prose_swift_*_test` databases (they are dropped per test anyway). This answers
"does the generator's output survive the real app" before a port plan is written.

**Probed results for `g auth` in prose-swift:**
- It refuses: `these files already exist … app/models/Current.swift` (prose-swift's M1 `Current`).
  `--force` would overwrite it. Any app that follows the conventions skill's `enum Current` hits this.
- With that file moved aside and the two enums merged by hand, the generated code builds and both
  generated suites pass unchanged; `swift format lint --strict` accepts the files.
- Adding models to `app.cumulus.models` breaks two prose-swift pins: `SeedsTests.seededLine` (the
  `seeded:` line lists every registered model, in order) and `ImportIntegrationTests.swift:184`
  (models == `ProseImporter.models`). `bin/demo-m1`'s `EXPECTED` and the README quote the same line.
- `PagesControllerTests` needs `app/assets/builds/tailwind.css`, which is git-ignored; it fails in a
  fresh copy for reasons unrelated to any port.

**Read:**
- `Query.firstOrInsert(on:_ make: () throws -> M)` is synchronous and writes with `insert` (no hooks,
  no validations). The generated `User.setPassword` is async and its doc says seeds use it with
  `create`. Seeding a user through ADR 0025 means `passwordDigest: try app.password.hash(…)` (Vapor's
  sync `PasswordHasher.hash(String)`) inside `make`, with `password` nil.
- `TestBrowser.headers` adds `X-CSRF-Token` once a page was absorbed, so the generated request tests
  pass the form-token check by **header**. A "tokenless POST is refused" test must send cookies only;
  a "the field is enough" test reads the field with `RenderedForm` and omits the header.
- The generated suites do not gate on MongoDB (generated-app convention, #212); prose-swift suites do.
- The app template has no `SECRET_KEY_BASE` anywhere (compose, `.env.example`, README): an app with
  write routes refuses to boot in production until compose passes it. Any port PR that adds the
  first write route must touch `compose.yaml` and `bin/demo-m1`.
- prose-swift's `SiteSetting.single` throws on an empty database; Rails' `SiteSetting.current` is
  `first_or_create!(site_name: "Prose", site_description: "A thoughtfully crafted publication")`.
  Admin pages on a fresh deployment need the creating form.
- The port's seed set (#127) has identities `ada`, `grace`, `linus` (authors) and `quinn`, not Rails'
  Alice Thornton and Ben Carroway.

**Rails auth behaviour that issue text got wrong (plan the source, flag it):**
- Sign-out is `button_to … method: :delete` (`_admin_sidebar_content.html.erb:81`): a POST form with
  `_method=delete`, not `data-turbo-method`. Turbo 8.0.23 has no `_method` handling; a
  `data-turbo-method` link becomes a real DELETE fetch with `X-CSRF-Token`.
- `default_identity_name` is `@pending_display_name || email.split("@").first`; `""` is truthy in
  Ruby, so a submitted blank display name is not replaced (and `users.identity_id` is NOT NULL).
  Read, not run.
- `Authentication` is included in `ApplicationController`, so `resume_session` runs on every request,
  public ones too; `Current.identity` is the signed-in reader, not the staff user.
- Rails error order follows declaration order: `IdentityBacked` (email) → `has_secure_password`
  (blank, too long, confirmation) → Prose's complexity validator.

**Process (worked):** for a "start from the generator" port, plan a baseline commit of the
unmodified output, a divergence table with a class per row (port-only / generator gap / generator
nit), and the rule that a hunk matching no row stops the work. The main cumulus checkout lagged
`origin/master` by 17 commits; "fast-forward it" is step 2 of the plan, not an assumption.

**Why:** the caller asked for concrete gaps rather than hypothetical ones; only running the generator
against the real app showed the `Current.swift` refusal and that nothing else blocked.

**How to apply:** cite for #217/#218 (they build on these files and the same test database
pattern), #213's scaffold port, and any later generator run against prose-swift. Related:
[[cumulus-auth-generator-facts]], [[cumulus-port-repo-facts]], [[cumulus-port-page-facts]],
[[cumulus-csrf-and-turbo-facts]], [[cumulus-form-test-helper-facts]].

**Added 2026-12-07 after the #216 review (what the plan missed; check these in the next port plan):**
- **`App import` refuses when any of its six collections is non-empty** (`ProseImporter.swift:37-39`,
  `site_settings` included). Any filter that sits **outside** `RequireAuthentication` and writes is
  reachable by a crawler and can block the import. "Rails does the same" is no answer: Rails has no
  importer. Rule used: a filter on the outer admin group writes only once a user exists, else uses an
  unsaved default. Assert through `ProseImporter.counts(on:)`.
- **Seeds run in production for the demo** (`db seed --allow-production`), so anything new in
  `seeds(_:_:)` lands in a production-environment database. Credentials are seeded only when
  `app.environment` is development or testing (app code; ADR 0025 hands seeds the `Application`), and
  the `seeded:` line then differs per environment (`bin/demo-m1` pins the production one).
- **A compensating delete needs a pin**: plan the seam (the second write as a closure parameter with
  a real default) with the code, and say what is logged when the compensation itself fails.
- prose-swift has a pre-existing intermittent failure: `TaxonomyControllerTests.swift:94`
  (`HTTP.base` is computed twice across a second boundary). Gate statements must name it.
