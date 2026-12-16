---
title: "M5 demo: prose-swift's first production deploy, with every kept integration live — Rails Prose retired"
labels: [complexity:high, area:port, kind:chore]
depends_on: [51-port-production-deploy, 52-port-parity-inventory]
---
## Milestone & why now
M5. PRD §5's acceptance line is "*Rails Prose can be turned off.*" Prose
never ran in production (owner, 2026-12-15), so there is no live site to
switch off. Turning Rails off means prose-swift is the version that goes
to production, with every feature owner decision 1 kept, and nothing
from Rails is needed to run, operate or recover it.

As #404 did for M4, the record lives in `docs/demos/m5/`:
- a `README.md` table of criterion → result → transcript step;
- a `transcript.txt` from one real run;
- the script that ran it.

The demo runs on the production domain, through draft 51's deploy.

Because nothing carries over, every external integration is configured
fresh:
- Stripe and SendGrid webhook endpoints are created, not repointed;
- the WebAuthn RP ID is chosen for the production domain;
- the ActivityPub key pair is generated on first enable;
- admin and subscriber accounts are created through the app.

## App-developer API
None. The deliverable is `docs/demos/m5/` (modelled on `docs/demos/m4/`).

## Rails analogue / deliberate divergence
None.

## Acceptance Criteria
Each step is recorded in the transcript. A step for a feature that
decision 1 dropped is marked "dropped" with the ledger's reference, not
skipped silently.
- [ ] **Deploy.** A clean deploy of the built image with an empty Mongo
      volume. The first visitor gets the home page, not a 500 (#388
      closed). `/up` is 200 over HTTPS, plain HTTP redirects, and a
      foreign `Host` gets no app response (51).
- [ ] **Setup.** The first admin is created through `/admin/setup`. A
      passkey is registered and used to sign in (38).
- [ ] **Content.** The admin:
      - writes and publishes a post with a featured image upload, which
        serves responsive variants (23), and with an inline image and a
        YouTube embed in the body (25, #255);
      - adds a category, a tag, a page and navigation items (17–19);
      - changes the theme in settings (20).
- [ ] **Readers.** A reader subscribes through the real inbox and gets the
      magic link, then comments, loves the post and adds it to the reading
      list (45). The page view shows up on the traffic dashboard (27–29).
- [ ] **Money.** In Stripe test mode:
      - a tier syncs to a Stripe product and price (31);
      - checkout grants a membership that unlocks a paid post (32), and
        the RSS feed shows no paid body (26);
      - the webhook endpoint created in the Stripe dashboard receives
        `checkout.session.completed` with a 2xx, and its signature is
        verified (33);
      - the revenue dashboard shows it, with comps excluded from monthly
        recurring revenue (34, decision 2).
- [ ] **Mail.** A newsletter to a test segment arrives. Opening it updates
      its delivery row through the SendGrid event webhook, with ECDSA
      verified (41).
- [ ] **Integrations.** For each kept integration, the transcript shows:
      - an API token is created and shown once, and `GET /api/v1/posts`
        answers with it (35, 36);
      - an MCP client lists posts (37);
      - an AI chat response streams into the drawer without a reload (39),
        and a featured image is generated (40);
      - an outgoing webhook test delivery is signed and logged (42);
      - an export downloads (43);
      - from a real fediverse account, webfinger resolves, following works,
        a new post is delivered, and a reply lands as a pending comment
        (46–48).
- [ ] **Recover.** Draft 51's restore drill is run against this deployment:
      the latest backup restored into a fresh volume shows the demo post,
      the subscriber and the uploaded file.
- [ ] **Parity.** `docs/parity.md` (52) has no row without a status, and
      the smoke run against this deployment has no 500s.
- [ ] **Rails retired.** The prose-rails README states that prose-swift
      replaces it and Rails is no longer deployed. Whether to archive the
      repository is the owner's call, recorded in the demo README.
- [ ] `bin/check` passes in cumulus, and `swift test` passes in
      prose-swift. Both are stated in the PR body.
- [ ] Every fault found is filed as `kind:gap` and added to the M5 ledger,
      and the affected steps are re-run after each fix.
- [ ] The ledger's demo box is ticked, and epic #22 is ticked and closed,
      in the same PR. PLAN.md records what the ladder becomes after M5
      (PRD §5 has no M6).

## Tests
A scripted, recorded run on production. Faults become issues with their
own tests.

## Out of scope
- Moving any data from Rails (49 retired the importer).
- Live-mode Stripe charges. Test mode proves the flow, and switching to
  live keys is an operator step recorded in the README: changing the
  `STRIPE_*` environment variables (owner decision 5, 2026-12-15).
- Monitoring, alerting and a CDN (51's fence).
