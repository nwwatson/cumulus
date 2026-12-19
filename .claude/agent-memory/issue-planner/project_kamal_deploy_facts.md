---
name: kamal-deploy-facts
description: Kamal 2.12 / kamal-proxy v0.9.2 facts read from tagged source, plus the Cumulus boot-secret seams an app cannot test (planned for #477, 2026-12-18)
metadata:
  type: project
---

Facts verified by reading tagged sources on 2026-12-18 (re-check on a newer tag before reuse).

**Kamal 2.12.0** (owner's installed version; Prose's Gemfile.lock). 2.13.0 shipped 2026-12-18 and boots kamal-proxy v0.10.5; 2.12.0 boots v0.9.2.
- The builder has no named build context option, so an app with a `path:` cumulus dependency cannot be built by Kamal. Build and push with `docker buildx --build-context cumulus=… --label service=<service>`, then `kamal deploy --skip-push --version <tag>` (Kamal checks the `service` label on pull).
- A proxied role is stopped with Docker's 10 s default unless `stop_timeout` is set; the app needs 30.
- `deploy.yml` takes ERB; accessory container name is `<service>-<accessory>` on network `kamal`; accessory `volumes` pass to `docker run` unchanged.
- The config docs live in `lib/kamal/configuration/docs/*.yml` of the gem (the site is generated from them); the flags Kamal sends are `Kamal::Configuration::Proxy#deploy_options`.

**kamal-proxy v0.9.2**: unknown `Host` gets the proxy's 404; `Host` is passed unchanged; with `ssl` on it sets `X-Forwarded-*` itself and does not copy the client's; `text/event-stream` bypasses response buffering; `response_timeout` is only the header wait; HTTPS offers h2; supports a custom certificate, so it can be rehearsed locally with a self-signed one.

**Cumulus facts that shape deploy plans**
- Cookies are `Secure` outside development and testing whatever the scheme; nothing reads `X-Forwarded-Proto` (ADR 0029).
- `app.cumulus.trustedProxies` is set by the app; unset behind a proxy means one shared rate-limit bucket.
- An app cannot unit-test the refusals for `SECRET_KEY_BASE`, `ENCRYPTION_KEY`, `MONGO_URL` or `APP_URL` deterministically: the `reading:` seams are internal or `package`, `APP_URL` is a boot handler, and Vapor's `Application.init` loads `.env` into the test process. Image-level `docker run … ./App routes` with one variable left out is the proof.
- `serve` always runs workers and the scheduler; booting a restored database sends its queued mail, webhooks and federation. A restore drill needs a `--internal` Docker network.
- `mongo:8` ships mongodump/mongorestore and no curl. No replica set, so no `--oplog`.

**Why:** these took a long source read to establish and decide the shape of any deploy or backup work.
**How to apply:** start from here for #478, #479 or a generated-app deploy issue; split any deploy plan into agent-provable work and an owner checklist for what needs a real host. See [[project_index_deploy_facts]] and [[project_hotwire_vendoring_and_docker_facts]].
