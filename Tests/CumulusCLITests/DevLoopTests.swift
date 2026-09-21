import Testing

@testable import cumulus_cli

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
        #expect(finished.contains(.restartServer))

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
        #expect(!effects.contains(.restartServer))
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
                == [.print("built in 4.0s"), .restartServer])
    }

    @Test("the duration is printed every cycle")
    func durationIsPrintedEveryCycle() {
        var loop = DevLoop()
        _ = loop.start()
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .seconds(84.2)))
                == [.print("built in 84.2s"), .restartServer])

        _ = loop.handle(.tick(changes: ["app/views/pages/home.html"]))
        _ = loop.handle(.tick(changes: []))
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .milliseconds(2_900)))
                == [.print("rebuilt in 2.9s"), .restartServer])

        _ = loop.handle(.tick(changes: ["app/views/pages/home.html"]))
        _ = loop.handle(.tick(changes: []))
        #expect(
            loop.handle(.buildFinished(succeeded: true, duration: .milliseconds(349)))
                == [.print("rebuilt in 0.3s"), .restartServer])
    }

    @Test("a server exit is reported and waits for a change")
    func serverExitIsReportedAndWaits() {
        var loop = Self.serving()

        #expect(
            loop.handle(.serverExited(status: 1))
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
        #expect(loop.handle(.serverExited(status: 0)) == [])
        #expect(loop.handle(.shutdownRequested) == [])
    }

    /// A loop whose first build succeeded and whose server is up.
    private static func serving() -> DevLoop {
        var loop = DevLoop()
        _ = loop.start()
        _ = loop.handle(.buildFinished(succeeded: true, duration: .seconds(10)))
        return loop
    }
}
