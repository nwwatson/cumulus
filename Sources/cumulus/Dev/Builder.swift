import Foundation

/// What `DevRunner` needs from a build. `Builder` is the only production
/// conformer; tests script it so the loop can be exercised without SwiftPM.
protocol AppBuilding {
    func build() throws -> (succeeded: Bool, duration: Duration)
    func binaryPath() throws -> URL
}

/// Runs `swift build` for the app's `App` product. Rails analogue: none —
/// Rails reloads code in-process; a compiled app pays a real build per save,
/// which is why every build is timed and the time printed.
struct Builder {
    /// The app's root directory; every `swift` invocation runs there.
    let app: URL

    /// `swift build --product App`. stdout is inherited, so SwiftPM keeps its
    /// one-line progress in a terminal. stderr, where the errors are, goes
    /// through ``BuildOutput`` and on to `errors` as each line arrives.
    ///
    /// SwiftPM's older `native` build system (the default before Swift 6.4)
    /// prints compiler errors to stdout, so there a template error keeps its
    /// dotted name.
    func build() throws -> (succeeded: Bool, duration: Duration) {
        try build(errors: .standardError)
    }

    /// ``build()``, writing to `errors`: a test seam.
    func build(errors: FileHandle) throws -> (succeeded: Bool, duration: Duration) {
        let process = swift(["build", "--product", "App"])
        let pipe = Pipe()
        process.standardError = pipe
        var output = BuildOutput(views: BuildOutput.viewPaths(app: app))
        let clock = ContinuousClock()
        let start = clock.now
        let status = try runToCompletion(process) {
            var buffer = Data()
            func write(_ line: Data) {
                let text = String(decoding: line, as: UTF8.self)
                if let kept = output.filter(text) { errors.write(Data((kept + "\n").utf8)) }
            }
            while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    write(buffer[buffer.startIndex..<newline])
                    buffer.removeSubrange(buffer.startIndex...newline)
                }
            }
            if !buffer.isEmpty { write(buffer) }
        }
        let duration = clock.now - start
        for line in output.finish(failed: status != 0) { errors.write(Data((line + "\n").utf8)) }
        try checkSwiftFound(process)
        return (status == 0, duration)
    }

    /// `<swift build --show-bin-path>/App`. The bin path differs by
    /// platform and build system (`.build/out/Products/Debug` under
    /// swiftbuild on macOS, `.build/<triple>/debug` on Linux), so it is asked
    /// for, never assumed.
    func binaryPath() throws -> URL {
        let process = swift(["build", "--show-bin-path"])
        let output = Pipe()
        process.standardOutput = output
        // The pipe is drained while the child runs so a chatty resolve step
        // cannot fill the buffer and deadlock.
        var data = Data()
        let status = try runToCompletion(process) {
            data = output.fileHandleForReading.readDataToEndOfFile()
        }
        try checkSwiftFound(process)

        let binPath = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let binary = URL(fileURLWithPath: binPath).appendingPathComponent("App")
        guard status == 0, FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw DevError.binaryNotFound(binary.path)
        }
        return binary
    }

    private func swift(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift"] + arguments
        process.currentDirectoryURL = app
        return process
    }

    /// `/usr/bin/env` exits 127 when `swift` is not on `PATH`.
    private func checkSwiftFound(_ process: Process) throws {
        if process.terminationReason == .exit, process.terminationStatus == 127 {
            throw DevError.swiftNotFound
        }
    }
}

extension Builder: AppBuilding {}
