# syntax=docker/dockerfile:1
FROM swift:6.2-noble AS build
WORKDIR /build

COPY . .
# A clean build may print `Internal Error: dataCorrupted … "Corrupted
# JSON"` from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017.
RUN swift build -c release --static-swift-stdlib --product App
# Digests app/assets/* into public/assets/ and writes its manifest, which a
# production server requires. Needs no MONGO_URL: the assets command skips
# the database connect (Cumulus ADR 0018).
RUN .build/release/App assets build

FROM ubuntu:noble
WORKDIR /app

COPY --from=build /build/.build/release/App ./App
COPY --from=build /build/public ./public

EXPOSE 8080
CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
