# __APP_NAME__

A Cumulus application.

## Setup

```
bin/setup
```

Checks the Swift toolchain, checks that MongoDB answers at `MONGO_URL` (`mongosh` ping),
says whether it found Tailwind 4 (see "Run"), runs `bin/check` (format lint,
build with tests, test), then
`swift run App db prepare` and `swift run App db seed` (see "Seeds").

MongoDB is required: the app connects at boot, in `app/config/configure.swift`.
Set `MONGO_URL` in the environment or in `.env` (copy `.env.example`; `.env`
is git-ignored). Development falls back to
`mongodb://localhost:27017/__DATABASE_NAME___development` when it is unset;
every other environment except testing refuses to boot without it. Tests
connect to `CUMULUS_TEST_MONGO_URL`, else
`mongodb://localhost:27017/__DATABASE_NAME___test` — never `MONGO_URL` — so
`swift test` needs a reachable server too.

## Generators

`cumulus g` writes models, controllers, pages and their tests, then prints
the lines to add by hand:

| Command | Writes |
| --- | --- |
| `cumulus g scaffold Post title body:text` | a model with its controller, routes, pages and tests |
| `cumulus g model Tag name:string:unique` | a model |
| `cumulus g controller Reports index` | a read-only controller, its routes, pages and tests |
| `cumulus g auth` | sign-in, sign-out and first-user setup |
| `cumulus g job SendNewsletter newsletter:references` | a background job and its test |
| `cumulus g mailer Subscriber welcome` | a mailer, its templates and its test |
| `cumulus g migration AddSlugs` | a migration, which changes stored documents once |

`cumulus g <generator> --help` lists the field types and options.

## Database indexes

Declare a model's indexes on the model (`static var indexes` in
`app/models/Note.swift`), register the model in `app.cumulus.models` in
`app/config/configure.swift`, then create them:

```
cumulus db prepare
```

or, with the app's own binary:

```
swift run App db prepare
```

`db prepare` creates every declared index the database lacks and prints one
line per index; a second run prints `nothing to do`. It first runs pending
migrations (see "Migrations"). Of the indexes it only adds, so run it at every
deploy; `bin/setup` runs it too. In development the server logs one warning at
start while a declared index is missing, naming it and this command: until then a `unique` index is
not enforced. An index whose definition changed, or that no model declares any
more, is reported but never dropped by default; `db prepare --help` lists
the options that drop indexes and when it is safe to use them. `db prepare
--check` exits 1 when anything would change, without writing.

## Migrations

A migration changes documents that are already stored, such as filling in a new
field. `cumulus g migration AddSlugs` writes `app/migrations/AddSlugs.swift` and
prints the line that lists it in `app.cumulus.migrations`. `db prepare` runs the
listed ones in order, each once per database, before it creates indexes; so the
server starts with the data its models need. `swift run App db migrate` runs them
without the indexes, for a slow one that should finish before a deploy.

## Seeds

The development data set is one function, `seeds(_:_:)` in
`app/config/seeds.swift`, registered in `app/config/configure.swift`
(`app.cumulus.seeds = seeds`). Write it with `firstOrInsert`, keyed on a
natural key, then run it:

```
cumulus db seed
```

or, with the app's own binary:

```
swift run App db seed
```

It prints one count per model in `app.cumulus.models`
(`seeded: notes 0`); a second run prints the same line. `bin/setup` runs it
after `db prepare`. It creates no indexes.

Find-or-insert never updates a stored document: after editing a seed, drop
the development database and run `db seed` again. Seeds are development
data, so `db seed` refuses a production environment and exits 1 unless
`--allow-production` is given; neither the `Dockerfile` nor
`bin/docker-entrypoint` runs it.

## Routes

Print the route table, one line per route in registration order:

```
cumulus routes
```

or, with the app's own binary:

```
swift run App routes
```

A `Resources` row shows its role (`PostsController#show`); a `Root` or `Get`
row shows the controller and where it is declared
(`PagesController (App/routes.swift:12)`), then the filters and the param
check. A non-GET row whose form-token check is off ends its filters with
`formToken: .skip` (see "Forms"). The command boots `configure`, so it
needs the database like `db prepare` does.

