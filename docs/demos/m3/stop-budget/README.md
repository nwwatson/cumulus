# The generated app's stop budget (#345, M3)

With MongoDB accepting connections and never answering, and a request in
flight, does a generated app exit inside the stop timeout its own
`compose.yaml` states? ADR 0040 §7 sizes the budget: the queue's stop (2 + 8 +
2 = 12 seconds at worst) plus Vapor's HTTP server waiting up to
`shutdownTimeout` (10 seconds) for requests in flight, 22 seconds, inside a
30-second `stop_grace_period`. The answer below comes from one real run of
[`probe`](probe). Its output, unedited, is [`transcript.txt`](transcript.txt).
Where this file and the transcript disagree, the transcript is right.

The recorded run's exact command line, from the repository root, with the
edits staged:

```
docs/demos/m3/stop-budget/probe > docs/demos/m3/stop-budget/transcript.txt 2>&1
```

It needs Docker with `docker compose`, `git`, `tar` and `python3`, a Swift
toolchain for the generator, and about 10 minutes (a cold image build adds
about 4). It never builds in the checkout: the repository is `git archive`d
from the index into a scratch directory.

What the run shows (Docker Desktop 29.8.2, macOS arm64, `mongo:8`; MongoDB
silenced with `docker pause`):

| Scenario | Stop | Took | Exit |
|---|---|---|---|
| P0 | `Config.StopTimeout` of the generated app | 30 | |
| P1 control, MongoDB healthy | `docker compose stop app` | 0.21 s | 0 |
| P2 MongoDB silent, health check only | `docker compose stop app` | 10.25 s | 0 |
| P3 silent, scheduler pass and a held `/up` in flight (three runs) | `docker compose stop app` | 22.33, 22.32, 22.32 s | 0 |
| P4 P3's setup, the old 15-second timeout | `docker stop -t 15` | 15.21 s | 137 |

Each P3 run logs the three give-up lines: the scheduler at 2 seconds, the
worker at 12, `Could not stop HTTP server: Abort.500: Server stop took too
long.` at 22. P4 is the negative control: the 15 seconds this change
replaces kill the app.

What it does not show: Linux Docker (the numbers are Docker Desktop on
macOS); a loaded host (30 seconds leaves about 8 seconds above the measured
22.3); an app that raises `shutdownTimeout` (it must raise the stop timeout
by the same amount, ADR 0040 §7); a healthy stack with a slow request and a
slow job (arithmetic, not probed). The worst case needs SIGTERM within about
8 seconds of MongoDB going silent: later, the driver's 30-second query
timeout ends the requests first and the stop is shorter.
