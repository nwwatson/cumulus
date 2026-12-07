import Foundation

/// Copies the `AuthTemplate` resource tree into an existing Cumulus app:
/// `User`, `Session`, `Current`, the sign-in, sign-out and first-user setup
/// controllers, their views and their tests (ADR 0029 §5).
///
/// Rails analogue: `Rails::Generators::AuthenticationGenerator`
/// (`bin/rails generate authentication`). The divergences: the files are a
/// checked-in tree copied byte for byte, with no placeholders; it never
/// edits a file the app already has (routes, `configure`, `Package.swift`) —
/// Swift source has no safe place to insert lines, so it prints them
/// instead; and it refuses to overwrite anything unless `--force` is given.
struct AuthGenerator {
    /// The app's root directory, already checked by `Dev.applicationDirectory`.
    let app: URL

    /// One file `generate` wrote.
    struct Written: Equatable {
        /// The path relative to the app.
        let path: String
        /// Whether a file was already there and `--force` overwrote it.
        let replaced: Bool

        /// The Rails-style line the command prints: `create  <path>`, or
        /// `force   <path>` for an overwritten file.
        var line: String {
            (replaced ? "force   " : "create  ") + path
        }
    }

    /// Locates the `AuthTemplate` resource bundled with the CLI executable.
    static func templateRoot() throws -> URL {
        guard let url = Bundle.module.url(forResource: "AuthTemplate", withExtension: nil) else {
            throw GeneratorError.templatesMissing(Bundle.module.bundleURL.path)
        }
        return url
    }

    /// Every file under `root`, relative to it and sorted, skipping the
    /// build and IDE artifacts `AppGenerator.isExcludedTemplateEntry` names.
    static func files(from root: URL) throws -> [String] {
        guard
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        else {
            throw GeneratorError.templatesMissing(root.path)
        }
        var files: [String] = []
        for case let source as URL in enumerator {
            guard let relative = AppGenerator.relativePath(of: source, under: root) else {
                throw GeneratorError.templateEntryOutsideRoot(entry: source.path, root: root.path)
            }
            let isDirectory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            if AppGenerator.isExcludedTemplateEntry(relative) {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if !isDirectory { files.append(relative) }
        }
        return files.sorted()
    }

    /// Copies the bundled template into `app`. See ``generate(force:from:)``.
    func generate(force: Bool) throws -> [Written] {
        try generate(force: force, from: Self.templateRoot())
    }

    /// Copies every file under `root` into `app`, in two phases: first it
    /// refuses with `GeneratorError.filesExist` when any target path exists
    /// and `force` is false, so a refusal writes nothing; then it creates
    /// the directories and writes each file's bytes verbatim. Taking `root`
    /// is a test seam, as in `AppGenerator.generate(from:)`.
    func generate(force: Bool, from root: URL) throws -> [Written] {
        let fileManager = FileManager.default
        let paths = try Self.files(from: root)
        let existing = paths.filter { fileManager.fileExists(atPath: app.appendingPathComponent($0).path) }
        if !force, !existing.isEmpty {
            throw GeneratorError.filesExist(existing)
        }
        let replaced = Set(existing)
        return try paths.map { path in
            let target = app.appendingPathComponent(path)
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: root.appendingPathComponent(path)).write(to: target, options: .atomic)
            return Written(path: path, replaced: replaced.contains(path))
        }
    }

    // MARK: Printed steps

    /// The routes to list in `Routes.body`, indented for it (ADR 0029).
    static let routesSnippet = """
                Group(before: StartFormToken()) {
                    adminSetup
                    adminSession
                    Group(before: RequireAuthentication()) { adminRoot }
                }
        """

    /// What to add to `app.cumulus.models`, so `db prepare` creates the
    /// unique indexes on `users.email` and `sessions.token`.
    static let modelsLine = "User.self, Session.self"

    /// The `configure` lines that go before `try app.cumulus.routes(Routes.self)`.
    static let configureSnippet = """
            // Signed cookies, flash and form tokens; reads SECRET_KEY_BASE.
            try app.cumulus.secrets.configure()
            // A cheap bcrypt cost in tests; elsewhere Vapor's default of 12.
            if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }
        """

    /// Where the signing key comes from outside development and testing.
    static let secretHint =
        "Outside development and testing, set SECRET_KEY_BASE (at least 32 bytes): openssl rand -hex 64"

    /// The `AppTests` dependency an app made before CumulusTesting was a
    /// product lacks; the generated tests need it.
    static let testingProductLine = #"                .product(name: "CumulusTesting", package: "cumulus"),"#

    /// The steps printed after the `create` lines: the code to add by hand,
    /// since the generator edits no existing file (ADR 0029 §5). `manifest`
    /// is the app's `Package.swift`; the CumulusTesting step is printed only
    /// when it does not name the product.
    static func instructions(manifest: String) -> String {
        var steps = [
            "In app/config/routes.swift, add inside `body`:\n\n\(routesSnippet)",
            "In app/config/configure.swift, add \(modelsLine) to `app.cumulus.models`.",
            "In app/config/configure.swift, before `try app.cumulus.routes(Routes.self)`, add:\n\n"
                + configureSnippet,
            secretHint,
            "Create the indexes: swift run App db prepare",
        ]
        if !manifest.contains("CumulusTesting") {
            steps.append(
                "In Package.swift, add to the AppTests target's dependencies:\n\n\(testingProductLine)")
        }
        let numbered = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return "\nNext steps:\n\n" + numbered.joined(separator: "\n\n") + "\n"
    }
}