To let anyone read and only signed-in users write, put the filter on the
resource and name the public actions (Rails' `before_action …, except:`):

```swift
static let posts = Resources(
    index: PostsController.index, new: PostsController.new, create: PostsController.create,
    show: PostsController.show, edit: PostsController.edit, update: PostsController.update,
    destroy: PostsController.destroy
).before(RequireAuthentication(), except: .index, .show)
```

`only: .destroy` names the actions instead. A filter for every action goes
on a `Group(before:)`. `RequireAuthentication` comes from `cumulus g auth`.

## Forms

Every non-GET route in `Routes` checks a form token. A request with a
missing or wrong token gets a 422 page and the action does not run.

The token starts where `StartFormToken()` runs. Wrap every HTML page that
renders a form, or that links to one through the layout, in
`Group(before: StartFormToken())`. For a site with public forms (a
subscribe form, a comment form) that is the whole public group: a
visitor's first page then sets one session cookie, `form_token`. Keep
feeds, sitemaps, `robots.txt` and the health route outside that group:
they render no form and should set no cookie.

```swift
static var body: some RouteContent {
    Group(before: StartFormToken()) {
        root
        Resources(create: SubscriptionsController.create)
        Group(formToken: .skip) {
            Get("unsubscribe", UnsubscribesController.show)
            PostRoute("unsubscribe", UnsubscribesController.create)
        }
    }
    Get("feed.xml", FeedsController.index)
    Get("up", HealthController.show)
}
```

The layout already writes `{ context.csrfMetaTags }`. Put
`{ context.csrfTokenField }` first inside every non-GET `<form>`.

`Group(formToken: .skip) { … }` is for a request that cannot carry a
token: a webhook, or a mail provider's one-click unsubscribe POST.
Whatever is inside needs its own credential, such as a signed link. Do
not use it to make a browser form work.

Write actions in a `Resource` or `Resources` return `FormOutcome`: a
redirect, or the form again with a 422. Turbo needs that. A caller that
must get a 200 instead, such as the one-click unsubscribe POST (RFC 8058
forbids a redirect), uses `PostRoute("path", Controller.action)`. `PostRoute`
boots only inside `Group(formToken: .skip)`. If a browser form posts
there too, give it `data-turbo="false"`.

The token is a signed cookie, so `configure` must call
`try app.cumulus.secrets.configure()` before
`try app.cumulus.routes(Routes.self)`. Outside development and testing the
app then needs `SECRET_KEY_BASE`; see `.env.example` and the commented
line in `compose.yaml`.

Tests keep the check on: load the page into a `TestBrowser`
(`CumulusTesting`), then send `browser.headers` with the write.

## Deleting a record with its children

Deleting a record deletes nothing else. When a post has comments, its
controller's `destroy` deletes them too (Rails: `dependent: :delete_all`):

```swift
try await Comment.where(\.postID == post.id).deleteAll(on: req.db)
try await post.delete(on: req.db)
```

Delete the children first. There is no transaction around the two, so if the
second delete fails the post is still there, without its comments, and
deleting it again finishes the job. The other way round, a failure leaves
comments that no page can reach.

A comment saved between the two deletes stays behind, so a page that lists
comments on their own should expect a post to be missing. `deleteAll` runs no
code for each record: children that have attached files, or children of their
own, need a loop that deletes those first.

## Run

From this directory:

```
cumulus dev
```

If the shell does not find `cumulus`, install it from a Cumulus checkout:

```
git clone https://github.com/nwwatson/cumulus.git
cumulus/bin/install
```

Then open http://localhost:8080.

`cumulus dev` builds the `App` product, serves it, and watches `app/`
(templates, controllers, config — everything but `app/assets/` and
`app/javascript/`) and
`Package.swift`. Save a file and it rebuilds and restarts the server,
printing how long each build took (`built in 84.2s`, then
`rebuilt in 2.9s`). A build that fails prints the compiler's errors and
leaves the previous server running (`build failed after 1.4s — still
serving the previous build`). Ctrl-C stops everything. Jobs run inside
this server; see "Jobs".

Tailwind is optional. When `app/assets/tailwind/application.css` exists,
`cumulus dev` also runs the Tailwind standalone CLI in watch mode, writing
`app/assets/builds/tailwind.css`, which development serves at
`/assets/tailwind.css` (the layout links it with
`context.assetPath("tailwind.css")`). The file also gives headings, links,
lists, form fields and buttons plain styles, because Tailwind removes the
browser's own; change or delete them. It uses `bin/tailwindcss` if present,
else `tailwindcss` on `PATH`. The stylesheet needs Tailwind 4 or later: with
no binary, or an older one, it prints one line and carries on unstyled.
Download the standalone binary for your platform from
https://github.com/tailwindlabs/tailwindcss/releases (no Node needed) and
save it as `bin/tailwindcss` (`chmod +x` it). In production, `App assets
build` runs `tailwindcss --minify` first and fails with a message naming
`bin/tailwindcss` and `PATH` when the binary is missing or too old; the `Dockerfile`
downloads it.

## Jobs

Jobs run inside the server. `App serve` starts the job workers and the
scheduler once `app/config/configure.swift` sets `app.cumulus.queue.jobs` or
`app.cumulus.queue.recurring`, or a mail sender, `app.cumulus.mail.defaultFrom`
(workers send the mail `deliverLater` queues). A new app sets none of them and
runs none.

There is nothing else to start: `cumulus dev` runs `App serve`, and under
`docker compose` the `app` container runs the jobs. `db prepare`, `db seed`,
`routes` and `assets build` never run jobs.

A separate worker container is not supported: there is no worker-only
command in Cumulus M3.

Job lines share the server's log stream: the `cumulus dev` terminal, or
`docker compose logs app`. They look like this:

```
[ INFO ] queue: running jobs in this process, concurrency 10, polling every 1.0 seconds
[ INFO ] newsletter sent [job.attempt: 1, job.id: 6b19d85a9a23392bb91ca1e3, job.name: SendNewsletterJob]
[ INFO ] job succeeded in 12.3 ms [job.attempt: 1, job.id: 6b19d85a9a23392bb91ca1e3, job.name: SendNewsletterJob]
[ ERROR ] job failed, retrying at <time>: <error> [job.attempt: 1, job.id: …, job.name: SendNewsletterJob]
[ ERROR ] job failed: <error> [job.attempt: 5, job.id: …, job.name: SendNewsletterJob]
[ WARNING ] job SendNewsletterJob … still running at shutdown: cancelled, and released to run again without using an attempt [job.id: …, job.name: SendNewsletterJob]
```

The second line is one a job's own `perform` wrote through `job.logger`.
Every line the queue writes about a job, and every line `perform` writes
through `job.logger`, ends with the job's name and id (`job.name`,
`job.id`) and usually its attempt. The one exception is the line for a
record that cannot be decoded: the queue does not know its job, so that
line carries only `job.id`. A job that succeeds is deleted, and the
queue logs the third line for it: how long `perform` took. A job that
used all its attempts stays in the `cumulus_jobs` collection with its
`lastError`.

