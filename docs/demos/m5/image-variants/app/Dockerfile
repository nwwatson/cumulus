# syntax=docker/dockerfile:1
# The #438 probe's image: prose-swift's two stages (a --static-swift-stdlib
# release build on swift:6.2-noble, run on ubuntu:noble as uid 1000), with
# two runtime targets: `runtime-novips` as prose-swift ships today, and
# `runtime-vips` adding the one apt package ADR 0069 decision 1 names.
#   docker build --build-context cumulus=<checkout copy> --target runtime-vips -t cumulus-438-app-vips .
FROM scratch AS cumulus

FROM swift:6.2-noble AS build
WORKDIR /build/app
COPY . .
# Where Package.swift's `path: "../cumulus"` resolves from /build/app.
COPY --from=cumulus / /build/cumulus
# A clean build may print `Internal Error: dataCorrupted … "Corrupted JSON"`
# from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017.
# -no-whole-module-optimization: Cumulus #194, as prose-swift's Dockerfile.
# SWIFT_JOBS bounds the compiler's memory on a shared Docker VM.
ARG SWIFT_JOBS=4
RUN swift build -c release --static-swift-stdlib -Xswiftc -no-whole-module-optimization -j ${SWIFT_JOBS} --product App

FROM ubuntu:noble AS runtime-novips
# What a --static-swift-stdlib binary still needs from the OS.
RUN apt-get -q update && apt-get -q install -y --no-install-recommends ca-certificates tzdata && rm -rf /var/lib/apt/lists/*
RUN userdel ubuntu && groupadd --gid 1000 app && useradd --uid 1000 --gid 1000 --no-create-home --home-dir /app app
WORKDIR /app
COPY --from=build /build/app/.build/release/App ./App
# The attachment root: a named volume mounted here takes this directory's
# owner when first mounted.
RUN install -d -o 1000 -g 1000 /app/storage
USER 1000:1000
ENV VAPOR_ENV=production
CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]

FROM runtime-novips AS runtime-vips
USER root
# `vips` and `vipsheader` (ADR 0069 decision 1).
RUN apt-get -q update && apt-get -q install -y --no-install-recommends libvips-tools && rm -rf /var/lib/apt/lists/*
USER 1000:1000
