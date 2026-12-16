---
title: "Port: production deploy for prose-swift — TLS proxy, host allow-list, secrets, storage, Mongo backups and a restore drill"
labels: [complexity:high, area:port, kind:feature]
depends_on: [10-core-attachments-and-storage, 03-design-turbo-streams-over-websocket, "#388"]
---
## Milestone & why now
M5, track F. PRD §5: "Kamal-style deploy polish". Prose never ran in
production (owner, 2026-12-15), so this is prose-swift's **first**
production deploy, not a migration. "Rails Prose can be turned off" needs
prose-swift deployable to the public internet on its own.

**What Prose ships** (`prose-rails/config/deploy.yml`, Kamal 2):
- One `web` server, `servers.web: 192.168.0.1` (:8–10), a placeholder.
- Jobs inside Puma (`SOLID_QUEUE_IN_PUMA`, :54).
- `prose_storage:/rails/storage` (:89–90) holds the SQLite files and
  Disk Active Storage. The file's own comment (:87–88) recommends backing
  it up off the server.
- kamal-proxy with Let's Encrypt is **commented out** (:23–25).
- `config/environments/production.rb`:
  - `assume_ssl` and `force_ssl`, with `/up` excluded from the redirect
    (:29–31);
  - `config.hosts = [APP_HOST, *.APP_HOST]`, with `/up` excluded
    (:92–93);
  - `active_storage.service` from `ACTIVE_STORAGE_SERVICE` (:25).
- Secrets in `deploy.yml` (:41–50): `SECRET_KEY_BASE`, the three
  `ACTIVE_RECORD_ENCRYPTION_*`, `SMTP_PASSWORD` and four `AWS_*`.
  `.kamal/secrets` defines only the first five, so the `AWS_*` are missing.
  The port needs none of the `AWS_*`: storage is Disk on a volume (owner
  decision 4, 2026-12-15). The `ACTIVE_RECORD_ENCRYPTION_*` keys are
  replaced by whatever key source draft 05's ADR picks for the encrypted
  fields (42's signing secrets, 46's ActivityPub key).
- Env vars read but not listed in `deploy.yml`:
  `SENDGRID_WEBHOOK_VERIFICATION_KEY` (`webhooks/sendgrid_controller.rb:16`).
- Env vars commented out in `deploy.yml`: `WEBAUTHN_ORIGIN` and
  `WEBAUTHN_RP_ID` (:67–68).

The committed `deploy.yml` is a template that was never used; the owner
confirmed that no Rails deploy exists. It is a reference, not a state to
match.

**What prose-swift has** (`origin/master`):
- `compose.yaml`: app plus `mongo:8` on named volumes, with the `uploads`
  volume and `stop_grace_period: 30s`.
- The healthcheck is `bin/docker-healthcheck`, which asks `GET /up`.
  `/up` answers 503 while MongoDB is down (ADR 0019).
- `bin/docker-entrypoint` runs `db prepare`, which only adds indexes and
  is safe with two versions running.
- The README "Deploy" section says the image "does no host allow-listing
  and terminates no TLS".

**#195 delivered less than the ledger implies.** It closed on ADR 0042
decision 4 (:363–371) and ADR 0050. Absolute URLs come from
`app.cumulus.baseURL`, so a spoofed `Host` cannot poison feeds or mail.
Requests with any `Host` are still served: there is no `config.hosts`
equivalent, and ADR 0042 decided not to build one. Refusing unknown hosts
is therefore this draft's job, at the proxy.

**#388** is open: a fresh database answers 500 until setup. With no
import (49 retired it), every first deploy starts from an empty volume, so
#388 must close before this one.

## App-developer API
The decision this draft records in prose-swift's README. The recommendation:
Kamal 2 with kamal-proxy. Prose already uses it; Kamal runs on the
operator's machine and deploys any image, so it adds no dependency to the
app. A sketch to verify against Kamal's documentation, not a copy of it:
```yaml
service: prose-swift
image: <registry>/prose-swift
servers: { web: [<host>] }
proxy: { ssl: true, host: <APP_HOST>, app_port: 8080, healthcheck: { path: /up } }
env:
  clear: { APP_URL: https://<APP_HOST>, MONGO_URL: mongodb://prose-swift-mongo:27017/prose_swift_production }
  secret: [SECRET_KEY_BASE, SENDGRID_API_KEY, MAIL_FROM, ...]
accessories:
  mongo: { image: mongo:8, host: <host>, directories: [data:/data/db] }
```
The alternative is to keep `compose.yaml` and add a TLS proxy service (for
example Caddy). Either way the result has more than "app + MongoDB"
(PRD goal 3): the draft records the proxy as host infrastructure, not an
app dependency, or raises it with the owner.