Production logs at `notice`, so the `INFO` lines above are hidden in the
container; set `LOG_LEVEL=info` (under `environment:` in `compose.yaml`) to
see them. Warnings and errors always show.

Every container that runs `App serve` also runs the scheduler. That is safe
with more than one: each tick is claimed once in the database, so a
recurring job is enqueued once however many app containers run. Schedules
are in UTC.

On SIGTERM (a `cumulus dev` rebuild, Ctrl-C, `docker compose stop`, a
redeploy) the workers stop taking jobs, give running jobs 8 seconds, then
cancel them and put them back to run again without using an attempt;
then the HTTP server waits up to 10 seconds for requests in flight. A
clean stop takes about 9 seconds with a job running. The worst case is
22 seconds, when MongoDB has stopped answering: 12 for the jobs to give
up, then 10 for the server. `cumulus dev` and `compose.yaml`
(`stop_grace_period: 30s`) both wait up to 30 seconds before killing, to
leave room for that. Keep that line in `compose.yaml`, and raise it by the
same amount if you raise Vapor's `shutdownTimeout`. A bare `docker stop
<container>` on a container this compose file did not create needs
`-t 30` (or `docker run --stop-timeout 30`), because Docker's own default
may be shorter than 22 seconds. A server that is killed or crashes leaves
its jobs claimed; they run again when the 60-second claim expires, and
that uses an attempt. Either way a job can run twice, so every job must be
idempotent. A rebuild
under `cumulus dev` while a job is running takes up to 8 seconds longer to
restart.

## Deploy

The production-shaped local run is the app image plus MongoDB, each with a
named volume, nothing else:

```
docker compose up
```

It builds the `Dockerfile` (a release build, `App assets build`, a runtime
image with no Swift toolchain, running as uid 1000 with `public/` read-only
to it), starts `mongo:8` on the `mongo-data` volume, and starts the app with
`MONGO_URL=mongodb://mongo:27017/__DATABASE_NAME___production` and
`APP_URL=http://localhost:8080`. Open
http://localhost:8080. `APP_URL` is the origin absolute URLs (mail links)
are built from; production refuses to boot without it, so set it to the
public origin (`https://example.com`) when you deploy. `GET /up` answers `200 ok` while MongoDB answers a
ping and `503 unavailable` when it does not (`app/controllers/HealthController.swift`),
which is the route to point a host's health probe at.

