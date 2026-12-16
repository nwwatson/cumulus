---
title: "Port: a parity inventory — every Prose route, job, mailer and screen mapped to prose-swift or a recorded drop"
labels: [complexity:medium, area:port, kind:chore]
depends_on: [51-port-production-deploy]
---
## Milestone & why now
M5, track F. PRD §5 asked for "a parity check against the Rails site
before cutover". Prose never ran in production (owner, 2026-12-15), so
there is no live Rails site and no real data to crawl. There are also no
inbound links, feed subscribers or federated followers whose URLs must be
kept.

What "Rails Prose can be turned off" still needs is a **feature** check:
nothing Prose does is silently missing from prose-swift. Each drop must
be deliberate (owner decision 1) and written down. The M5 ledger's survey
counts the remaining surface by area. This issue turns it into a
checked-in inventory that the demo (53) grades against.

Sources:
- the route table, from `bin/rails routes` in prose-rails;
- the recurring jobs, from `config/recurring.yml`;
- jobs, mailers and mailer views, from `app/jobs`, `app/mailers` and
  `app/views/*_mailer`;
- admin screens, from `app/controllers/admin` and the admin sidebar
  (`layouts/_admin_sidebar_content.html.erb`);
- Stimulus controllers, from `app/javascript/controllers`;
- settings, from the `site_settings` columns in `db/structure.sql`.

prose-swift's `./App routes` prints its route table.

## App-developer API
```sh
# prose-swift: script/parity-inventory, regenerates the "what" half of the table
script/parity-inventory ../prose-rails > docs/parity.generated.txt
```
The checked-in result is `docs/parity.md` in prose-swift. Each row has:
- **kind:** route, job, recurring, mailer, screen, Stimulus or setting;
- **the Rails name:** e.g. `PATCH /admin/navigation/:id/move`;
- **the Swift counterpart:** a route, type or file;
- **status:** ported, dropped (decision 1, with the ledger's date) or
  intentionally different (with the reason, e.g. a defect fixed per
  decision 2).

## Rails analogue / deliberate divergence
None. It is a migration checklist and lives in the app repo.

## Acceptance Criteria
- [ ] `script/parity-inventory` reads `bin/rails routes` output (or
      `config/routes.rb` if running Rails is impractical, which is
      stated), `config/recurring.yml`, and the job, mailer and Stimulus
      directories. It writes one line per item, so a re-run shows a diff
      when Prose changes.
- [ ] `docs/parity.md` covers every generated item, and no row has an
      empty status. A test (or the script with `--check`) fails when an
      item from the generated list is missing from the table.
- [ ] Every "ported" route row is backed: the Swift route exists in
      `./App routes` output with the same path shape. Prose's URLs (post
      slugs, `/feed`, `/sitemap`, `/:slug` pages) are kept as the port's
      design even though no external link depends on them yet.
- [ ] Every "dropped" row cites owner decision 1's ledger entry. Every
      "different" row cites the draft that changed it (e.g. 26's paywall
      fix in the RSS feed).
- [ ] The Rails-only leftovers the ledger names (the PWA files, ruby_llm's
      `tool_calls`/`models`, `Message` attachments, `campaign_detail`)
      appear as dropped (decision 3).
- [ ] A smoke run hits every ported GET route of the seeded, deployed app
      (51) and records status and media type. It has no 500s; 404s only
      where the seed has no record, and those are listed.

## Tests
- The `--check` mode, run in prose-swift CI (`bin/check` equivalent).
- The recorded smoke run.

## Out of scope
- Crawling a Rails deployment (none exists).
- HTML-level diffs against Rails. Visual parity was checked page by page
  in each port's own PR.
- Keeping the script after M5. It may stay as documentation, or be
  deleted with the ledger's last box.
