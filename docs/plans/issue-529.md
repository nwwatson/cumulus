# Issue #529: Gap: a generated app logs every boot refusal twice (Vapor's execute() already reports it)

## Understanding

A generated app that refuses to boot prints the refusal twice at `warning`.
The cause is as the issue says, and was re-read in the Vapor checkout
(4.122.1, `.build/checkouts/vapor/Sources/Vapor/Application.swift`):

- `Application.execute()` (lines 203-210) wraps its whole body in
  `do { … } catch { self.logger.report(error: error); throw error }`.
- The template's `Entrypoint`
  (`Sources/cumulus/AppTemplate/app/Entrypoint.swift`, the second `do`/`catch`)
  calls `app.logger.report(error: error)` again on the same logger, then
  `asyncShutdown()` and `exit(1)`.

The issue offers two fixes. **This plan takes the first: delete the second
`report` and keep the shutdown and `exit(1)`.** The reasons are recorded
here because the choice was checked path by path.

**Every error that reaches the template's second `catch` has already been
logged by Vapor, exactly once.** The `do` block holds one statement,
`try await app.execute()`, and `execute()` has no statement outside its own
`do`/`catch`. What runs inside it:

| Where the error comes from | Inside `execute()`'s `do`? | Lines logged today | After the fix |
|---|---|---|---|
| `startup()` → `asyncBoot()`: a `LifecycleHandler` refusing (`BaseURLBootHandler`, `LogDeliveryBootHandler`, `AttachmentBootHandler`, `AssetBootHandler`, `QueueBootHandler`) | yes (`Application.swift:232-233`) | 2 | 1 |
| `startup()` → `console.run(…)`: a bad flag, an unknown command, or a command that throws (`serve` cannot bind its port, `routes`, an app command). ConsoleKit's async `run` (`console-kit/…/Base/Console+Run.swift:72-93`) catches nothing | yes | 2 | 1 |
| `running?.onStop.get()`: the server stopping with an error | yes | 2 | 1 |

Paths that never reach the second `catch`, and so do not change:

- `configure(app)` throwing (a missing `MONGO_URL`, the SendGrid block's
  `ConfigurationMissing`). It runs before `execute()`, Vapor does not see
  it, and the template's **first** `catch` logs it once. That `report` stays.
- `Environment.detect()`, `LoggingSystem.bootstrap`, `Application.make`
  throwing: they escape `main` before either `catch`. Unchanged, out of scope.
- `db prepare` and `db seed` failures: those commands call `exit(_:)`
  themselves (`Sources/CumulusData/DatabaseCommands.swift`).
- The last `try await app.asyncShutdown()` after a clean run.

**Why not "replace both with one `critical` line".** The first of the two
lines is written inside Vapor's `execute()`; the template cannot remove it.
A `critical` line in the template would be a second line, which is the
fault. Getting one `critical` line would mean not calling `execute()` at
all (calling `startup()` and waiting on the server by hand), which is a
larger change than the issue asks for. So the level stays `warning`:
`Logger.report(error:)` (`Vapor/Logging/Logger+Report.swift`) logs every
error that is not a `DebuggableError` at `warning`, an `AbortError` included.

**On the gap-issue rule (name a Prose source file).** This gap is not a
port of Rails behaviour. It was found by #438's container probe, and the
issue names the files that matter: the template `Entrypoint` and Vapor's
`Application.swift`. No Rails file applies.

**Where the block is quoted.** Checked by grep over `Sources`, `Tests`,
`docs/adr`, `docs/demos`, `.claude/skills` and the READMEs:

- No test or golden in `Tests/CumulusCLITests` pins the `Entrypoint` text.
  `NewCommandTests.swift` only lists `app/Entrypoint.swift` in
  `generatedTree`.
- `docs/demos/m5/image-variants/app/Sources/App/Entrypoint.swift` is a
  byte-for-byte copy of the template, and
  `docs/demos/m5/image-variants/README.md` (lines 91, 96-97) and
  `docs/adr/0084-…md` (line 253) say the text "appears twice; see #529".
  These are records of a probe run. They stay as they are.
- `docs/demos/m3/queue-claiming/app/Sources/App/Entrypoint.swift` is an
  older shape with no second `catch`. Not affected.
- The comments in `Sources/CumulusData/DatabaseCommands.swift` (lines 63-73,
  125-128) and `docs/adr/0025-seeds.md` (line 114) say the entrypoint
  catches an error from `app.execute()` and exits 1. Still true.
- `Sources/cumulus/AppTemplate/README.md` and the `Dockerfile` quote the
  `MONGO_URL is not set` line, which is the `configure` path. Still true.

## Milestone