The `app` container also runs the jobs and the scheduler, and
`stop_grace_period` in `compose.yaml` gives them time to stop (see "Jobs").

The image's entrypoint (`bin/docker-entrypoint`) runs `./App db prepare`
before `./App serve`, so a deploy runs pending migrations and creates missing
indexes first; it is idempotent and never drops an index. A prepare that fails
stops the container before the server starts (see "When `db prepare` fails at start"
below). Any other command
(`docker compose run --rm app ./App routes`) skips it.

To deploy detached and have the command report the result, use:

```
docker compose up -d --wait
```

The `app` service has a `healthcheck` (`bin/docker-healthcheck`, a bash
script: the image has no `curl`) that asks `GET /up` every 5 seconds, so
`--wait` returns once `/up` answers 200. It exits 1 with `exited (1)` when
the entrypoint's prepare fails within `start_period` (10 minutes, the budget
for prepare). It exits 1 with `is unhealthy` when `/up` has not answered 200
by the end of `start_period` plus three failed probes. That covers a prepare
that is still running, a prepare that fails later, and a server that answers
503 from the start because MongoDB is down: failed probes do not count
before `start_period` ends, so none of these is reported sooner.
`unhealthy` does not stop the container: a prepare that is
still building a large index carries on and the server starts after it. If
your builds take longer than ten minutes, raise `start_period` for `app` in
`compose.override.yaml` (the file below), and pass `--wait-timeout <seconds>`
to bound how long the command waits.

To run the bare image against your own MongoDB:

```
docker build -t __APP_NAME__ .
docker run --rm --stop-timeout 30 -p 8080:8080 -e MONGO_URL=mongodb://host:27017/<database> \
  -e APP_URL=https://example.com __APP_NAME__
```

Without `MONGO_URL` the container logs `MONGO_URL is not set; the production
environment requires it` and exits 1. Without `APP_URL` boot fails with an
error naming `app.cumulus.baseURL`: production needs the origin it builds
absolute URLs from.

A new app sets no mail sender, so it sends no mail: `deliverNow` throws
`noSender` until the SendGrid block in `app/config/configure.swift` is
uncommented. Production then refuses to boot without `SENDGRID_API_KEY`
(pass it with `-e SENDGRID_API_KEY=...`, and uncomment its line in
`compose.yaml`); development keeps writing mail to `tmp/mail/`. Once the
sender is set, every environment other than development and testing refuses
to boot while `app.cumulus.mail.delivery` is `.log`, the default: the block
sets a delivery for production only, so a staging environment needs its own
line. Set `MAIL_FROM` too (`-e MAIL_FROM=...`, and its line in
`compose.yaml`): it must be a sender verified in the SendGrid account, and
the fallback, `noreply@localhost`, is refused by SendGrid.

If `Package.swift` points Cumulus at a local checkout (`cumulus new --path`),
the checkout is outside the build context. Pass it as a named context, and
name the directory `Package.swift` resolves it from (its
`.package(name: "cumulus", path: "../<dir>")` line; `../cumulus` is the
default and needs no flag), then start compose on the image you built with a
small override:

```
docker build --build-context cumulus=<checkout> --build-arg CUMULUS_PATH=../<dir> -t __APP_NAME__ .
```

```yaml
# compose.override.yaml
services:
  app:
    image: __APP_NAME__
```

```
docker compose -f compose.yaml -f compose.override.yaml up --no-build
```

The image does not terminate TLS or proxy; that is the host's job (a later
milestone).

### Uploads and images

An app that stores uploaded files calls `app.cumulus.attachments.configure`
in `app/config/configure.swift` with this root:

```swift
try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/")
```

What its deploy needs:

- **A place for the files.** Nothing to do under `docker compose`: the image
  has a `storage/` directory the app user can write, and `compose.yaml` keeps
  it on the `app-storage` volume. On another host, mount a volume at
  `/app/storage` that uid 1000 can write; without one, each deploy deletes the
  uploads. Production refuses to boot when it cannot write there.
