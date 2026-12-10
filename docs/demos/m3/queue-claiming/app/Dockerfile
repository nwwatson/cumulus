# syntax=docker/dockerfile:1
# The #305 probe's worker image: the generated app's Dockerfile cut to one
# stage — no Tailwind, no assets, no runtime stage, a debug build (this is
# not a throughput probe). The probe passes the checkout as a build context:
#   docker build --build-context cumulus=<checkout copy> -t cumulus-305-probe .
FROM scratch AS cumulus

FROM swift:6.2-noble
WORKDIR /build/app
COPY . .
# Where Package.swift's `path: "../cumulus"` resolves from /build/app.
COPY --from=cumulus / /build/cumulus
# A clean build may print `Internal Error: dataCorrupted … "Corrupted JSON"`
# from Cumulus's model-macro plugin. Harmless; see Cumulus ADR 0017.
RUN swift build --product App
ENV VAPOR_ENV=production
# Exec form: the app is PID 1 and receives docker stop's SIGTERM itself.
CMD ["./.build/debug/App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
