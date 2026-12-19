# Issue #477: Port: production deploy for prose-swift — TLS proxy, host allow-list, secrets, storage, Mongo backups and a restore drill

Planned 2026-12-18 against cumulus `origin/master` 9133460 and prose-swift
`origin/master` f9e5ef0. The code goes in prose-swift, worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-477` (branch
`issue-477-deploy`). The cumulus side is this plan and the ledger tick only.
Never edit or build in `/Users/nwwatson/Projects/full-stack-vapor/cumulus` or
the main prose-swift checkout.

## Understanding

prose-swift has never been deployed (owner, 2026-12-15). This issue makes it
deployable to one public host: a TLS proxy that also refuses unknown hosts,
one documented list of secrets, uploads on a volume, scheduled off-host
backups of Mongo and the uploads, a restore drill, and a deploy that does not
drop requests. `docker compose` stays the local production-shaped run.

**The work splits in two, and the issue cannot close on the first half.**

- **(a) Build agent, proven by the gates:** config files, scripts, README,
  tests, and a local rehearsal that runs the real kamal-proxy image and a real
  backup and restore on the developer's Docker.
- **(b) Owner, on a real host:** DNS, a registry, the recorded deploy, the
  `curl` transcripts, the upload, the drill on the host, the downtime
  measurement, and the Mastodon checks owed by #473 and #474. See "Owner's
  manual checks". The prose-swift PR stays a draft until those are pasted in.

**What is already done on prose-swift master** (do not redo): the `uploads`
volume is mounted at `/app/storage`; the image has `libvips-tools`;
`ENCRYPTION_KEY` is required by `compose.yaml` and documented;
`stop_grace_period: 30s`; #388 is closed (a fresh database answers 200).
The three blockers (#437, #430, #388) are closed, and so is #439, which
`TRUSTED_PROXIES` depends on.

**Facts found while planning that change the issue's wording.**

1. **The app never reads `X-Forwarded-Proto`.** Cumulus sets `Secure`
   `__Host-` cookies in every environment except development and testing,
   whatever the scheme (`Sources/CumulusCore/Security/Secrets.swift:77-90`;
   ADR 0029 rejected reading the header). The criterion "the app sees
   `X-Forwarded-Proto: https`, so `Secure` cookies work" is met by the
   browser's connection being HTTPS. The plan shows the header is sent, and
   shows a sign-in working over HTTPS; it adds no code that reads the header.
2. **Kamal cannot build this image.** `Package.swift` depends on
   `../cumulus` by path, so the build needs
   `docker build --build-context cumulus=…`. Kamal 2.12.0's builder has no
   option for a named build context
   (`lib/kamal/commands/builder/base.rb`, `build_options`). The plan builds
   and pushes with `docker buildx` in `bin/deploy`, then runs
   `kamal deploy --skip-push --version <tag>`. Kamal checks the pulled image
   for a `service` label (`validate_image`), so the build adds
   `--label service=prose-swift`.
3. **Kamal stops a proxied container with Docker's 10 s default** unless
   `stop_timeout` is set (`docs/configuration.yml`, `role.rb` `stop_args`).
   The app needs up to 22 s. `deploy.yml` sets `stop_timeout: 30`.
4. **`TRUSTED_PROXIES` is not wired in prose-swift yet.** `configure.swift`
   never sets `app.cumulus.trustedProxies`. Behind any proxy every client
   then shares one rate-limit bucket (API, MCP, inbox), as the README says
   three times. This issue wires it. prose-swift#51 (`Session.init` records
   the proxy's address) has the same cause and its "done when" names this
   deploy, so it is fixed here.
5. **Host rule is stricter than Rails.** Rails allows `APP_HOST` and
   `*.APP_HOST`. The plan routes `APP_HOST` only: Let's Encrypt cannot issue
   a wildcard over the HTTP/ALPN challenge, and the passkey origin and
   `APP_URL` name one host. Flagged; see open question 6.
6. **The backup "archive of the uploads volume" is a restic snapshot**, not a
   tarball. One snapshot holds the `mongodump --archive --gzip` file and the
   uploads tree. If the owner wants a literal `tar`, see open question 2.
7. **The secrets table lists three variables the app does not read today:**
   `STRIPE_WEBHOOK_SECRET` (cumulus#460 adds it) and the values of
   `GEMINI_API_KEY` and `OPENAI_API_KEY` (only their presence is read, for
   the settings page). The table says so.

**Decision the owner must make before the build (D1): boot-refusal tests.**
The criterion asks for a unit test per required secret in `AppTests`. Four
of the eight required variables are read by the app through a function that
takes an injected environment, and are tested that way (`SENDGRID_API_KEY`,
`MAIL_FROM`, `WEBAUTHN_RP_ID`, `WEBAUTHN_ORIGIN`; tests exist). The other
four are read by Cumulus from the process environment, with no public seam:
`secrets.configure(reading:)` is internal,
`configureEncryption(reading:secretKeyBase:)` and `DatabaseURL.resolve` are
`package`, and `APP_URL`'s refusal is an internal boot handler. Vapor also
loads `.env` into the test process, so a developer's `MONGO_URL` is usually
set there. A deterministic in-process test for those four cannot be written
from an app.

- **Planned default (no cumulus change):** an image-level test in
  `bin/deploy-rehearsal` boots the real image once per required variable with
  that variable left out and expects a non-zero exit naming it. That proves
  the wiring for all eight. `AppTests` gains tests for `SECRET_KEY_BASE` and
  `ENCRYPTION_KEY` that call the public `configure()` and
  `configureEncryption()` and are skipped when the variable is set in the
  process. `MONGO_URL` and `APP_URL` get no `AppTests` case.
- **If the owner wants the criterion read literally, this is a framework gap
  and a stop:** public `reading:` seams are new app-developer API, so it
  needs `/design-api` and an ADR before any code. It is not worked around in
  prose-swift.

No other framework gap was found. One open point that is not in the
criteria: Rails' `force_ssl` also sends `Strict-Transport-Security`, and
neither kamal-proxy nor Cumulus does (open question 7).

## Milestone

M5, track F (PRD §5: "Kamal-style deploy polish … a first production deploy
before cutover"). The Prose need: "Rails Prose can be turned off" requires
prose-swift to run on the public internet on its own. #478 (parity
inventory) and #479 (the M5 demo) are blocked on this.

## ADR Coverage

No new API surface. Everything used is covered by accepted ADRs:

- ADR 0070 decision 6: `TrustedProxies`, `app.cumulus.trustedProxies`,
  `req.clientIP`. It names #477 to set `TRUSTED_PROXIES` and to check that
  the proxy sends `X-Forwarded-For`.
- ADR 0071: no replica set; the named check that the proxy does not buffer
  or end `text/event-stream`, and whether it serves HTTP/2.
- ADR 0073 decision 7: `ENCRYPTION_KEY` required, backed up with the
  database, with the loss procedure.
- ADR 0069: one Disk root at `storage/`, all on the `uploads` volume.
- ADR 0042 decision 4 and ADR 0050: URLs come from `baseURL`; no app-level
  host check.
- ADR 0019 (`/up` pings Mongo), ADR 0040 §6 and §7 (recurring ticks claimed
  once; one server), ADR 0029 (cookies are `Secure` outside development).

The deploy tool is not a Swift dependency and needs no ADR; the issue asks
for it to be recorded in prose-swift's README. No ADR is edited. The next
free number, 0092, is not used. (D1's literal reading would need one.)

## Verified facts about the tools

Checked on 2026-12-18 by reading the tagged sources. The Kamal site pages
are generated from the `docs/*.yml` files below; the site itself was not
fetched.

**Versions.** Kamal 2.12.0 (2026-06-18) is what Prose's `Gemfile.lock` pins
and what `kamal version` prints on the owner's machine. It boots kamal-proxy
v0.9.2 (`lib/kamal/configuration/proxy/run.rb`, `MINIMUM_VERSION`). Kamal
2.13.0 was released on 2026-12-18, the day of this plan; it boots kamal-proxy
v0.10.5, requires an address on accessory `port:` values, and adds proxy
timeout variables. The plan targets 2.12.0 and sets `minimum_version`.

**Kamal 2.12.0 keys** (`https://github.com/basecamp/kamal/blob/v2.12.0/lib/kamal/configuration/docs/`):

| Key | Fact | File |
|---|---|---|
| `service`, `image`, `servers.web`, `volumes`, `labels` | exist as written | `configuration.yml` |
| `deploy_timeout` | seconds to wait for the container to become ready; default 30 | `configuration.yml` |
| `drain_timeout` | default 30 | `configuration.yml` |
| `stop_timeout` | default 10 s (Docker's) for proxied roles | `configuration.yml`, `../role.rb` |
| `minimum_version` | exists | `configuration.yml` |
| `proxy.ssl: true` | Let's Encrypt; needs one server and `host` | `proxy.yml` |
| `proxy.host` / `hosts` | "The proxy will only route requests to this host to your app" | `proxy.yml` |
| `proxy.app_port` | default 80 | `proxy.yml` |
| `proxy.ssl_redirect` | HTTP redirects to HTTPS by default with `ssl` | `proxy.yml` |
| `proxy.forward_headers` | default false with `ssl: true` | `proxy.yml` |
| `proxy.response_timeout` | default 30 s | `proxy.yml` |
| `proxy.healthcheck.path/interval/timeout` | default `/up`, 1 s, 5 s; "Once the app is up, the proxy will stop hitting the healthcheck endpoint" | `proxy.yml` |
| `proxy.buffering` | requests and responses buffered by default | `proxy.yml`, `../proxy.rb` |
| `env.clear`, `env.secret` | secrets come from `.kamal/secrets` (dotenv, `$VAR` and `$(…)` substitution) | `env.yml` |
| `accessories.<name>.image/host/volumes/directories/port/options` | container name is `<service>-<name>`; network `kamal`; `volumes` passed to `docker run` unchanged | `accessory.yml`, `../accessory.rb`, `../../commands/accessory.rb` |
| `registry.server/username/password` | `localhost:<port>` starts a local registry | `registry.yml` |
| `builder.arch`, `builder.context` | no named build context | `builder.yml`, `../../commands/builder/base.rb` |
| ERB in `deploy.yml` | supported (the ECR example uses it) | `registry.yml` |
| `kamal deploy --skip-push`, `--version` | pulls instead of building; checks the `service` label | `lib/kamal/cli/main.rb`, `cli/base.rb`, `cli/build.rb` |
| App container | `docker run --network kamal … <image>` with the image's own `CMD`, so the entrypoint's `./App serve` match holds | `lib/kamal/commands/app.rb` |
| Network | `docker network create kamal`, "already exists" tolerated | `lib/kamal/cli/proxy.rb` |

**kamal-proxy v0.9.2** (`https://github.com/basecamp/kamal-proxy/tree/v0.9.2`):

| Fact | File |
|---|---|
| A request whose `Host` matches no service gets the proxy's own 404 | `internal/server/router.go` (`ServeHTTP`) |
| `Host` is passed to the app unchanged (`req.Out.Host = req.In.Host`), which ActivityPub signatures need | `internal/server/target.go` (`rewrite`) |
| With `forward_headers` off, `X-Forwarded-For`, `-Proto` and `-Host` are set by the proxy from the connection; a client's own values are not copied | `internal/server/target.go` (`forwardHeaders`) |
| A `text/event-stream` response switches the response buffer off | `internal/server/response_buffer_middleware.go` (`ShouldSwitchToUnbuffered`) |
| `response_timeout` is the transport's `ResponseHeaderTimeout`: it bounds the wait for headers, not the length of a stream | `internal/server/target.go` |
| HTTPS offers `h2` and `http/1.1`; HTTP/3 is off unless `--http3` | `internal/server/server.go` |
| HTTP to HTTPS is a 301 | `internal/server/service.go` |
| `kamal-proxy deploy` flags, and that Kamal sends exactly the set in `Kamal::Configuration::Proxy#deploy_options` | `internal/cmd/deploy.go`, Kamal `configuration/proxy.rb` |
| Custom certificate flags (`--tls-certificate-path`, `--tls-private-key-path`), used by the rehearsal | `internal/cmd/deploy.go` |

**Other.** `mongo:8` ships `mongodump` and `mongorestore` 100.20.1 (run
locally). restic (latest v0.20.0): `backup`, `--stdin-filename`,
`forget --keep-daily/--keep-weekly/--keep-monthly --prune`,
`restore latest --target`, and the `restic/restic` image are in its docs
(`https://restic.readthedocs.io/en/stable/040_backup.html`,
`060_forget.html`, `050_restore.html`, `020_installation.html`).

**Not verified. The build agent or the owner checks each; none is assumed.**

- Go's `ProxyRequest.SetXForwarded` and the removal of inbound
  `X-Forwarded-*` before `Rewrite` (from memory of `net/http/httputil`). The
  rehearsal's spoofed-header check proves it.
- Let's Encrypt issue and renewal on a live host (owner check 3).
- That an unset variable in `.kamal/secrets` (`NAME=$NAME`) yields an empty
  secret and not an error. Check with `kamal secrets print` in step 3.
- That `kamal config` validates `deploy.yml` without SSH. If it does not,
  step 3 says so and the check moves to the owner's list.
- The exact Docker Hub tags `restic/restic:<version>` and a curl image.
  Pin whichever `docker pull` confirms.
- Kamal's local registry (`registry.server: localhost:5555`) together with
  `--skip-push`.
- Kamal `asset_path` with this image (Non-Goals).
- Anything about Kamal 2.13.0 beyond the two doc diffs named above.

## Files to Touch

All in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-477` unless it
says cumulus. Shared conflict spots with parallel ports are marked
**[shared]**.

- `config/deploy.yml` (new) — Kamal 2 config. Host, domain, registry and
  architecture come from ERB `ENV.fetch`, so nothing about the owner's host
  is committed.
- `.kamal/secrets` (new) — one `NAME=$NAME` line per secret and
  `KAMAL_REGISTRY_PASSWORD`; no values.
- `bin/deploy` (new) — builds with the cumulus build context and the
  `service` label, pushes, runs `kamal deploy --skip-push --version`.
- `bin/backup` (new) — runs on the host: `mongodump --archive --gzip`, one
  restic snapshot of the dump and the uploads volume, then `forget --prune`.
- `bin/restore-drill` (new) — restores the latest snapshot into fresh
  volumes, boots the image on them with no way out to the internet, checks a
  post, a subscriber and a file, prints the time.
- `bin/deploy-rehearsal` (new) — the local proof: image-level boot refusals,
  kamal-proxy v0.9.2 with a self-signed certificate, the proxy checks, a
  two-version switch under load, then `bin/backup` and `bin/restore-drill`
  against a local restic repository. Not part of `bin/check`.
- `app/config/configure.swift` **[shared]** — adds
  `configureTrustedProxies(_:environment:)` and one call to it. It does not
  touch the model, job or recurring lists.
- `app/models/Session.swift` — `ipAddress: req.clientIP` (prose-swift#51).
- `app/helpers/ClientIP.swift` — comment only: the `TODO` no longer says
  `TRUSTED_PROXIES` is unset.
- `compose.yaml` — passes `TRUSTED_PROXIES: ${TRUSTED_PROXIES:-}`; the
  `uploads` comment points at the README's backup section.
- `.env.example` — `TRUSTED_PROXIES`; a line each for `GEMINI_API_KEY` and
  `OPENAI_API_KEY` (read for the settings page).
- `.dockerignore` — `.kamal/` and `config/deploy.yml` stay out of the image.
- `.gitignore` — `.kamal/secrets.*` and `.kamal/.env` ignored;
  `.kamal/secrets` itself is committed.
- `README.md` **[shared]** — the "Deploy" section is restructured (below);
  the three "until `TRUSTED_PROXIES` is set (#477)" sentences near lines 784,
  887 and 967 are rewritten.
- `CLAUDE.md` — one line each for the four new scripts under "Commands".
- `Tests/AppTests/ProductionSettingsTests.swift` — new cases (Test
  Strategy).
- `Tests/AppTests/AuthTests.swift` or a new
  `Tests/AppTests/SessionClientIPTests.swift` — the session records the
  client address behind a trusted proxy.
- cumulus worktree `docs/plans/issue-477.md` — this file.
- cumulus worktree `docs/issues/m5/README.md` — ticks (step 11).

**Not touched:** `routes.swift`, `SeedsTests`, the seed counts,
`bin/demo-m1`, the admin sidebar pins, `Dockerfile`, `bin/docker-entrypoint`,
`bin/docker-healthcheck`, `bin/check`, `Package.swift`.

## Order of Operations

Each step can be checked on its own. Steps 1 to 9 are the build agent's.

1. **Step 0.** In the prose-swift worktree confirm
   `git log -1 --format=%h` is at or after f9e5ef0 and rebase on
   `origin/master`. Confirm `../cumulus` (read only) has
   `Sources/CumulusCore/ClientIP/TrustedProxies.swift`. Confirm
   `kamal version` prints 2.12.x; if it prints something else, stop and tell
   the owner rather than adapting the config.

2. **Trusted proxies and the session address.**
   - In `configure.swift`, beside `configureWebhooks`:
     ```swift
     func configureTrustedProxies(
         _ app: Application, environment: (String) -> String? = { Environment.get($0) }
     ) throws {
         app.cumulus.trustedProxies = try TrustedProxies(setting("TRUSTED_PROXIES", in: environment) ?? "")
     }
     ```
     Call it in `configureServices` before `app.cumulus.routes(Routes.self)`.
     Optional in every environment; unset means no proxy is trusted; a value
     that does not parse throws `TrustedProxiesError` and refuses boot.
     Doc comment names the Rails analogue
     (`config.action_dispatch.trusted_proxies`).
   - `Session.init`: `ipAddress: req.clientIP`.
   - `compose.yaml`, `.env.example`: the variable, documented as "set only
     behind a proxy; the address or range the proxy connects from".
   - Tests (Test Strategy). Run `bin/check`.

3. **Kamal config.** Write `config/deploy.yml`:
   ```yaml
   minimum_version: 2.12.0
   service: prose-swift
   image: <%= ENV.fetch("PROSE_IMAGE") %>            # such as ghcr.io/<user>/prose-swift
   servers:
     web:
       - <%= ENV.fetch("PROSE_HOST") %>              # the server's address
   proxy:
     ssl: true
     host: <%= ENV.fetch("APP_HOST") %>              # the public domain; the only host served
     app_port: 8080
     healthcheck:
       path: /up
   registry:
     server: <%= ENV.fetch("PROSE_REGISTRY", "ghcr.io") %>
     username: <%= ENV.fetch("PROSE_REGISTRY_USER") %>
     password:
       - KAMAL_REGISTRY_PASSWORD
   builder:
     arch: <%= ENV.fetch("PROSE_ARCH", "amd64") %>
   env:
     clear:
       APP_URL: https://<%= ENV.fetch("APP_HOST") %>
       MONGO_URL: mongodb://prose-swift-mongo:27017/prose_swift_production
       WEBAUTHN_RP_ID: <%= ENV.fetch("APP_HOST") %>
       WEBAUTHN_ORIGIN: https://<%= ENV.fetch("APP_HOST") %>
       TRUSTED_PROXIES: 172.16.0.0/12
     secret:
       - SECRET_KEY_BASE
       - ENCRYPTION_KEY
       - SENDGRID_API_KEY
       - MAIL_FROM
       - SENDGRID_WEBHOOK_VERIFICATION_KEY
       - STRIPE_SECRET_KEY
       - STRIPE_PUBLISHABLE_KEY
       - ANTHROPIC_API_KEY
       - GEMINI_API_KEY
       - OPENAI_API_KEY
   volumes:
     - prose_swift_uploads:/app/storage
   deploy_timeout: 120
   drain_timeout: 30
   stop_timeout: 30
   accessories:
     mongo:
       image: mongo:8
       host: <%= ENV.fetch("PROSE_HOST") %>
       volumes:
         - prose_swift_mongo:/data/db
   ```
   Each non-obvious line gets a comment with its reason:
   - `uploads` is a **named** volume, so it comes up owned by uid 1000 from
     the image; a host directory would be root-owned and boot would refuse.
   - `stop_timeout: 30` is the 22 s worst case from the README.
   - `deploy_timeout: 120` is the budget for the entrypoint's `db prepare`;
     a deploy that exceeds it fails and leaves the old version serving.
   - `TRUSTED_PROXIES: 172.16.0.0/12` covers Docker's default address pools
     for bridge networks (172.17 to 172.31), where the `kamal` network
     lands. kamal-proxy's container address is not fixed, so the range is the
     network, and the Mongo accessory on it is trusted too (it sends no HTTP).
     Owner check 2 confirms the subnet.
   - Mongo publishes no port: it is reachable only on the `kamal` network.
   - No `asset_path` (Non-Goals).

   `.kamal/secrets`: `NAME=$NAME` for the ten secrets and
   `KAMAL_REGISTRY_PASSWORD`, with a header comment on the password-manager
   form (`kamal secrets fetch`), as Prose's file has.

   Verify with dummy values exported: `kamal config -c config/deploy.yml`
   exits 0, and `kamal secrets print` shows optional secrets as empty. Paste
   both outputs (dummy values only) in the PR. If either command needs SSH
   or fails for a reason outside the file, record that and move the check to
   the owner's list; do not guess.

4. **`bin/deploy`.** Bash 3.2-portable, modelled on `bin/demo-m1`'s
   pre-flight. Reads `PROSE_IMAGE`, `PROSE_ARCH`, `CUMULUS_CHECKOUT`
   (default `../cumulus`). Refuses a dirty tree. Then:
   ```
   VERSION="$(git rev-parse --short HEAD)"
   docker buildx build --platform "linux/$PROSE_ARCH" \
     --build-context cumulus="$CUMULUS" --label service=prose-swift \
     -t "$PROSE_IMAGE:$VERSION" --push .
   kamal deploy --skip-push --version "$VERSION" "$@"
   ```
   `bin/deploy setup` runs `kamal setup --skip-push …` for the first deploy
   (boots the accessory). Check: `bash -n`, and a `--dry-run` flag that
   prints both commands without running them.

5. **`bin/backup`.** Runs on the host as root from cron; needs only Docker.
   Settings from `/etc/prose-swift/backup.env` (path overridable with
   `BACKUP_ENV_FILE`): `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`, the
   repository's own credentials, and optional `MONGO_CONTAINER`
   (`prose-swift-mongo`), `MONGO_DATABASE` (`prose_swift_production`),
   `UPLOADS_VOLUME` (`prose_swift_uploads`), `RESTIC_IMAGE`.
   - `docker exec "$MONGO_CONTAINER" mongodump --archive --gzip --db "$MONGO_DATABASE" > "$STAGE/mongo.archive.gz"`;
     fail on a non-zero exit or an empty file.
   - One snapshot of both, dump first so every file a document names is
     already on disk:
     `docker run --rm --hostname prose-swift --env-file … -v "$STAGE":/backup/mongo:ro -v "$UPLOADS_VOLUME":/backup/uploads:ro "$RESTIC_IMAGE" backup /backup --tag prose-swift`.
     A repository that is a local path is bind-mounted.
   - `forget --tag prose-swift --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`.
   - Prints the snapshot id and the seconds taken; exits non-zero on any
     failure so cron mails it.
   Nothing stops or locks the app: `mongodump` reads a live server and the
   uploads are written once under random keys.

6. **`bin/restore-drill`.** Plain `docker`, so it runs the same on the host
   and locally. Inputs: the backup env file, `DRILL_IMAGE`, `DRILL_ENV_FILE`
   (the app's variables, with the real `ENCRYPTION_KEY`), `DRILL_POST_PATH`,
   `DRILL_UPLOAD_PATH`, `DRILL_SUBSCRIBER_EMAIL`.
   - Create two fresh volumes and a network made with
     `docker network create --internal`.
   - `restore latest --target` into the uploads volume and a scratch
     directory; start `mongo:8` on the fresh Mongo volume;
     `mongorestore --archive --gzip --drop` from the dump.
   - Start the image on that network. **The network is internal on
     purpose:** `serve` always runs the workers and the scheduler, and a
     restored database holds queued mail, webhook and federation jobs. With
     no route out, none of them reaches anyone. The drill also overrides
     `SENDGRID_API_KEY` with a dummy value.
   - Checks, from a curl container on the same network: `/up` is `ok`;
     `DRILL_POST_PATH` answers 200; `DRILL_UPLOAD_PATH` answers 200 and the
     script prints its SHA-256; `mongosh` finds `DRILL_SUBSCRIBER_EMAIL` in
     `subscribers`.
   - Prints `restore drill: <n>s` (bash `SECONDS`, from the first restore
     command to the last check). The EXIT trap removes the containers,
     network and volumes, by name, never by pattern.

7. **`bin/deploy-rehearsal`.** Modelled on `bin/demo-m1` (same pre-flight,
   `CUMULUS_CHECKOUT`, EXIT trap, no `timeout(1)`). Sections, each printing a
   heading and its evidence:
   1. Build the image with the `service` label.
   2. **Boot refusals.** Start `mongo:8` on a scratch network. For each of
      the eight required variables, write an env file with the other seven
      and run `docker run --rm --network … --env-file … <image> ./App routes`;
      expect a non-zero exit and the variable's name in the output. Then all
      eight and no optional variable: exit 0. (`./App routes` boots
      `configure` and exits. The variable is left out, not set empty: an
      empty `APP_URL` fails for a different reason.)
   3. **Proxy.** Run `basecamp/kamal-proxy:v0.9.2` on the network with HTTP
      and HTTPS published on two free localhost ports. Make a self-signed
      certificate for `prose.localhost` with `openssl`. Start app container
      `v1` with `--stop-timeout 30` and `TRUSTED_PROXIES` set to the scratch
      network's subnet. Run `kamal-proxy deploy` in the proxy container with
      the flags Kamal sends for this `deploy.yml` (`--target`, `--host`,
      `--tls` with the two certificate paths, `--deploy-timeout=120s`,
      `--drain-timeout=30s`, `--health-check-path=/up`, `--buffer-requests`,
      `--buffer-responses`, and no `--forward-headers`).
   4. **Checks through the proxy** (`curl -k --resolve`):
      - `curl -I http://prose.localhost:<http>/` is a 301 to `https://`.
      - `curl -kI --http2 https://…/` prints `HTTP/2 200`.
      - `/up` answers `ok`.
      - `curl -k -H 'Host: evil.example' https://…/` and the same over HTTP
        are 404, and the app's log gains no request line for them.
      - Create the first admin through `/admin/setup/new` and sign in with a
        cookie jar, sending `X-Forwarded-For: 203.0.113.9` from curl. The
        newest `sessions` document's `ipAddress` is printed and must be
        neither the proxy container's address (so the proxy sent the header
        and the app believed it) nor `203.0.113.9` (so the proxy dropped the
        client's own). Which address Docker shows for the host (the
        network's gateway, or Docker Desktop's own) was not probed; do not
        pin it. The `Set-Cookie` lines carry `Secure`.
      - From a signed-in admin page that subscribes to a stream, take the
        stream URL and run `curl -kN --max-time 40` on it. The
        `content-type: text/event-stream` header and the first keepalive
        comment (every 15 s) arrive while the request is open, and curl
        exits 28 at 40 s, past the 30 s `response_timeout`. That is "not
        buffered, not ended early".
   5. **Switch.** Start container `v2` from the same image. Run a `curl`
      loop on `/` through the proxy every 0.1 s in the background. Run
      `kamal-proxy deploy` for `v2`, then `docker stop v1`. Stop the loop.
      Print the request count, the count that were not 200 (expected 0), and
      how long the stop took. Both versions ran `db prepare` on the one
      database.
   6. **Backup and restore.** Run `db seed --allow-production`, insert one
      subscriber, then `bin/backup` against a local-path restic repository
      while a `curl` loop on `/up` runs (expected: no failure, and the app
      container's `StartedAt` unchanged). Run it a second time to exercise
      `forget`. Then `bin/restore-drill` with a seeded post, a seeded upload
      path and the subscriber. Print its time.
   Run it and commit nothing it writes. Paste the whole transcript in the PR.

8. **README "Deploy".** Keep the existing compose text as the first
   subsection and add the rest. Remove the stale last paragraph ("built from
   the request's `Host` header … does no host allow-listing"): URLs come from
   `APP_URL` (ADR 0042 decision 4).
   - **Local, production-shaped (`docker compose`)** — the current text.
   - **Production (Kamal)** — the tool and why: Prose already uses Kamal 2;
     it runs on the operator's machine and deploys any image, so the app
     gains no dependency; kamal-proxy gives TLS, the host rule and a gapless
     switch. The proxy is host infrastructure, not an app dependency: the
     app is still the image plus MongoDB (PRD goal 3). Then the first deploy
     and later deploys with `bin/deploy`, why Kamal does not build the image,
     and the variables `deploy.yml` reads.
   - **Secrets** — one table: name, purpose, required or optional, where it
     is set (`deploy.yml` `env.clear`, `.kamal/secrets`, or the host's
     `/etc/prose-swift/backup.env`). Rows: `SECRET_KEY_BASE`,
     `ENCRYPTION_KEY` (with ADR 0073's loss note and "keep it in the
     password manager with the backup password; a backup cannot be read
     without it"), `MONGO_URL`, `APP_URL`, `SENDGRID_API_KEY`, `MAIL_FROM`,
     `SENDGRID_WEBHOOK_VERIFICATION_KEY`, `WEBAUTHN_RP_ID`,
     `WEBAUTHN_ORIGIN`, `TRUSTED_PROXIES`, `STRIPE_SECRET_KEY`,
     `STRIPE_PUBLISHABLE_KEY`, `STRIPE_WEBHOOK_SECRET` (not read yet,
     cumulus#460), `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENAI_API_KEY`,
     `KAMAL_REGISTRY_PASSWORD`, `RESTIC_REPOSITORY`, `RESTIC_PASSWORD` and
     the repository's credentials. The Stripe and AI rows say "optional:
     payments or AI are off without it".
   - **TLS and hosts** — certificate by Let's Encrypt, renewed by the proxy;
     HTTP redirects; only `APP_HOST` is served (stricter than Rails'
     subdomain rule, and why); cookies are `Secure` in production whatever
     the proxy says; HTTP/2 yes; streams are not buffered; `Host`, `Date`,
     `Digest` and `Signature` pass unchanged.
   - **Storage** — `prose_swift_uploads` at `/app/storage`, originals,
     variants and the spool; why it is a named volume.
   - **Backups** — what `bin/backup` takes, the cron line, retention (7
     daily, 4 weekly, 6 monthly), that the app keeps running, that the dump
     is not a point-in-time snapshot across collections (no replica set, so
     no `--oplog`), and how to install the script on the host.
   - **Restore drill** — the commands, what it checks, why its network is
     internal, and the measured time: the local time from step 7 now, the
     host's time when the owner has run it.
   - **Deploys and downtime** — the sequence (new container, `/up` through
     the proxy, switch, drain up to 30 s, `SIGTERM` with 30 s), why two
     versions on one Mongo are safe (`db prepare` only adds indexes; ticks
     are claimed once, ADR 0040 §6), that an open admin stream can hold the
     drain for the full 30 s and reconnects by itself, and the measured
     result (local now, host later).

9. **Gates on one head**, results in the PR body: `bin/check` (macOS, Mongo
   up); `bin/linux-check --app ../prose-swift-477` run from this cumulus
   worktree (`swift:6.4-noble`); `bin/demo-m1` with `CUMULUS_CHECKOUT`
   pointing at a cumulus worktree at `origin/master`; `bin/deploy-rehearsal`.
   Open the prose-swift PR **as a draft**, with "Closes #51", the
   transcripts, the "not verified" list, and the owner's checklist copied in
   with empty result slots.

10. **Owner's manual checks** (below). The owner pastes each result into the
    PR and fills the two measured times in the README. Then the PR is marked
    ready and merged.

11. **Cumulus ledger PR, after the prose-swift PR merges.** In
    `docs/issues/m5/README.md`: tick `#477 (51-port-production-deploy)` with
    the prose-swift PR number; tick the `Session.swift` follow-up line
    (prose-swift#51); on the #473 and #474 lines replace "Mastodon manual
    check pending a public https host (#477)" with where the result is
    recorded, only if the owner ran checks 12 and 13, otherwise leave them.
    Commit this plan with it. Body: "Closes #477", the prose-swift PR, and
    that `bin/check` took the docs-only fast path.

## Owner's manual checks

Record each command's output in the prose-swift PR. `$H` is the public
domain, `$S` the server's address.

**Before the first deploy**

1. DNS: an A (and AAAA, if used) record for `$H` to `$S`. Ports 80 and 443
   open. `dig +short $H` prints `$S`.
2. Export `PROSE_HOST=$S APP_HOST=$H PROSE_IMAGE=… PROSE_REGISTRY_USER=…
   PROSE_ARCH=…` and the secrets (`openssl rand -hex 64` twice, for
   `SECRET_KEY_BASE` and `ENCRYPTION_KEY`; store both in the password
   manager). Run `bin/deploy setup`. Record the output's last lines and
   `ssh $S docker network inspect kamal -f '{{(index .IPAM.Config 0).Subnet}}'`:
   the subnet must be inside `172.16.0.0/12`. If it is not, set
   `TRUSTED_PROXIES` to it and deploy again.

**TLS, hosts, headers**

3. `curl -sI http://$H/` is a 301 to `https://$H/`. `curl -sI https://$H/`
   is `HTTP/2 200`. `curl -sv https://$H/up 2>&1 | grep -E 'issuer|expire'`
   shows Let's Encrypt and the expiry date. Renewal cannot be watched in one
   sitting: note the expiry, and check again after 60 days that it moved.
4. `curl -si -H 'Host: evil.example' https://$H/ | head -5` and
   `curl -si -H 'Host: evil.example' http://$S/ | head -5`: 404 from the
   proxy, no app page. `curl -s https://$H/up` prints `ok`.
5. Create the admin at `https://$H/admin/setup/new`, sign in, register a
   passkey and sign in with it. Then
   `ssh $S docker exec prose-swift-mongo mongosh --quiet prose_swift_production --eval 'db.sessions.find().sort({_id:-1}).limit(1).next().ipAddress'`
   prints the owner's own public address, not a `172.` one.
6. Streams: open a post's AI chat (or the membership tiers page), and in the
   browser's network panel confirm the `text/event-stream` request stays
   open for more than a minute and that the protocol column says `h2`.
   Record how long it stayed open and whether it was ever cut.

**Storage**

7. Upload a featured image in the admin and open the post: the image and a
   resized variant load. Run `kamal app boot` (or deploy again) and reload:
   both still load.

**Deploy**

8. In one terminal:
   `while :; do curl -s -o /dev/null -w '%{http_code}\n' https://$H/; sleep 0.2; done | uniq -c`.
   In another: `bin/deploy`. Record the status counts and Kamal's printed
   run time. Zero non-200 lines is the zero-downtime claim. Anything else is
   written into the README as the accepted downtime, with its length.

**Backups and the drill**

9. Create the restic repository and `/etc/prose-swift/backup.env` (mode
   600) on the server; copy `bin/backup` and `bin/restore-drill` there
   (`scp`); run `restic init` once through the image; install the cron line
   from the README. Run `bin/backup` by hand while the loop from check 8
   runs: record its output and that the loop saw only 200s. The next day,
   record `restic snapshots` showing the scheduled run.
10. Subscribe with a real address on the site. Run `bin/backup`, then
    `bin/restore-drill` on the server with that address, the post from check
    7 and its image path. Record the output and put the printed time in the
    README.
11. Mail and webhooks: confirm the subscription mail from check 10 arrived
    (SendGrid, `MAIL_FROM`). If Stripe or the SendGrid event webhook is
    configured, send each a test event from its dashboard and record the 2xx.

**Mastodon interop, owed by #473 and #474** (federation on in Admin >
Settings, with a handle)

12. #473: from a Mastodon account, search `@<user>@$H` and find it. Follow
    it: the follow shows as accepted. Reply to one of the site's posts: the
    reply appears in Admin > Comments under Pending.
13. #474: publish a post: it appears in that follower's home timeline. Edit
    the post's title or body: after the 2-minute coalescing window the
    status shows the edit. Delete (or unpublish) the post: it disappears
    from the timeline. (#474's criterion reads "a post published here
    appears in a following Mastodon account's timeline, and an edit updates
    it"; the delete is its plan's third activity.)
    Record the Mastodon instance used and a screenshot or the status URLs.
    Then say so on #473 and #474.

**Rehearsing without a host.** `bin/deploy-rehearsal` covers checks 3, 4, 5,
6, 8, 9 and 10 locally against the real kamal-proxy image with a self-signed
certificate, and a real restic repository on disk. It cannot cover Let's
Encrypt, DNS, a real registry pull, Kamal's own SSH steps, or Mastodon.

## Test Strategy

Swift Testing only; no mocked driver; `swift format` run, not hand-aligned.

**`ProductionSettingsTests` (no database)**

- `trustedProxiesFromTheEnvironment`: `configureTrustedProxies` with
  `"172.16.0.0/12, 10.0.0.5"` does not throw; unset, empty and blank do not
  throw.
- `malformedTrustedProxiesRefuseBoot`, arguments `"proxy"`, `"10.0.0.0/33"`,
  `"1.2.3"`: throws `TrustedProxiesError.invalid(entry:)` naming the entry.
- `composePassesTrustedProxiesWithoutRequiringIt`: the value is
  `${TRUSTED_PROXIES:-}` and the name is not in `required`.
- `secretKeyBaseIsRequired` and `encryptionKeyIsRequired` (D1's default):
  `Application.make(.production)`, then the public `secrets.configure()` or
  `configureEncryption()` throws
  `SecretsError.missing(variable:environment: "production")`. Each carries
  `.enabled(if:)` on the variable being absent from the process, with a
  comment saying why (no injectable seam; Vapor loads `.env`). They are
  skipped, never silently passed, where the variable is set.
- `deployPassesEveryRequiredVariable`: every name in `required` is a key
  under `env.clear` or an entry under `env.secret` in `config/deploy.yml`
  (a line scanner like `composeAppEnvironment()`; no YAML library).
- `deployMatchesCompose`: the set of app variables in `deploy.yml` equals
  the set under `services.app.environment` in `compose.yaml` plus the names
  only one side needs, listed in the test with the reason. A variable added
  to one file and forgotten in the other fails here.
- `kamalSecretsHoldNoValues`: every non-comment line of `.kamal/secrets` is
  `NAME=$…`; every `env.secret` entry has a line.
- `deployKeepsTheStopBudget`: `stop_timeout` is at least 30 and the uploads
  volume is mounted at `/app/storage`.
- `readmeListsEverySecret`: between "## Deploy" and "## Test", the README
  has a table row for each name in `required`, each optional name, and
  `TRUSTED_PROXIES`.
- Existing cases stay as they are. `required` is unchanged
  (`TRUSTED_PROXIES` is optional).
- Confirm that a test already shows boot succeeding with no Stripe key and
  no AI key (`configureStripe` and `configureIntegrationKeys` with an empty
  environment on `.production`). Add `bootsWithoutStripeOrAIKeys` here if
  none does.

**Session address (Mongo-gated, `.testDatabases`, real socket)**

- `sessionRecordsTheForwardedClient`: `app.testing(method: .running(port: 0))`
  (an in-memory request has no peer), `app.cumulus.trustedProxies` set to
  `127.0.0.1` (and `::1`), sign in with `X-Forwarded-For: 203.0.113.9`; the
  stored session's `ipAddress` is `203.0.113.9`.
- `sessionIgnoresTheHeaderFromAnUntrustedPeer`: no trusted proxies, same
  request; `ipAddress` is the loopback peer.
- Check the mutant: with `Session.init` back on `req.remoteAddress`, the
  first test fails.
- Existing tests that pin a session's `ipAddress` use in-memory requests,
  where both spellings are nil. If one changes, say why in the PR.

**Scripts (not in `bin/check`)** — `bash -n` on each; `shellcheck` if it is
installed; `bin/deploy --dry-run`; the full `bin/deploy-rehearsal` run. Its
transcript is the evidence for the boot refusals of all eight variables, the
proxy facts, the switch and the drill.

**Goldens, generators:** none touched. No existing golden or seed count
changes.

## Non-Goals

- **Any change in cumulus `Sources/`**, including public `reading:` seams
  for the secrets (D1), an app-level host check (ADR 0042 d4 declined it),
  a `serve` mode without workers, and reading `X-Forwarded-Proto`.
- **`cumulus new`'s `AppTemplate`** (`Dockerfile`, `compose.yaml`): no proxy
  or Kamal file is added to generated apps.
- **Replacing `ClientIP`** (`PostView`'s hash) with `req.clientIP`. It gives
  the same answer behind this proxy. Its `TODO(#439)` stays; file a
  prose-swift follow-up.
- **Kamal `asset_path`.** Prose sets it to bridge digested assets between
  versions. Here it would mount a volume over `/app/public/assets`, which
  also holds the manifest the server reads at boot; that interplay is
  unverified. If owner check 8 shows 404s on old asset URLs during a switch,
  file it.
- **HSTS**, Mongo authentication, a firewall recipe, IP allow-lists for
  webhook senders (ADR 0072 names it a deploy concern), CDN, monitoring,
  alerting, log shipping.
- **A second server, a separate worker container, a replica set, S3.**
- **A Stripe webhook secret in code** (cumulus#460) or any AI image code.
- **Changing `bin/demo-m1`, `bin/check`, the `Dockerfile` or the
  entrypoint.** A `HEALTHCHECK` in the image is not needed: Kamal uses the
  proxy's probe.
- **Editing any accepted ADR**, and editing #473's or #474's plans.
- **Running Kamal against anything** from the build agent's session.

## Risks

- **A drill on real data could send real mail, webhooks and federation
  activities**, because `serve` always runs the queue. The internal network
  is the whole defence; a reviewer should try to break it (does the app
  container have any other network?).
- **Building for the host's architecture.** On the owner's arm64 Mac an
  `amd64` Swift release build runs under emulation and may take very long
  (never measured). Open question 3.
- **`TRUSTED_PROXIES` wrong fails quietly**: sign-in still works, and every
  client shares one rate-limit bucket. Owner check 5 is the only detector.
- **`172.16.0.0/12` trusts every container on a default bridge network** on
  that host. Acceptable with one app and Mongo; wrong if other tenants'
  containers share the server.
- **An open admin stream delays each deploy's drain by up to 30 s**, and a
  broadcast sent by the old container in that window is missed until the
  page reloads (ADR 0071 decision 2 accepts this).
- **`mongodump` without `--oplog`** is not a point-in-time snapshot. A
  document written during the dump can name an upload the snapshot has, or
  one side of a multi-document change. Stated in the README, not solved.
- **`deploy_timeout: 120`** is a guess for `db prepare` on a large
  collection; a first deploy on an empty database takes seconds.
- **Kamal 2.13.0** arrived the day this was planned. If the owner upgrades,
  the proxy becomes v0.10.5 and the source checks above must be repeated.
- **The rehearsal mirrors Kamal's proxy flags by hand.** If
  `deploy_options` changes, the rehearsal can pass while Kamal behaves
  differently; owner checks 3 to 8 are the final word.
- **`bin/deploy-rehearsal` is long** (image build, about ten containers,
  an admin form flow and a stream in bash). Expect most of the build time to
  go here. The setup-and-sign-in flow needs the form token and cookie
  handling that `AuthTests` shows.
- **README and `configure.swift` conflicts** with parallel ports: rebase
  just before the PR; the `configure.swift` change is one call and one new
  function, away from the lists.

## Open questions for the owner

1. **Tool.** Recommended: Kamal 2.12 with kamal-proxy. Reasons: Prose
   already carries it; host refusal, redirect, HTTP/2, unbuffered streams,
   `X-Forwarded-For` and a gapless switch were all confirmed in its source;
   compose plus Caddy would give TLS and the host rule but no gapless
   switch, so deploys would need "downtime accepted in writing". Cost: Kamal
   cannot build this image (fact 2), so `bin/deploy` wraps it. Confirm.
2. **Backups.** Where do they go (any restic backend: an S3-compatible
   bucket, SFTP to a second machine, …)? Is restic acceptable, with the
   uploads as a snapshot tree and not a tarball? Is 7 daily, 4 weekly, 6
   monthly at 03:00 UTC the retention and schedule?
3. **Host.** Which provider, and is it arm64 or amd64? An arm64 host lets
   the Mac build natively.
4. **Registry.** ghcr.io (assumed), or another? Kamal's local registry
   would avoid an account but is unverified with `--skip-push`.
5. **Downtime.** If check 8 shows failed requests, is a measured gap
   acceptable in writing, or must it be zero before this closes?
6. **Hosts.** Is `APP_HOST` only acceptable, or must `www.` (or any
   subdomain) also be served? Each extra host is a `proxy.hosts` entry and a
   certificate.
7. **HSTS.** Rails sent it through `force_ssl`. Add it (an app middleware,
   a separate issue) or record it as a drop in #478's inventory?
8. **D1** (Understanding): accept image-level proof for `MONGO_URL` and
   `APP_URL`, or stop for a framework seam?
9. **Kamal version.** Stay on 2.12.0, or re-verify on 2.13.0 first?
10. **Closing order.** This plan keeps the prose-swift PR a draft until the
    host checks are in. If the host is not ready soon, should the PR merge
    on the rehearsal alone, with #477 left open for the checks?

## Complexity Assessment

high — little Swift (one function, one line, tests), but four new shell
scripts, a config for a tool whose every key had to be checked against
source, a long local rehearsal that drives a real proxy, a stream and a
backup, and a second half that only the owner can run on a real host.

## Owner decisions (2026-12-18)

Plan approved. The owner answered the open questions with "1–10 as recommended":

1. Kamal 2.12.0, wrapped by `bin/deploy`.
2. restic, with uploads as a snapshot tree; 7 daily / 4 weekly / 6 monthly at 03:00 UTC.
   The destination stays a deploy-time choice (`RESTIC_REPOSITORY` in `backup.env`); the
   build names no backend.
3. Host provider and architecture stay deploy-time choices (`PROSE_ARCH`, default amd64).
4. Registry: ghcr.io.
5. If check 8 shows a gap, the measured gap is accepted in writing in the PR.
6. `APP_HOST` only.
7. HSTS: a separate issue is filed, not built here.
8. D1: image-level proof (`bin/deploy-rehearsal`) for the env-only secrets, plus
   environment-gated `AppTests` for the ones with public calls. No framework seam.
9. Stay on Kamal 2.12.0 / kamal-proxy v0.9.2.
10. If the host isn't ready, the prose-swift PR may merge on the rehearsal and the three
    gates, with #477 left open until the owner's host checks are recorded.

## Amendment: review fixes (2026-12-18)

The review on prose-swift#81 (https://github.com/nwwatson/prose-swift/pull/81#issuecomment-7857847969)
found nothing Blocking. The owner chose "Fix all 7". The build reruns on
`issue-477-deploy`, after master be08665 was merged in (a4d7e33):

1. `bin/backup`: remove the staging volume only when this run created it (a flag set after
   `docker volume create`); `set +e` at the top of `cleanup`; correct the "running, or one
   died" message. Add a rehearsal or script-level check that a second run beside a live one
   neither deletes the live run's volume nor produces an empty snapshot.
2. IPv6: owner check 1 uses an A record only. The README says IPv6 is unverified: the
   `kamal` network is IPv4-only, so IPv6 clients may all appear as the bridge gateway. If an
   AAAA record is added, check 5 repeats with `curl -6`, and the recorded address must not be
   a `172.` one.
3. README `restic init`: give the local-path form with the `-v` bind mount, as
   `bin/deploy-rehearsal` does.
4. README and `bin/backup` header: a failure is mailed only when the server has an MTA and
   `MAILTO`. Owner check 9's next-day step reads the log or `restic snapshots`.
5. Restore drill recipe: README and check 10 list the drill env file's eight required lines,
   say mode 600, and say to delete it afterwards. They also give the command to find
   `DRILL_UPLOAD_PATH` on the server.
6. The 13 owner checks, with their exact commands, go into prose-swift's README
   ("Production (Kamal)" → "First deploy checks"), and the PR body links them.
7. `ClientIP`'s TODO points at nwwatson/prose-swift#82 (filed). The M5 ledger gets a box for
   #82.

Owner reading to confirm: `ENCRYPTION_KEY` is "backed up with the database" by keeping it in
the password manager beside the restic password, not inside the snapshot.

Confirmed by the owner (2026-12-18): the password manager is enough. `ENCRYPTION_KEY` stays
out of the snapshot; the README's Secrets table already says so, so prose-swift needs no change.

## Closing (2026-12-18)

The owner closed #477 without the host checks. The 13 checks in the README's "First deploy
checks", including the Mastodon checks owed by #473 and #474, are now tracked by #618. They run
on the production host at the end of M5, with #479.