- **`vips`, once you register image variants** (`variants:` in the call
  above). Uncomment the `libvips-tools` line in the `Dockerfile` and rebuild
  the image (`docker compose build`); production refuses to boot without it.
  In development, `brew install vips` on macOS or `apt-get install
  libvips-tools` on Ubuntu; without it, a variant shows the original image.
- **`SECRET_KEY_BASE`,** because an upload form needs a form token (see
  "Forms"). Uncomment its line in `compose.yaml` and set the variable in the
  environment or in `.env`; `openssl rand -hex 64` makes one.

Back up the `app-storage` volume with the database: documents refer to its
files. `docker compose down -v` deletes both volumes. `storage/` is
git- and docker-ignored, so files uploaded in development stay out of the
repository and the image.

### When `db prepare` fails at start

The entrypoint is `set -e`. When `./App db prepare` exits 1, the container
exits 1 and the server never starts. It exits 1 for a migration that throws
(what it wrote stays, and the next start runs it again), for a conflict (a live
index that differs from the declared one, for example in `unique` or `sparse`), for an index the
server refuses to build (a unique index over duplicate values), and when it
cannot reach MongoDB. Indexes created before the failure stay.

Plain `docker compose up -d` hides this: it exits 0 either way, `docker compose ps`
leaves the exited container out, and `/up` gets no answer. The attached
`docker compose up` prints prepare's lines and `app-1 exited with code 1`,
and keeps running with MongoDB alone. After a detached deploy, check:

```
docker compose ps -a
curl -fsS http://localhost:8080/up
docker compose logs app
```

`ps -a` shows `Exited (1)` for `app`. `/up` answers only once prepare has
succeeded and the server is listening, so it is the check to rely on. The
log holds the `conflict` or `error` line.

`docker compose up -d --wait` exits 1 when prepare fails: the `app`
service has a `healthcheck` (`bin/docker-healthcheck`), so `--wait`
does not accept the container until `/up` answers. Within the
healthcheck's `start_period` it says `container ... exited (1)`, and
the commands above show why. Past `start_period` it has already said
`container ... is unhealthy` while prepare was still running (see
"Deploy" above). At that moment `ps -a` shows `app` up and unhealthy
and the log has no `conflict` or `error` line yet; run the commands
above again once the container has exited.

To see what is pending, without writing anything:

```
docker compose run --rm app ./App db prepare --check
```

It exits 1 when anything is pending. The entrypoint does not prepare a second
time: it prepares only for `./App serve`. It prints a conflict. It does not foresee
a refused build: for duplicates it prints `would create`, and the duplicated
value is in the `error` line of the log.

Then fix the cause and redeploy with `docker compose up -d --wait`:

- A conflict: prepare's output has a summary line that says which kind.
  - `rerun with --force`: run
    `docker compose run --rm app ./App db prepare --force` by hand, never in
    a startup script. It is data-affecting: it replaces the live index with
    the declared one, so an option the declaration cannot express (a TTL, a
    partial filter) is lost with it. Before running it, read
    "Per-index lines" and "How `--force` replaces an index" in
    `<cumulus>/docs/cli/db-prepare-output.md` (what counts as a conflict;
    what `--force` does and when to stop writers first).
  - `fix the models`: two models declare the same index differently. No flag
    resolves it; change the models and deploy the new image.
- Duplicates: fix the data
  (`docker compose exec mongo mongosh __DATABASE_NAME___production`). No flag
  resolves it.

## JavaScript

Turbo and Stimulus are vendored in `vendor/javascript/` (versions and the
update procedure are in `vendor/README.md`); there is no Node and no bundler.
The importmap lives in `app/config/importmap.swift`, your code in
`app/javascript/` (`application.js` imports `@hotwired/turbo` and boots the
Stimulus controllers in `app/javascript/controllers/*_controller.js`, which
are picked up without any registration). The layout renders the map with
`{ context.importmapTags }`. In development a JavaScript edit shows on the
next reload without a rebuild.

For production, `swift run App assets build` copies every asset under
`app/assets/*` (except the Tailwind source in `app/assets/tailwind/`) to
`public/assets/` under a content-hashed name and writes
`public/assets/.manifest.json`; a production server will not start without
it. It needs no database — `MONGO_URL` may be unset — and the `Dockerfile`'s
build stage runs it, so the image carries `public/assets/`.

To serve without watching:

```
swift run App serve
```

## Test

```
bin/check
```

or, directly:

```
swift test
```
