import Foundation

/// Finding, watching and building with the Tailwind standalone CLI.
///
/// Rails analogue: `tailwindcss-rails`' `tailwindcss:watch` (what `cumulus
/// dev` runs, the `css:` line of `Procfile.dev`) and `tailwindcss:build`
/// (what `App assets build` runs first, like `assets:precompile` enhanced) —
/// the same standalone binary, no Node.
///
/// Nothing here installs or pins the binary: it is found or it is not.
/// `cumulus dev` carries on without it; `App assets build` fails, naming the
/// two places it looked (ADR 0011 decision 6).
public enum Tailwind {
    /// The Tailwind v4 entry stylesheet `cumulus new` generates. v4 is
    /// CSS-first, so this file *is* the configuration; there is no
    /// `tailwind.config.js`.
    public static let entryPath = "app/assets/tailwind/application.css"

    /// Where the compiled stylesheet goes (the tailwindcss-rails location,
    /// ADR 0011 decision 3). The generated layout links it as
    /// `context.assetPath("tailwind.css")`, the asset middleware serves
    /// `app/assets/builds/` as a load path, and the generated `.gitignore`
    /// ignores the file.
    public static let outputPath = "app/assets/builds/tailwind.css"

    /// The app's entry stylesheet, or `nil` when the app has none.
    public static func configuration(in app: URL) -> URL? {
        let entry = app.appendingPathComponent(entryPath)
        return FileManager.default.fileExists(atPath: entry.path) ? entry : nil
    }

    public static func output(in app: URL) -> URL {
        app.appendingPathComponent(outputPath)
    }

    /// `bin/tailwindcss` inside the app first, then each directory of
    /// `path` (a `PATH`-style, `:`-separated list), keeping the first
    /// executable file. Resolved by hand so absence is a clean `nil` rather
    /// than `/usr/bin/env`'s exit 127.
    public static func locate(in app: URL, path: String) -> URL? {
        let candidates =
            [app.appendingPathComponent("bin/tailwindcss")]
            + path.split(separator: ":").map {
                URL(fileURLWithPath: String($0)).appendingPathComponent("tailwindcss")
            }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The oldest Tailwind major version that reads the generated entry
    /// stylesheet: `@import "tailwindcss"` is v4 syntax.
    static let requiredMajorVersion = 4

    /// The binary ``locate(in:path:)`` finds, once it is known not to be too
    /// old. Throws ``AssetError/tailwindNotFound(path:)`` when there is none
    /// and ``AssetError/tailwindTooOld(version:binary:)`` when it reports a
    /// version before 4: v3 fails on the v4 entry stylesheet with "Failed to
    /// find 'tailwindcss'", which reads like a missing file. A binary whose
    /// version cannot be read is returned, not refused.
    ///
    /// Runs the binary once, so it blocks for as long as `--help` takes.
    ///
    /// Rails analogue: none; `tailwindcss-rails` pins its binary through the
    /// `tailwindcss-ruby` gem's version.
    public static func locateUsable(in app: URL, path: String) throws -> URL {
        guard let binary = locate(in: app, path: path) else {
            throw AssetError.tailwindNotFound(path: path)
        }
        if let version = version(of: binary), let major = Int(version.prefix { $0 != "." }),
            major < requiredMajorVersion
        {
            throw AssetError.tailwindTooOld(version: version, binary: binary.path)
        }
        return binary
    }

    /// The version `binary` reports, such as `4.1.18`, or `nil` when it
    /// reports none. Asked with `--help`, whose output starts with
    /// `tailwindcss v<version>` in both v3 and v4; v3 has no `--version`.
    static func version(of binary: URL) -> String? {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--help"]
        // v4 colors the name and the version apart when colors are forced.
        process.environment = ProcessInfo.processInfo.environment.merging(["NO_COLOR": "1"]) { $1 }
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        var data = Data()
        guard
            (try? runToCompletion(process) {
                data = output.fileHandleForReading.readDataToEndOfFile()
            }) != nil
        else { return nil }
        return version(inHelp: String(decoding: data, as: UTF8.self))
    }

    /// The version in `tailwindcss --help` output: what follows the first
    /// `tailwindcss v`, up to white space.
    static func version(inHelp help: String) -> String? {
        guard let name = help.range(of: "tailwindcss v") else { return nil }
        let version = help[name.upperBound...].prefix { !$0.isWhitespace }
        return version.first?.isNumber == true ? String(version) : nil
    }

    /// The watch command line, executable first. `--watch=always` keeps
    /// watching when stdin is not a terminal, as for a supervised child.
    public static func watchCommand(binary: URL, input: URL, output: URL) -> [String] {
        [binary.path, "-i", input.path, "-o", output.path, "--watch=always"]
    }

    /// The release build command line, executable first: `--minify`, no
    /// watching (ADR 0011 decision 6).
    public static func buildCommand(binary: URL, input: URL, output: URL) -> [String] {
        [binary.path, "-i", input.path, "-o", output.path, "--minify"]
    }

    /// Builds the minified stylesheet into ``outputPath`` when the app has an
    /// entry stylesheet. Returns `false`, running nothing, when it has none;
    /// `true` after a successful build. A missing binary throws
    /// ``AssetError/tailwindNotFound(path:)``, one older than v4
    /// ``AssetError/tailwindTooOld(version:binary:)``, a failing one
    /// ``AssetError/tailwindFailed(status:)``. `path` is a `PATH`-style list.
    public static func build(in app: URL, path: String) throws -> Bool {
        guard let input = configuration(in: app) else { return false }
        let binary = try locateUsable(in: app, path: path)
        let output = output(in: app)
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        let command = buildCommand(binary: binary, input: input, output: output)
        let process = Process()
        process.executableURL = binary
        process.arguments = Array(command.dropFirst())
        process.currentDirectoryURL = app
        let status = try runToCompletion(process)
        guard status == 0 else { throw AssetError.tailwindFailed(status: status) }
        return true
    }

    /// Runs `process` to completion and returns its exit status, waiting on
    /// the termination handler first: a bare `waitUntilExit()` as the first
    /// wait hangs on Linux. See `Sources/cumulus/Subprocess.swift` for the
    /// full account; this is its twin (the CLI cannot be imported here). A
    /// piped stdout must be drained in `whileRunning`.
    private static func runToCompletion(
        _ process: Process, whileRunning: () -> Void = {}
    ) throws -> Int32 {
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        whileRunning()
        exited.wait()
        process.waitUntilExit()
        process.terminationHandler = nil
        return process.terminationStatus
    }
}
