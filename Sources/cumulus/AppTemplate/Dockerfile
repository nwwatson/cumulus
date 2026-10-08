# syntax=docker/dockerfile:1
FROM swift:6.2-noble AS build
WORKDIR /build

COPY . .
# The Tailwind standalone CLI for `App assets build` (Cumulus ADR 0011
# decision 6). ADD, not curl: the swift image ships neither curl nor wget.
# Tailwind names the amd64 build "x64".
ARG TAILWINDCSS_VERSION=4.1.18
ARG TARGETARCH
ADD --chmod=755 https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss
# A clean build may print `Internal Error: dataCorrupted … "Corrupted
# JSON"` from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017.
RUN swift build -c release --static-swift-stdlib --product App
# Builds Tailwind (--minify), then digests app/assets/*, app/javascript and
# vendor/javascript into public/assets/ and writes its manifest, which a
# production server requires. Needs no MONGO_URL: the assets command skips
# the database connect (Cumulus ADR 0018).
RUN .build/release/App assets build

FROM ubuntu:noble
WORKDIR /app

COPY --from=build /build/.build/release/App ./App
COPY --from=build /build/public ./public

EXPOSE 8080
CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
