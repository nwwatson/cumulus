# Deploying

This guide shows how to put a Cumulus app on a server of your own, with HTTPS,
and how to keep it running.

After reading this guide, you will know:

- what a server needs to run your app
- how to build the app for a server and send it there
- how to serve it over HTTPS under your own name
- how to put a new version online, and go back to the old one
- how to back up the data, and get it back

## Before you start

You need a Cumulus app that runs in containers on your own computer, as [Getting
Started](getting-started.md#run-it-in-containers) shows. You also need:

- a server with Linux that you can reach with `ssh`, at any company that rents
  one
- a domain name, such as `blog.example.com`, that you can point at the server

The examples use Ubuntu. The app, MongoDB and everything else run in containers,
so the server itself needs only Docker. This is one server, which is enough for
many sites. [Know the limits](#know-the-limits-of-one-server) says when it is
not.

> **Coming from Rails:** this does by hand what Kamal does for a Rails app. The
> image is an ordinary one that answers on port 8080 and has a health check at
> `/up`, so Kamal should be able to deploy it too. This guide does not show that.

## Know what runs on the server

There are three containers:

- **Caddy** is the only one that the internet can reach. It is a web server that
  gets a certificate for your domain by itself, answers over HTTPS and passes
  each request on to the app. Such a program is called a proxy.
- **The app** answers the requests and runs your jobs.
- **MongoDB** stores the data.

Cumulus does not speak HTTPS itself. It has to have a proxy in front, because in
production browsers send the app's cookies only over HTTPS. Without it, nobody
can sign in or send a form.

## Prepare the app

Behind a proxy, every request seems to come from the proxy. Tell the app which
address to believe, so that `req.clientIP` and `RateLimit` see the real visitor.
Add this line to `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
    app.cumulus.trustedProxies = try TrustedProxies(Environment.get("TRUSTED_PROXIES") ?? "")
    try app.cumulus.routes(Routes.self)
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
# }
#
# enum Routes: RouteDefinition {
#     static var body: some RouteContent {
#         Root(PagesController.home)
#     }
# }
```

Then make a directory `deploy` in your app, with two files. The first is
`deploy/compose.yaml`. It says what runs on the server:

```text
services:
  caddy:
    image: caddy:2
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy-data:/data
    networks:
      default:
        ipv4_address: 172.30.0.100
    logging: &logging
      driver: json-file
      options: { max-size: "10m", max-file: "5" }

  app:
    image: ${APP_IMAGE:?set APP_IMAGE}
    pull_policy: never
    restart: unless-stopped
    environment:
      MONGO_URL: mongodb://mongo:27017/blog_production
      APP_URL: https://blog.example.com
      SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE}
      TRUSTED_PROXIES: 172.30.0.100
    volumes:
      - app-storage:/app/storage
    stop_grace_period: 30s
    depends_on:
      mongo:
        condition: service_healthy
    healthcheck:
      test: ["CMD", "./bin/docker-healthcheck"]
      interval: 5s
      timeout: 15s
      retries: 3
      start_period: 10m
    logging: *logging

  mongo:
    image: mongo:8
    restart: unless-stopped
    volumes:
      - mongo-data:/data/db
    healthcheck:
      test: ["CMD", "mongosh", "--quiet", "--eval", "db.runCommand({ ping: 1 }).ok"]
      interval: 5s
      timeout: 5s
      retries: 12
    logging: *logging

networks:
  default:
    ipam:
      config:
        - subnet: 172.30.0.0/24

volumes:
  caddy-data:
  app-storage:
  mongo-data:
```

It is the `compose.yaml` of your app, with these differences:

- Only Caddy has `ports`. Nobody outside the server can reach the app or MongoDB
  directly. That matters, because this MongoDB has no password.
- `restart` starts everything again after a crash or a restart of the server.
- `APP_IMAGE` names the version of the app to run.
- Caddy has a fixed address, and the app believes only that one.
- `logging` keeps the last 50 megabytes of each log. Without it, the logs grow
  until the disk is full.

If your app needs other variables, such as `SENDGRID_API_KEY`, add them to
`environment`. [Configuring](configuring.md#set-the-environment-variables) lists
the ones a new app knows.

The second file is `deploy/Caddyfile`, the settings of Caddy:

```text
blog.example.com {
	encode
	reverse_proxy app:8080 {
		lb_try_duration 30s
	}
}
```

Write your own domain here, and in `APP_URL`. `encode` makes pages smaller on
their way to the visitor. `lb_try_duration` lets a visitor wait while the app
starts again, instead of showing an error at once.

Commit both files. There is no secret in them.

## Prepare the server

**Point your domain at the server.** Where you bought the domain, add an `A`
record with the address of the server. If the server has an IPv6 address, add it
as an `AAAA` record, or leave that record out. A wrong one keeps some visitors
away and can prevent the certificate. Check that the answer is the address of
your server:

```bash
dig +short blog.example.com
```

**Install Docker** on the server, as [Docker's own
guide](https://docs.docker.com/engine/install/ubuntu/) shows. It includes the
`docker compose` command. Then let your user run Docker without `sudo`, as [the
next page](https://docs.docker.com/engine/install/linux-postinstall/) of that
guide shows. The commands below expect it.

**Open three ports:** 22 for `ssh`, and 80 and 443 for the site. Many companies
have a firewall for this on their website. Use that one if you can: Docker opens
the ports in `compose.yaml` past Ubuntu's own firewall, `ufw`.

**Copy the two files** from your computer, to a directory `blog` on the server:

```bash
ssh you@blog.example.com mkdir -p blog
scp deploy/compose.yaml deploy/Caddyfile you@blog.example.com:blog/
```

**Make the secret key** on the server. This file stays there, and only you can
read it:

```bash
ssh you@blog.example.com
cd blog
umask 077
echo "SECRET_KEY_BASE=$(openssl rand -hex 64)" >> .env
echo "APP_IMAGE=blog:1" >> .env
```

> **Warning:** keep a copy of `.env` in a password manager. If you lose
> `SECRET_KEY_BASE`, everyone is signed out. If you lose an `ENCRYPTION_KEY`,
> what was encrypted with it is gone.

## Build the app and send it

Build on your own computer. A Swift build needs several gigabytes of memory, and
a small server may not have it.

Give each version a name of its own, here `blog:1`. Then you can go back to an
older one:

```bash
docker build --platform linux/amd64 -t blog:1 .
```

`linux/amd64` is for a server with an Intel or AMD processor. For one with an
ARM processor, write `linux/arm64`. `uname -m` on the server says `x86_64` for
the first and `aarch64` for the second. If your own computer has the other type,
such as a Mac with Apple silicon and an Intel server, the build works but takes
much longer. An ARM server avoids that.

Send it to the server:

```bash
docker save blog:1 | gzip | ssh you@blog.example.com docker load
```

This needs no account anywhere. If you have a registry, a place on the internet
that stores images, you can use `docker push` there and `docker pull` on the
server instead. Then remove the line `pull_policy: never`.

## Start it

On the server, in the directory `blog`:

```bash
docker compose up -d --wait
```

The app first creates its indexes, and then starts. The command ends when the app
answers, or with an error when it does not. Caddy gets its certificate in the
first minute. Then check from your own computer:

```bash
curl -i https://blog.example.com/up
```

The answer starts with `HTTP/2 200`. `/up` is an address in every new app, which
also asks MongoDB if it is there.

> **Warning:** if your app has sign-in from `cumulus g auth`, open `/admin` now
> and make the first user. Until you do, anyone else can.

### If it does not start

```bash
docker compose ps -a
docker compose logs app
docker compose logs caddy
```

- The last lines of the app's log name a setting that is missing or wrong, a
  migration that failed, or an index that could not be created. [Indexes,
  migrations and seeds](indexes-migrations-and-seeds.md) shows what to do about
  the last two.
- Caddy's log says why there is no certificate. Often the domain does not lead
  to this server yet, or port 80 is closed.

## Put a new version online

On your computer, run the tests, then build and send the next version:

```bash
bin/check
docker build --platform linux/amd64 -t blog:2 .
docker save blog:2 | gzip | ssh you@blog.example.com docker load
```

On the server, change `APP_IMAGE` in `.env` to `blog:2`, and start it:

```bash
docker compose up -d --wait
```

Docker stops the old version and starts the new one. In between, nothing answers
for a moment, and Caddy holds the requests until the new version is there. A
visitor sees a slow page. If a migration or a new index takes longer than 30
seconds, visitors see an error until it is done. You can [run a slow migration
first](indexes-migrations-and-seeds.md#deploy-it).

If you changed `deploy/Caddyfile`, copy it and run
`docker compose restart caddy`.

### Go back to the old version

If the new version is broken, write `blog:1` in `.env` again and run the same
command. That is why the old image is still there.

Going back changes the app and not the data. So the old version has to be able
to read what the new one wrote. Add a field in one version and use it, but
remove a field only when no version you might go back to needs it. [Indexes,
migrations and seeds](indexes-migrations-and-seeds.md) shows how to change
stored documents.

Remove images that you no longer need, or they fill the disk:

```bash
docker image rm blog:1
```

## Back up the data

A server can break, and a mistake can delete everything. Copy the data to another
place, every day.

On the server, this writes the whole database to one file:

```bash
docker compose exec -T mongo mongodump --archive --gzip --db blog_production > blog.archive.gz
```

If your app stores uploaded files, they are not in the database. Save them too:

```bash
docker compose exec -T app tar -cz -C /app storage > storage.tar.gz
```

Then copy both files away from the server. From your computer:

```bash
scp you@blog.example.com:blog/blog.archive.gz you@blog.example.com:blog/storage.tar.gz .
```

Let the server do the first part by itself, with a line in `crontab -e`. This one
runs each night at three:

```text
0 3 * * * cd ~/blog && docker compose exec -T mongo mongodump --archive --gzip --db blog_production > blog.archive.gz
```

> **Warning:** the backup holds everything your visitors told you. Keep it as
> safe as the server.

### Get the data back

A backup that nobody has tried may not work. Try yours once, on your own
computer or on a new server, before you need it.

This replaces the collections in the database with those from the backup:

```bash
docker compose stop app
docker compose exec -T mongo mongorestore --archive --gzip --drop < blog.archive.gz
docker compose run --rm -T --no-deps --entrypoint tar app -xz -C /app < storage.tar.gz
docker compose up -d --wait
```

> **Warning:** `--drop` deletes each collection before it is restored. What was
> written after the backup is lost.

## Look after the server

- **Read the log** with `docker compose logs -f app`. In production, the app
  writes only what needs attention. For more, add `LOG_LEVEL: info` to its
  `environment`.
- **Ask from outside if the site works.** Services that open an address every
  minute can send you a message when it fails. Give them `/up`.
- **Update Caddy and MongoDB** with `docker compose pull caddy mongo` and then
  `docker compose up -d --wait`. This stays within the same major version. Read
  MongoDB's own instructions before you go to the next one.
- **Update Ubuntu**, and build your app again from time to time. The image has a
  copy of Ubuntu inside, which only a new build changes. Use
  `docker build --pull` for that.
- **Run a command of the app** with
  `docker compose run --rm app ./App routes`.

## Know the limits of one server

If the server is down, so is your site. It is also down while the server itself
restarts.

If that is not enough, the first step is a MongoDB that somebody else runs. Set
`MONGO_URL` to its address and remove `mongo` from `compose.yaml`. Then the app
can run on several servers, with something in front that shares out the visitors.
Three things need care:

- Uploaded files are on one server. [Attachments](attachments.md#prepare-your-server)
  says what to do.
- A change that [Turbo](turbo.md) sends to open pages reaches only the visitors
  of the same server.
- Each server opens its own connections to MongoDB.

You can also use a company that runs containers for you. Give it your
`Dockerfile`, the variables from `compose.yaml`, port 8080 and `/up` as the
health check. It brings its own HTTPS.

## What's next

- [Indexes, migrations and seeds](indexes-migrations-and-seeds.md) shows how to
  change data when the app is already online.
- [Jobs](jobs.md#know-how-jobs-run-in-production) explains what happens to a job
  during a deploy.
- [Security](security.md#before-you-open-your-app-to-everyone) lists what to
  check before you tell people about your site.
