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
    /// ``AssetError/tailwindNotFound(path:)``, a failing one
    /// ``AssetError/tailwindFailed(status:)``. `path` is a `PATH`-style list.
    public static func build(in app: URL, path: String) throws -> Bool {
        guard let input = configuration(in: app) else { return false }
        guard let binary = locate(in: app, path: path) else {
            throw AssetError.tailwindNotFound(path: path)
        }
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
    /// full account; this is its twin (the CLI cannot be imported here).
    private static func runToCompletion(_ process: Process) throws -> Int32 {
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        exited.wait()
        process.waitUntilExit()
        process.terminationHandler = nil
        return process.terminationStatus
    }
}
