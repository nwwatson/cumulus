# syntax=docker/dockerfile:1
# Production image. Rails analogue: the generated Rails Dockerfile plus
# bin/docker-entrypoint — without Thruster or any proxy; TLS is the host's.
# Run it with MONGO_URL set (see compose.yaml and the README's "Deploy").

# An empty stage so `COPY --from=cumulus` below is a no-op for an app whose
# Package.swift pins Cumulus by git. An app that uses a `path:` dependency
# (`cumulus new --path`) passes the checkout, and the path its Package.swift
# names (`.package(name: "cumulus", path: "../<dir>")`) when that is not
# ../cumulus:
#   docker build --build-context cumulus=<checkout> \
#     --build-arg CUMULUS_PATH=../<dir> .
FROM scratch AS cumulus

FROM swift:6.4-noble AS build
WORKDIR /build

COPY . .
# Where Package.swift's `path:` dependency resolves from /build.
ARG CUMULUS_PATH=../cumulus
COPY --from=cumulus / /build/${CUMULUS_PATH}
# The Tailwind standalone CLI for `App assets build` (Cumulus ADR 0011
# decision 6). ADD, not curl: the swift image ships neither curl nor wget.
# Tailwind names the amd64 build "x64".
ARG TAILWINDCSS_VERSION=4.1.18
ARG TARGETARCH
ADD --chmod=755 https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss
# The release's sha256sums.txt, copied here so a replaced asset fails the
# build. Bump both with TAILWINDCSS_VERSION.
ARG TAILWINDCSS_SHA256_X64=737becf8d4ad1115ea98df69fa94026d402ca8feb91306a035b5b004167da8dd
ARG TAILWINDCSS_SHA256_ARM64=7a7702db6c93718a9b6655d455304edda18600f5a4f195242342ed3b5b70ebe8
RUN case "$TARGETARCH" in amd64) sum="$TAILWINDCSS_SHA256_X64" ;; arm64) sum="$TAILWINDCSS_SHA256_ARM64" ;; *) echo "no tailwindcss checksum for $TARGETARCH" >&2; exit 1 ;; esac && echo "$sum  bin/tailwindcss" | sha256sum -c -
# A clean build may print `Internal Error: dataCorrupted … "Corrupted
# JSON"` from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017.
# A plain whole-module release build. Swift 6.2's workaround for Cumulus
# #194 (`-Xswiftc -no-whole-module-optimization`) breaks a swift:6.4-noble
# release build, and 6.4 builds #194's route shape without it (#593).
RUN swift build -c release --static-swift-stdlib --product App
# Builds Tailwind (--minify), then digests app/assets/*, app/javascript and
# vendor/javascript into public/assets/ and writes its manifest, which a
# production server requires. Needs no MONGO_URL: the assets command skips
# the database connect (Cumulus ADR 0018).
RUN .build/release/App assets build

FROM ubuntu:noble
# What a --static-swift-stdlib binary still needs from the OS: TLS trust
# roots (for a TLS MONGO_URL) and zone data.
RUN apt-get -q update && apt-get -q install -y --no-install-recommends ca-certificates tzdata && rm -rf /var/lib/apt/lists/*
# uid 1000 is the stock `ubuntu` user (in the sudo group) on this base image;
# remove it so the app runs as an unprivileged user of its own.
RUN userdel ubuntu && groupadd --gid 1000 app && useradd --uid 1000 --gid 1000 --no-create-home --home-dir /app app
# Resizes uploaded images. Uncomment once configure.swift registers image
# variants (`attachments.configure(root:variants:)`): production then refuses
# to boot without the `vips` command. Adds about 240 MB. See the README's
# "Uploads and images".
# RUN apt-get -q update && apt-get -q install -y --no-install-recommends libvips-tools && rm -rf /var/lib/apt/lists/*
WORKDIR /app
# Uploaded files, the only directory the app user can write. compose.yaml
# mounts a named volume here; a new volume takes this directory's owner, so
# create it before anything mounts it.
RUN install -d -o app -g app storage

COPY --from=build /build/.build/release/App ./App
# Like Rails' bin/docker-entrypoint: runs `db prepare` before the server.
COPY --from=build --chmod=755 /build/bin/docker-entrypoint ./bin/docker-entrypoint
# compose.yaml's `app` healthcheck runs this: bash only, no curl in the image.
COPY --from=build --chmod=755 /build/bin/docker-healthcheck ./bin/docker-healthcheck
COPY --from=build /build/public ./public
# The licenses of the JavaScript in public/assets/, which must travel with
# every copy of it. Outside public/, so it is not served.
COPY --from=build /build/vendor/THIRD_PARTY_NOTICES.md ./vendor/THIRD_PARTY_NOTICES.md

# Vapor reads VAPOR_ENV when --env is absent, so one-off commands
# (`docker compose run app ./App routes`) are production too.
ENV VAPOR_ENV=production
# MONGO_URL is passed at run time (-e, compose, the host's secrets), never
# baked into the image. Without it the container exits 1 and logs
# "MONGO_URL is not set; the production environment requires it".

# Files stay root-owned: the app user can read public/ and cannot write it.
USER 1000:1000
EXPOSE 8080
# `--env production` below repeats ENV VAPOR_ENV on purpose: the server then
# stays production even if a deploy overrides the ENV.
ENTRYPOINT ["./bin/docker-entrypoint"]
CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