## Rails analogue / deliberate divergence
The analogue is Kamal plus `force_ssl` plus `config.hosts`. The
divergence: host refusal lives in the proxy (it only routes `APP_HOST`),
not in the app. URL safety already comes from `baseURL` (ADR 0042 d4).

## Acceptance Criteria
- [ ] The deploy tool is chosen (Kamal or compose plus a proxy) and
      recorded in the README with its reason. Any tool version or config
      key used is checked against its documentation. Nothing is copied
      from this sketch unverified.
- [ ] TLS: HTTPS is served with an automatically renewed certificate.
      Plain HTTP redirects to HTTPS. The app sees `X-Forwarded-Proto: https`,
      so `Secure` cookies work. Shown with `curl -I` in the PR.
- [ ] Host allow-list: a request whose `Host` is not `APP_HOST` (or an
      allowed subdomain, matching Rails' rule) gets no app response. Shown
      with `curl -H 'Host: evil.example'`. The proxy's `/up` probe still
      passes.
- [ ] Secrets are listed in one table in the README: name, purpose and
      source (env or `.kamal/secrets`). The table covers:
      - `SECRET_KEY_BASE`;
      - `SENDGRID_API_KEY` and `MAIL_FROM`;
      - `APP_URL`;
      - the SendGrid verification key;
      - the WebAuthn RP ID and origin (chosen for the production domain; nothing to match);
      - backup credentials;
      - the encrypted-field key, if draft 05's ADR picks one separate
        from `SECRET_KEY_BASE`;
      - `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY` and
        `STRIPE_WEBHOOK_SECRET` (drafts 30–33);
      - `ANTHROPIC_API_KEY`, `GEMINI_API_KEY` and `OPENAI_API_KEY`
        (drafts 39, 40).
      The Stripe and AI keys are environment variables, not admin
      settings (owner decision 5, 2026-12-15), and they are optional: the
      app boots without them with payments or AI off, and the table marks
      them optional. No secret is committed, and the app refuses to boot
      when a required one is missing (test per required secret; a test
      that boot succeeds with no Stripe or AI key).
- [ ] Storage is Disk on the `uploads` volume (owner decision 4,
      2026-12-15). Draft 10's Disk root, variants included, is on that
      volume, the volume is named in the backup, and a test upload and
      read pass on the deployed host.
- [ ] Mongo backups:
      - a scheduled `mongodump --archive --gzip` plus an archive of the
        `uploads` volume is copied off the host;
      - retention is stated;
      - the backup does not stop the app.
- [ ] A restore drill is recorded in the README:
      - restore the latest backup into a fresh volume;
      - boot the image on it;
      - check that a post, a subscriber and a stored file come back.
      The time taken is stated. If #388 is still open, the drill states
      the setup step it needs.
- [ ] Deploys: either zero-downtime (the proxy holds traffic until the new
      container's `/up` is 200, then drains the old one within the 30 s
      grace), or downtime accepted in writing with its measured length.
      Two app versions sharing Mongo during the switch is safe: `db prepare`
      only adds indexes, and recurring ticks are claimed once (ADR 0040 §6).
- [ ] If draft 03's ADR requires a replica set, the Mongo accessory runs
      as a one-node replica set, and backups and the restore drill use it.
- [ ] `docker compose` stays the local, production-shaped run. `bin/demo-m1`
      still passes.

## Tests
- A recorded deploy to a real host, with the `curl` transcript in the PR.
- The restore drill, recorded.
- Boot-refusal unit tests for each required secret, in prose-swift
  `AppTests`.

## Out of scope
- A second server or a separate worker container (ADR 0040).
- An app-level `config.hosts` in Cumulus (ADR 0042 d4 declined it).
- Changes to `cumulus new`'s `AppTemplate` (`Dockerfile`, `compose.yaml`).
  Nothing in Prose pulls a proxy into generated apps. File one if this
  deploy shows a generic need.
- CDN, monitoring, alerting.
- S3 or any object storage: not built (owner decision 4).
