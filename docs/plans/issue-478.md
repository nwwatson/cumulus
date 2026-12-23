# Issue #478: Port: parity inventory — every Prose route, job, mailer, screen and setting, with its prose-swift counterpart

Milestone M5, track F. Planned and built 2026-12-22, against prose-swift
`c84d34a` and cumulus `fc613126`.

## Understanding

A checked-in table in prose-swift accounts for every Prose feature, and a
test keeps the table complete. The issue stays open until #255 (Lexxy) and
#461 (memberships admin and revenue) merge: their rows are "in progress".

## Decisions

1. **The baseline is Prose `c79a4fc` (2026-11-26), not the `c176ff7`
   (2026-09-18) checkout the port was made from.** Prose moved on after the
   port began, and the newer app is the one to turn off. What changed in
   between was its own section of `docs/parity.md`, because no M5 issue
   covered it; decision 7 closed it.
2. **The script runs `bin/rails routes`** in a clone, never in the shared
   `prose-rails`. PATCH and PUT to one action are one line; Rails' and
   Turbo's own routes are left out, except the health check.
3. **The check is a test, `ParityTests`,** so `bin/check` runs it. It
   compares the table with the generated list and with the app's own route
   table. An "in progress" route that starts to exist fails it too, so #461
   has to update its rows.
4. **Four statuses:** ported, different, dropped (M5 decision 1 or 3, with
   its date) and in progress (#255 or #461).
5. **What a list cannot show is written by hand** in a last table: the
   decision 3 drops, SSE for Action Cable, uploads, MCP tools, rake tasks.
6. **The smoke run is a script, `script/parity-smoke`,** run against the
   production image, so #479 can repeat it. It reads its routes from
   `docs/parity.md`.
7. **The gaps it found are fixed in M5** (owner, 2026-12-23: "Fix them now in
   M5"). They are #634 to #640, all app code in nwwatson/prose-swift#94; none
   needed the framework. `docs/parity.md` there lists each with the Prose
   commit it follows, and the small differences that stay.

## Non-goals

- No fix for a gap without the owner's word. Gaps go to the owner, then to
  issues (decision 7).
- No crawl of a Rails app and no HTML comparison (out of scope in #478).
