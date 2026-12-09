---
title: "Risk: a real inbox — SendGrid account, verified sender, domain authentication, secrets"
labels: [complexity:medium, area:mail, kind:risk]
depends_on: [11-mail-sendgrid-delivery]
---
## Milestone & why now
M3. The acceptance line is a mail in a real inbox, which depends on
things outside the repository: a SendGrid account, an API key with
"Mail Send" permission, a verified sender or an authenticated domain
(SPF/DKIM), and a from address that passes DMARC. None of that can be
done by an agent, and discovering it during the demo costs a day of DNS
propagation. Bulk senders must also honour one-click unsubscribe
(RFC 8058), which draft 20 implements.

## App-developer API
None. A checklist and a probe.

## Rails analogue / deliberate divergence
Prose's deploy has `SMTP_*` secrets in `config/deploy.yml` and an admin
field for the SendGrid key. The port takes the key from the environment.

## Acceptance Criteria
- [ ] The owner confirms: which SendGrid account, which sending domain
      or single sender, and the from address. Recorded in
      `docs/demos/m3/README.md` without any secret.
- [ ] Domain authentication (or single-sender verification) shows as
      verified in SendGrid before draft 26 starts.
- [ ] `SENDGRID_API_KEY` reaches the app only through the environment:
      it is not in the repository, the image, a compose file checked
      into git, or a log; the demo README says where it is set.
- [ ] Draft 11's opt-in live test passes against the real account in
      sandbox mode, and one non-sandbox message to the owner's address
      arrives in the inbox (not spam); the received headers' SPF, DKIM
      and DMARC results are recorded.
- [ ] The base-URL setting from the mail ADR is set for the demo host so
      links in the mail resolve; clicking the unsubscribe link in the
      received mail reaches the app.
- [ ] SendGrid's click tracking is off or its effect on the magic link
      and unsubscribe link is checked and recorded (tracking rewrites
      links through SendGrid's domain).
- [ ] Anything that fails here is filed as a `kind:gap` issue and added
      to the M3 ledger.

## Tests
One opt-in live send; the rest is a recorded manual check.

## Out of scope
- Dedicated IPs, warm-up, reputation monitoring, bounce handling and
  the event webhook (M5).