M5 (epic #22). The need: prose-swift's production deploy (#479). The deploy
log is where the operator reads why a container exited 1, and #438's probe
(`docs/demos/m5/image-variants/`, A5d) showed each refusal doubled there.

## ADR Coverage

No new API surface. The change is to generated app code, not to a
framework type. ADR 0042 decision 4 and ADR 0052 decide *that* a boot check
refuses; neither says how many lines the entrypoint logs, so neither needs
a pointer. ADR 0084 line 253 mentions the double line as a probe result and
is not edited (an accepted ADR's record of a run is left alone, per
`docs/adr/README.md`).

## Files to Touch

- `Sources/cumulus/AppTemplate/app/Entrypoint.swift` — in the second
  `catch`, delete `app.logger.report(error: error)` and rewrite the comment
  to say why nothing is logged there.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one new ungated test on
  the generated `Entrypoint` text; exactly-once assertions added to the two
  gated helpers that already run a refusing generated app.
- `docs/issues/m5/README.md` — tick `#529` (line 458) and add a box under
  it for the prose-swift follow-up.

## Order of Operations

1. Edit the template. The second block becomes:

   ```swift
           do {
               try await app.execute()
           } catch {
               // A boot check that refuses (a missing APP_URL, a `.log` mail
               // delivery once a sender is set) throws here. Vapor's
               // `execute()` logged the error before rethrowing it, so it is
               // not logged again (#529). Shut down and exit as above, or
               // Vapor traps on an application never shut down.
               try? await app.asyncShutdown()
               exit(1)
           }
   ```

   Leave the first `catch` (around `configure(app)`) exactly as it is. A
   `catch` that does not use `error` compiles without a warning.

2. Add the ungated test to the `NewCommandTests` suite, beside
   `dockerfileRunsAsNonRootWithAnEntrypoint`, in the same idiom
   (`Self.withTemporaryDirectory`, `AppGenerator(destination:appName:
   cumulusDependency: .path("../cumulus")).generate()`, read
   `app/Entrypoint.swift`). Name: `"the entrypoint logs a configure error
   itself and leaves an execute error to Vapor"`. It:
   - drops comment lines (trimmed prefix `//`) first, so the wording of a
     comment cannot pass or fail it;
   - splits the rest on `try await app.execute()` and `#require`s two parts;
   - before the split: `app.logger.report(error: error)` occurs exactly once
     (the `configure` path keeps its line);
   - after the split: no `report(error`, and `try? await app.asyncShutdown()`
     comes before `exit(1)`.

   Count with `text.components(separatedBy: needle).count - 1`.

3. Add the behaviour pins to the gated run (`generatedAppBuildsAndServesThePage`):
   - in `sendGridBootInGeneratedApp`, on `noBaseURL.output`: the count of
     `"app.cumulus.baseURL is not set"` is 1. Use that exact needle:
     `BaseURLError`'s text names `app.cumulus.baseURL` twice in one line, so
     the bare setting name would count 2 per line.
   - in the same helper, on `staging.output`: the count of
     `"app.cumulus.mail.delivery is .log"` is 1 (the bare setting name also
     appears twice in that text).
   - in `missingMongoURLFailsCleanly`, on `result.output`: the count of
     `"MONGO_URL is not set; the production environment requires it"` is 1.
     This is the control for the `configure` path: it passes today and must
     keep passing, which proves the first `report` was not removed.

   Update the doc comment on `sendGridBootInGeneratedApp` to say the refusal
   is logged once.

4. Tick `#529` in `docs/issues/m5/README.md` and add, under it:
   `- [ ] prose-swift: drop the second report in app/Entrypoint.swift (follows #529)`
   with the prose-swift issue number once filed (step 6).

5. Run `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (needs MongoDB on localhost for the steps that carry the two new
   execute-path assertions; without it only the `MONGO_URL` control runs).
   State both results in the PR body.

6. File the follow-up in `nwwatson/prose-swift`: its `app/Entrypoint.swift`
   has the same second `catch` with `app.logger.report(error: error)`
   (seen on its `origin/master`). The change there is the same one-line
   deletion. It is a separate repo and a separate PR; it is not part of this
   one. prose-swift is never regenerated, so it does not pick the fix up by
   itself.

## Test Strategy

- **Ungated, `NewCommandTests`** (step 2): pins the template text. It fails
  if the second `report` comes back, and fails if someone removes the first.
- **Gated generate-then-build, `NewCommandTests.generatedAppBuildsAndServesThePage`**
  (step 3), run with `CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests`: the built app is run with a boot refusal and the refusal
  text is counted. Before the fix the two execute-path counts are 2, so the
  assertions fail on the old template; after it they are 1. The existing
  assertions beside them (`status == 1`, no `Fatal error`, no `Assertion
  failed`) already prove the shutdown and exit are still there.
- No existing test or golden changes meaning. No template-compiler golden,
  no ODM test.
- The container check named in the issue (the #438 probe's A5d) is not
  rerun: the gated test covers the same fact on the same binary without
  Docker. Nothing here is Linux-specific.

## Non-Goals

- Do not raise the level to `error` or `critical`, and do not add a line of
  the template's own. See Understanding: that would be a second line.
- Do not replace `app.execute()` with `startup()` plus a hand-written wait.
- Do not touch the first `catch` around `configure(app)`.
- Do not make errors thrown before `configure` (`Environment.detect`,
  `Application.make`) exit cleanly. They trap today; that is another issue
  if anyone wants it.
- Do not edit `docs/demos/m5/image-variants/` (its `Entrypoint.swift` copy
  or README) or ADR 0084. They record what the probe saw.
- Do not edit prose-swift in this PR.
- Do not change `DatabaseCommands.swift`; its comments stay true.

## Risks

- **A Vapor upgrade could stop `execute()` from logging.** Then an
  execute-path refusal would exit 1 with no line at all. The gated count
  assertions (`== 1`, not `<= 1`) catch that on the next generator-build
  run. The ungated test does not, so the gated run matters after a Vapor
  bump.
- Apps generated before this change keep the double line until edited by
  hand. Only prose-swift is known; step 6 tracks it.
- The gated assertions on the execute path need MongoDB; a run without it
  proves only the template text and the `configure` control.

## Complexity Assessment

low — one deleted line in a template, one text test and three count
assertions in an existing gated test; the only real work was proving that
no path loses its log line.
