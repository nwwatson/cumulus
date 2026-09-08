# 0003 — Jobs and cache on MongoDB; Hotwire adopted wholesale

**Status:** accepted · 2026-09-02

CumulusQueue implements Solid-Queue-style background jobs on MongoDB (atomic
findAndModify claiming, retries, delayed + recurring jobs); the cache store is
a TTL-indexed collection. Vapor Queues + Redis rejected: it would add Redis to
every deployment for less than it costs. Deployment stays app + MongoDB.

The front end adopts Hotwire as-is: vendored Turbo + Stimulus via
importmap-style pinning, server-side turbo-stream builders, Tailwind via its
standalone CLI, Propshaft-style asset digesting. No Node in the toolchain; no
bespoke interactivity layer. Turbo only needs server-rendered HTML, which the
template layer produces anyway.
