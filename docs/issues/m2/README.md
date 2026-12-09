# M2 expansion — ledger

Produced by `/expand-milestone M2 draft` on 2026-12-01, after epic #18
(M1) closed. Filed 2026-12-01 as #199–#219 (`/expand-milestone 2 file`). This file is not an issue draft. Files in this directory
with a YAML `title:` header are drafts; this file is the ledger that
`file` mode updates.

## How the seeds were reconciled with the code and with Prose

Epic #19's coarse checklist was compared against two surveys:
- **What `Sources/` has:** read-only ODM plus `insert`, a GET-only
  route DSL, a `RenderContext` with assets only, and a complete
  `db prepare`.
- **What `prose-rails`'s admin does:** `config/routes.rb` `namespace
  :admin`, `admin/{sessions,setup,posts}_controller.rb`,
  `concerns/{authentication,admin/editor_resource,sluggable,publishable}.rb`,
  `admin/posts/_form.html.erb`, `layouts/admin.html.erb`.

| Seed on #19 | What the survey found | Draft |
|---|---|---|
| `cumulus g auth` | Prose's auth is a signed `session_token` cookie plus a DB `Session` row: 14-day expiry, setup-when-no-users, `notice`/`alert` flash. It has no rate limiting, no password reset, and passkeys are optional. | 04 design; 11 primitives; 14 generator; 18 port |
| Secure cookie session store; token generation | Nothing exists. ADR 0010 §5 left "sessions middleware" open. | 04, 11 |
| `Draft`/strong params | Nothing exists. ADR 0006 deferred render-vs-redirect to "M2's form flows". This is where #168 gets its answer. | 02, 10 |
| KeyPath form builder | The epic itself flags "more magic than it's worth". `RenderContext` fences `csrfTokenField`. #166 (templates can't name `Date`/`ObjectID`) blocks date and id fields. | 03 has an explicit verdict exit; 12 is CSRF, split out because it is security; 13 |
| Validations, Callbacks | ADR 0013 has no section on either. §7 and §11 hand timestamps and the dirty-tracking choice to M2. | 01 design; 05, 06, 07 |
| Dirty-tracked partial updates | The pull is weak: one admin, no concurrent counters in M2. | 08, with a "close as full replace" exit |
| Flash | Same lifetime as Rails; only `notice` and `alert`. | 11 |
| `cumulus g model\|controller\|scaffold` | Nothing in M2 *requires* it; the acceptance line could be met by hand-porting one controller. Kept in M2 by decision (2026-12-01): the port generates its admin posts screens with it. | 15; 20 starts from its output |
| Index migrations in anger | `db prepare` is complete (conflicts are reported; `--force` drops). The real question is the first deployed upgrade, plus session expiry (a TTL index?). | 16 (risk) |

The survey turned up things the epic didn't list:
- **Write routes and method override.** The DSL hardcodes GET; ADR
  0010 already designs `Namespace` plus `Resources(in:)`. Draft 09.
- **Publishing doesn't make a post live in Prose.** The admin form
  submits a blank `published_at`, and `Post.live` requires one. The
  port sets it on publish. Draft 20, decision 2. File it upstream in
  prose-rails too.
- **Prose's editor never submits a form.** It autosaves JSON. M2 ports
  the HTML redirect/422 branch and fences autosave. Draft 20, decision 1.
- **Admin-authored HTML crosses the XSS boundary before #16 (M5).**
  Draft 17 (risk) was to decide whether to trust it, pull #16 forward, or
  store a non-HTML source. #215 chose to pull #16 forward.
- **TOC, `bodyPlain` and reading time must now be computed on save**,
  with no HTML parser in the graph. Draft 20, decision 5, with a
  `kind:gap` exit.

Fenced out of M2 on purpose:
- **M3:** autosave, mailing lists, notification mail, webhooks,
  ActivityPub, the `scheduled` status (with its job).
- **M4:** versions, preview, comments, the tags picker, the categories
  CRUD.
- **M5:** passkeys, API tokens, visibility, the featured image, AI,
  dashboard analytics, `require_admin` sections.

Standing risks pulled in because this is their milestone: none listed
in PLAN.md was M2's. #16 (sanitizer) was M5; #215 moved it into M2.

Already filed, so skipped as drafts (no duplicates):
- **#168:** `Root`/`Get` refuse `any AsyncResponseEncodable`.
  `needs-adr`; answered by draft 02 and closed or restated by draft 10.
- **#166:** templates can't name Foundation/CumulusData types.
  `needs-adr`; draft 03 decides whether M2 pulls it.

Both are listed in the progress checklist below.

## Drafts

| File | Title (short) | complexity | area | kind | needs-adr | depends on |
|---|---|---|---|---|---|---|
| #199 (01) | Design: save/update/delete, validations, callbacks, partial updates | high | odm | api-design | **yes** | — |
| #200 (02) | Design: CRUD routes, method override, Draft decoding, redirect/422 | high | core | api-design | **yes** | — |
| #201 (03) | Design: KeyPath form builder, errors, CSRF field — or plain HTML | high | view, templates | api-design | **yes** | 01, 02 |
| #202 (04) | Design: sessions, flash, auth primitives vs `g auth` | high | core, cli | api-design | **yes** | 01, 02 |
| #203 (05) | save/update/delete + timestamps | high | odm | feature | no (ADR 0026) | 01 |
| #204 (06) | Validations, field errors, uniqueness | high | odm | feature | no (ADR 0026) | 01, 05 |
| #205 (07) | BeforeValidation/BeforeSave/BeforeCreate/AfterCreate | high | odm | feature | no (ADR 0026) | 01, 05, 06 |
| #206 (08) | `$set` changed paths — or close as full replace | high | odm | feature | no (ADR 0026) | 01, 05 |
| #207 (09) | CRUD verbs, Namespace, method override | high | core | feature | no (ADR 0027) | 02 |
| #208 (10) | `req.form(Draft)`, 303/422 outcomes, filter redirect | high | core | feature | no (ADR 0027) | 02, 09 |
| #209 (11) | Signed cookies, SecureToken, flash in RenderContext | high | core, view | feature | no (ADR 0029) | 04, 10 |
| #210 (12) | CSRF token, meta tags, verification | high | core, view | feature | no (ADR 0029, 0032) | 03, 04, 11 |
| #211 (13) | `datetimeLocal`, `RenderedForm`, form round-trip tests | high | core, cli | feature | no (ADR 0028) | 03, 06, 10, 12 |
| #212 (14) | `cumulus g auth` | high | cli, core | feature | no (ADR 0029) | 04–07, 09–13 |
| #213 (15) | `cumulus g model\|controller\|scaffold` | high | cli | feature | yes | 05, 06, 09, 10, 13 |
| #214 (16) | Risk: first deployed index upgrade; session TTL | medium | odm, cli | risk | | 14 |
| #215 (17) | Risk: admin HTML before #16 | high | view | risk | | — |
| #16 | Risk: HTML sanitizer (moved from M5 by #215) | high | view | risk | **yes** | — |
| #216 (18) | Port: setup, sign in/out, User/Session | high | port | feature | | 14 |
| #217 (19) | Port: admin layout, flash, dashboard stub | medium | port | feature | | 11, 12, 18 |
| #218 (20) | Port: admin posts CRUD; publish goes live | high | port | feature | | 05–07, 09, 10, 13, 15, 17, 19, #16 |
| #219 (21) | M2 demo, production-shaped | medium | port | chore | | 16, 18–20 |

**Counts:** 18 high and 3 medium. Every implementation draft waits on
one of four design ADRs, so `/design-api` runs four times before any M2
code. #16, added later, is not in these counts and needs its own ADR.

## Progress — suggested order of work

- [x] #199 — Design: the ODM write surface — save/update/delete, validations, callbacks, partial updates — `/design-api`
- [x] #200 — Design: form requests and responses — write routes, method override, Draft decoding, redirect/422 outcomes — `/design-api` (answers #168)
- [x] #215 — Risk: storing admin-authored post HTML before the sanitizer (#16) exists — decided 2026-12-03: option (b), #16 moves into M2
- [x] #16 — Risk: no Swift HTML sanitizer for rich text — `/design-api`; must be done before #218 (moved from M5 by #215)
- [x] #236 — Risk: run the sanitizer's export round-trip against a real Prose export (closed as not planned 2026-12-04: Prose never ran in production, so no export exists; the editor-output check moved to #218)
- [x] #201 — Design: the form builder — KeyPath-typed fields, error rendering, CSRF field (or the verdict that plain HTML wins) — `/design-api` (decides #166 for M2)
- [x] #202 — Design: sessions, flash and auth primitives — what the framework owns vs what `cumulus g auth` generates — `/design-api`
- [ ] #166 — Gap: templates can't name Foundation/CumulusData types (not pulled into M2: ADR 0028 decision 5; carried to M3, 2026-12-08)
- [x] #203 — ODM: save, update and delete with timestamp maintenance
- [x] #204 — ODM: declarative validations with field-keyed errors and uniqueness against the live database
- [x] #205 — ODM: lifecycle callbacks (BeforeValidation, BeforeSave, BeforeCreate, AfterCreate)
- [x] #206 — ODM: partial updates — `$set` only the changed paths (or the ADR's recorded verdict against it) (closed by ADR 0026 decision 7)
- [x] #207 — Routes: CRUD verbs on Resources, Namespace + Resources(in:), method override
- [x] #208 — Controllers: decode forms into Draft structs; render-or-redirect outcomes with 303/422
- [x] #168 — Gap: Root/Get refuse `any AsyncResponseEncodable` (closed by #208, or restated)
- [x] #209 — Core: signed cookie sessions, secure tokens and flash through the render context
- [x] #210 — Core: CSRF protection — `form_token` cookie, `context.csrfTokenField`, verification on non-GET
- [x] #211 — View: datetime-local helper and form round-trip tests (ADR 0028)
  - [x] ADR 0032 follow-up: round-trip tests use `TestBrowser`; no second token reader
  - [x] #242 — Testing: `TestBrowser.decodeReferences` misses a reference followed by a combining mark (found in #211 review)
- [x] #212 — CLI: `cumulus g auth` — User, Session, sessions controller, auth filters, setup-when-empty
  - [x] ADR 0032 follow-up: `cumulus new` layout emits `context.csrfMetaTags`; generated tests use `TestBrowser`
- [x] #213 — CLI: `cumulus g model|controller|scaffold`
  - [x] ADR 0032 follow-up: `cumulus routes` shows form-token opt-outs
  - [x] #249 — Gap: `cumulus new`'s Note.swift declares `Author`, so `g scaffold Author` writes a duplicate type (found in PR #248 review)
  - [x] #253 — Gap: `g scaffold --skip` writes `{ post.bodyHTML }` in a `<textarea>`, which compiles and renders raw when the model's field is `SafeHTML` (found in #218)
  - [x] #274 — Gap: `SafeHTML` interpolated in a `<textarea>`, `<title>` or attribute value is written raw (found in #253; ADR 0038)
- [x] #216 — Port: admin authentication — User, Session, setup, sign in/out (via `cumulus g auth`)
  - [x] #245 — Gap: `cumulus g auth` refuses in an app that already has app/models/Current.swift (found in #216)
  - [x] #246 — CLI: `g auth` follow-ups from the #216 port — error order, seed path, SECRET_KEY_BASE, tokenless sign-in test
    - [x] #268 — Gap: `g scaffold` prints secrets.configure() but not the SECRET_KEY_BASE step (found planning #246)
- [x] #217 — Port: admin layout, flash and dashboard stub
- [x] #214 — Risk: index migrations in anger — new and changed indexes against a deployed M1 database (probe and transcript: `docs/demos/m2/index-migrations/`)
  - Session expiry decided 2026-12-07: lazy deletion only, as Prose does — no TTL index, no `Index` change in M2 (recorded on #212)
  - [x] #257 — Gap: a failed db prepare at container start is silent to docker compose up -d, and the generated README says nothing about it (found in #214)
  - [x] #275 — Gap: the generated app service has no healthcheck, so docker compose up -d --wait can pass a prepare that fails late (found in #272)
    - [x] #283 — Port: add the app healthcheck to prose-swift's compose file and image (found in #275)
  - [x] #258 — Gap: db prepare --force drops before it creates; a refused rebuild leaves the collection with no index (found in #214)
  - [x] #269 — Gap: db prepare --force cannot resolve two live indexes whose names are swapped (found in #265 review)
- [x] #218 — Port: admin posts — index, new/create, edit/update, destroy; publishing makes a post live
  - [x] ADR 0032 follow-up: tests use `TestBrowser`
  - [x] From #217: sidebar "All Posts" link and the dashboard's edit links
  - [x] #260 — Gap: a Resources member whose param value is "new" is unreachable (found in #218 review)
- [x] #219 — M2 demo: write and publish a post through the Swift admin, production-shaped — run the milestone demo (transcript: `docs/demos/m2/`)
  - [x] #261 — Gap: a fresh clone of prose-swift fails `swift test` until Tailwind has built `app/assets/builds/tailwind.css`; plus a `#require` warning in the same test file (found in #219) — fixed in nwwatson/prose-swift#15
  - [x] #262 — Gap: an unpublished or unknown public URL answers 404 with `application/json`, not an HTML page (found in #219) — ADR 0039: `app.cumulus.errorPages(in:)` serves `public/<status>.html`
    - [x] prose-swift: add the `errorPages(in:)` line to `configure.swift` once it builds against a cumulus with ADR 0039 — nwwatson/prose-swift#17, with Prose's public/400, 404, 422 and 500 pages
- [x] Tick epic #19 and close it (closed 2026-12-08; #166 carried open on purpose)
- [x] Expand M3 (`/expand-milestone 3`) — filed 2026-12-09 as #289–#314; ledger: `docs/issues/m3/README.md`
