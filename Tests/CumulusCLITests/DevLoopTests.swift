import Testing

@testable import cumulus_cli

// The string literals pinned below are the `cumulus dev` output contract
// documented in `docs/cli/dev-output.md`; change the doc and these pins
// together.
@Suite("cumulus dev loop")
struct DevLoopTests {
    @Test("start prints and starts the first build")
    func startStartsTheFirstBuild() {
        var loop = DevLoop()
        #expect(loop.start() == [.print("building App…"), .startBuild])
        #expect(loop.phase == .building)
    }

    @Test("a change followed by a quiet tick starts one build")
    func changeThenQuietTickStartsOneBuild() {
        var loop = DevLoop()
        let effects = [
            loop.handle(.tick(changes: ["app/a.swift"])),
            loop.handle(.tick(changes: [])),
        ]
        #expect(effects == [[], [.startBuild]])
    }

    @Test("a burst of changes across ticks starts one build")
    func burstStartsOneBuild() {
        var loop = DevLoop()
        let effects = [
            loop.handle(.tick(changes: ["app/a.swift"])),
            loop.handle(.tick(changes: ["app/b.swift"])),
            loop.handle(.tick(changes: ["app/c.swift"])),
            loop.handle(.tick(changes: [])),
        ]
        #expect(effects == [[], [], [], [.startBuild]])
    }

    @Test("changes during a build queue exactly one more build")
    func changesDuringABuildQueueOneMoreBuild() {
        var loop = Self.serving()
        #expect(loop.handle(.tick(changes: ["app/a.swift"])) == [])
        #expect(loop.handle(.tick(changes: [])) == [.startBuild])
        #expect(loop.handle(.tick(changes: ["app/b.swift"])) == [])
        #expect(loop.handle(.tick(changes: ["app/c.swift"])) == [])
        #expect(loop.handle(.tick(changes: [])) == [])

        let finished = loop.handle(.buildFinished(succeeded: true, duration: .seconds(2)))
        #expect(finished.contains(.restartServer(generation: 2)))

        #expect(loop.handle(.tick(changes: [])) == [.startBuild])
        #expect(loop.handle(.tick(changes: [])) == [])
    }

    @Test("a failed build keeps the previous server")
    func failedBuildKeepsThePreviousServer() {
        var loop = Self.serving()
        _ = loop.handle(.tick(changes: ["app/a.swift"]))
        _ = loop.handle(.tick(changes: []))

        let effects = loop.handle(.buildFinished(succeeded: false, duration: .milliseconds(1_500)))

        #expect(effects == [.print("build failed after 1.5s — still serving the previous build")])
        #expect(loop.phase == .serving)
    }

    @Test("a failed first build serves nothing and says so")
    func failedFirstBuildServesNothing() {
        var loop = DevLoop()
        _ = loop.start()

        let effects = loop.handle(.buildFinished(succeeded: false, duration: .milliseconds(3_000)))

        #expect(
            effects == [.print("build failed after 3.0s — nothing to serve yet; save a change to rebuild")])
        #expect(loop.phase == .failed)

        // The next successful build is the first one that serves.
        _ = loop.handle(.tick(changes: ["app/a.swift"]))
        #expect(loop.handle(.tick(changes: [])) == [.startBuild])
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .milliseconds(4_000)))
                == [.print("built in 4.0s"), .restartServer(generation: 1)])
    }

    @Test("the duration is printed every cycle")
    func durationIsPrintedEveryCycle() {
        var loop = DevLoop()
        _ = loop.start()
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .seconds(84.2)))
                == [.print("built in 84.2s"), .restartServer(generation: 1)])

        _ = loop.handle(.tick(changes: ["app/views/pages/home.html"]))
        _ = loop.handle(.tick(changes: []))
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .milliseconds(2_900)))
                == [.print("rebuilt in 2.9s"), .restartServer(generation: 2)])

        _ = loop.handle(.tick(changes: ["app/views/pages/home.html"]))
        _ = loop.handle(.tick(changes: []))
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .milliseconds(349)))
                == [.print("rebuilt in 0.3s"), .restartServer(generation: 3)])
    }

    @Test("a server exit is reported and waits for a change")
    func serverExitIsReportedAndWaits() {
        var loop = Self.serving()

        #expect(
            loop.handle(.serverExited(generation: 1, status: 1))
                == [.print("server exited (status 1); waiting for a change to rebuild")])
        #expect(loop.handle(.tick(changes: [])) == [])
        #expect(loop.handle(.tick(changes: ["app/a.swift"])) == [])
        #expect(loop.handle(.tick(changes: [])) == [.startBuild])

        // With no server left, a failed build has nothing to keep serving.
        let failed = loop.handle(.buildFinished(succeeded: false, duration: .seconds(1)))
        #expect(
            failed == [.print("build failed after 1.0s — nothing to serve yet; save a change to rebuild")])
    }

    @Test("shutdown stops children and ends the loop")
    func shutdownStopsChildrenAndEnds() {
        var loop = Self.serving()

        #expect(loop.handle(.shutdownRequested) == [.stopChildren])
        #expect(loop.isFinished)

        #expect(loop.handle(.tick(changes: ["app/a.swift"])) == [])
        #expect(loop.handle(.tick(changes: [])) == [])
        #expect(loop.handle(.buildFinished(succeeded: true, duration: .seconds(1))) == [])
        #expect(loop.handle(.serverExited(generation: 1, status: 0)) == [])
        #expect(loop.handle(.shutdownRequested) == [])
    }

    @Test("an exit of a replaced server is ignored")
    func replacedServerExitIsIgnored() {
        var loop = Self.serving()
        _ = loop.handle(.tick(changes: ["app/a.swift"]))
        _ = loop.handle(.tick(changes: []))

        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .seconds(2)))
                == [.print("rebuilt in 2.0s"), .restartServer(generation: 2)])

        // The generation-1 server is the one the runner just replaced.
        #expect(loop.handle(.serverExited(generation: 1, status: 15)) == [])
        #expect(loop.phase == .serving)

        #expect(
            loop.handle(.serverExited(generation: 2, status: 1))
                == [.print("server exited (status 1); waiting for a change to rebuild")])
    }

    @Test("a taken port is named instead of the exit status, and a change still rebuilds")
    func takenPortIsNamed() {
        var loop = Self.serving()

        #expect(
            loop.handle(.serverExited(generation: 1, status: 1, takenPort: 8080))
                == [
                    .print(
                        "port 8080 is in use by another program, so the app did not start — "
                            + "stop that program, then run `cumulus dev` again")
                ])
        #expect(loop.phase == .idle)
        #expect(loop.handle(.tick(changes: ["app/a.swift"])) == [])
        #expect(loop.handle(.tick(changes: [])) == [.startBuild])
    }

    /// A loop whose first build succeeded and whose server is up.
    private static func serving() -> DevLoop {
        var loop = DevLoop()
        _ = loop.start()
        _ = loop.handle(.buildFinished(succeeded: true, duration: .seconds(10)))
        return loop
    }
}
