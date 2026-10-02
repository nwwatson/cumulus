import ArgumentParser
import Foundation

/// `cumulus dev [directory]` — the inner loop: build the app, serve it,
/// watch its sources and templates, rebuild and restart on every change, and
/// run Tailwind's watcher alongside. Rails analogue: `bin/dev` (Foreman
/// running `rails server` plus `tailwindcss:watch` from `Procfile.dev`).
///
/// The deliberate divergence: Rails reloads Ruby in-process, while a Cumulus
/// app is compiled Swift, so every save is a real `swift build` followed by
/// a restart. A failed build leaves the previous server up, and every build
/// prints its wall time (`rebuilt in 2.9s`) — the inner loop's cost is shown
/// rather than hidden.
struct Dev: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Build, serve, and rebuild the application on every change; run Tailwind's watcher.")

    /// The app's root. Relative paths resolve against the working directory
    /// the CLI sees — under `swift run --package-path <cumulus>` that is the
    /// framework checkout, so pass an absolute path there.
    @Argument(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    func run() throws {
        try DevRunner(app: Self.applicationDirectory(directory)).run()
    }

    /// `directory` as an absolute URL, once it is known to hold a Cumulus
    /// application (`Package.swift` and an `app/` directory); otherwise
    /// `DevError.notAnApplication`. Shared with `cumulus db prepare`.
    static func applicationDirectory(_ directory: String) throws -> URL {
        let app = URL(fileURLWithPath: directory).standardizedFileURL
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: app.appendingPathComponent("Package.swift").path),
            fileManager.fileExists(atPath: app.appendingPathComponent("app").path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else {
            throw DevError.notAnApplication(app.path)
        }
        return app
    }
}

/// Everything that stops `cumulus dev` before or outside the loop. A build
/// failure is not here: it is reported and the loop carries on.
enum DevError: Error, CustomStringConvertible, Equatable {
    /// The directory (absolute, as checked) lacks `Package.swift` or `app/`.
    case notAnApplication(String)
    /// `swift` is not on `PATH`.
    case swiftNotFound
    /// `swift build` succeeded but `<bin-path>/App` is not there.
    case binaryNotFound(String)

    var description: String {
        switch self {
        case .notAnApplication(let path):
            return "\(path) is not a Cumulus application (expected Package.swift and app/)"
        case .swiftNotFound:
            return "could not find `swift` on PATH"
        case .binaryNotFound(let path):
            return "the build succeeded but \(path) does not exist"
        }
    }
}
