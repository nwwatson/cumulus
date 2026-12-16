---
name: cumulus-streaming-response-facts
description: Probed Vapor 4.122.1 facts for long-lived (SSE/streamed) responses — closed-peer write failure, 10 s shutdown cost of an open stream, in-memory tester method, thrown body closures, lifecycle shutdown order vs registration, lazy storage races; plus the scratch probe recipe
metadata:
  type: project
---

Probed 2026-12-16 planning #440 (ADR 0071, SSE broadcasts) with a scratch package depending
only on Vapor `exact: "4.122.1"`, macOS Swift 6.4.4 and `swift:6.2-noble` (6.2.4) on the
container's native filesystem.

- **Closed peer:** with `Response.Body(managedAsyncStream:)` on a real socket, the first
  `writer.write(.buffer)` after the client closed throws `ChannelError.ioOnClosedChannel`
  ("I/O on closed channel") immediately, on both platforms, whether the server was writing
  every 500 ms or had been idle 3 s.
- **Open stream at shutdown:** one connected client makes `asyncShutdown()` take 10.00 s and log
  `Could not stop HTTP server: Abort.500: Server stop took too long.`; the body keeps writing
  successfully meanwhile. Anything long-lived must be ended by a lifecycle handler.
- **In-memory tester:** `app.testing().test(.GET, …)` in a child task returns status, headers and
  the whole body once the body closure returns. A subscriber registered inside the body closure
  is visible after ~2,000 `Task.yield()` spins. No port, no sleep.
- **A throwing body closure** becomes `.error`: the in-memory `test()` throws that error, and on
  a socket it fires `ChannelShouldQuiesceEvent`. Streamed bodies should return, not throw.
- **Lifecycle handlers shut down in reverse registration order**, so "handler A calls X last" is
  not enough when another target's handler may be registered later; use a storage flag the
  dependent target sets, not registration order.
- **`application.storage[K.self] = v` is a whole-storage read-modify-write** (each half locked):
  memory-safe, but concurrent runtime writes can lose updates. Create shared state at configure
  time (`routes(_:)` is "the one call every app makes"); lazy fallback under
  `application.locks.lock(for:)`.
- **Probe recipe:** cold build of the scratch package 2 m 53 s on macOS, 76 s for the executable
  in the container (plus resolve). Raw client: `exec 3<>/dev/tcp/127.0.0.1/PORT; printf 'GET …' >&3;
  sleep N; exec 3<&- 3>&-` works in macOS bash and the container. `fflush(stdout)` does not
  compile on Linux in Swift 6 mode (`stdout` is not concurrency-safe); write to
  `FileHandle.standardError` instead. Mount sources read-only and `cp -R` into the container.
- `AsyncStream.Continuation.yield` answers `.terminated` once the stream value was dropped, so an
  overflow probe must keep the stream alive.

**Why:** these decide the shape of any streamed endpoint (M5 broadcasts, later LLM streaming)
and none is visible from the ADR text alone.

**How to apply:** cite for #466 (AI chunks), #477 (proxy and deploy stop budget), and any plan
that adds a lifecycle handler in a target other than CumulusCore. Related:
[[cumulus-csrf-and-turbo-facts]], [[cumulus-queue-facts]], [[cumulus-vapor-http-and-boot-facts]].

Planning pattern that worked for #440: list each place the ADR is silent as a numbered "gap" in
ADR Coverage with the narrowest choice (`package` over public, the ADR's literal spelling over
house style) instead of designing API; split an ADR test name in two when half of it cannot run
after `asyncShutdown()`, and say so.
