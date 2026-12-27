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
/// instead; and it writes through ``GeneratedFileWriter`` (ADR 0033
/// decision 2): a file with the same bytes is `identical`, and one with
/// other bytes refuses the run unless `--skip` keeps it or `--force`
/// overwrites it. The exception is `app/models/Current.swift`, created only
/// when missing and otherwise kept under every policy (ADR 0035): the auth
/// statics live in `Current+Authentication.swift`, an extension of the
/// app's own `Current`.
struct AuthGenerator {
    /// The app's root directory, already checked by `Dev.applicationDirectory`.
    let app: URL

    /// The template files written only when the app lacks them, and never
    /// overwritten, `--force` included (ADR 0035 decision 2).
    static let createIfMissingPaths: Set<String> = [
        currentPath, SharedTemplateFiles.renderedPagePath,
    ]

    /// The app's `Current` declaration, which `g auth` creates only when
    /// missing.
    static let currentPath = "app/models/Current.swift"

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

    /// Copies the bundled template into `app`. See ``generate(policy:from:)``.
    func generate(policy: WritePolicy) throws -> [GeneratedFileWriter.Outcome] {
        try generate(policy: policy, from: Self.templateRoot())
    }

    /// Writes every file under `root` into `app` through
    /// ``GeneratedFileWriter``, bytes verbatim, sorted by path. Under
    /// `.refuse` a file that exists with other bytes throws
    /// `GeneratorError.filesExist` before anything is written, except one of
    /// ``createIfMissingPaths``, which is kept as `skip`. Taking `root` is a
    /// test seam, as in `AppGenerator.generate(from:)`.
    func generate(policy: WritePolicy, from root: URL) throws -> [GeneratedFileWriter.Outcome] {
        let files = try Self.files(from: root).map { path in
            GeneratedFile(
                path: path, contents: try Data(contentsOf: root.appendingPathComponent(path)),
                createIfMissing: Self.createIfMissingPaths.contains(path))
        }
        return try GeneratedFileWriter(app: app).write(files, policy: policy)
    }

    /// The app-relative path of the `Current.swift` that `outcomes` kept, so
    /// the printed steps need ``keptCurrentStep(path:)``; nil when
    /// ``currentPath`` was not `skip`. That is ``currentPath`` when the file
    /// exists; otherwise the twin that made it `skip`: the first
    /// `Current.swift` under `app/` in the writer's normalized, sorted order.
    func keptCurrentPath(in outcomes: [GeneratedFileWriter.Outcome]) -> String? {
        guard outcomes.contains(where: { $0.path == Self.currentPath && $0.action == .skip }) else {
            return nil
        }
        if FileManager.default.fileExists(atPath: app.appendingPathComponent(Self.currentPath).path) {
            return Self.currentPath
        }
        let basename = GeneratedFileWriter.components(Self.currentPath).last
        var twins: [String] = []
        if let enumerator = FileManager.default.enumerator(atPath: app.appendingPathComponent("app").path) {
            for case let relative as String in enumerator {
                let path = GeneratedFileWriter.normalized("app/" + relative)
                if GeneratedFileWriter.isAppSwiftFile(path),
                    GeneratedFileWriter.components(path).last == basename
                {
                    twins.append(path)
                }
            }
        }
        return twins.sorted().first ?? Self.currentPath
    }

    /// What `g auth` prints after writing: a status line per outcome, then
    /// ``instructions(manifest:configure:keptCurrent:)``, with the kept step
    /// when ``keptCurrentPath(in:)`` names a file. `manifest` is the app's
    /// `Package.swift`, `configure` its `app/config/configure.swift`.
    func report(
        outcomes: [GeneratedFileWriter.Outcome], manifest: String, configure: String = ""
    ) -> String {
        outcomes.map { $0.line + "\n" }.joined()
            + Self.instructions(
                manifest: manifest, configure: configure, keptCurrent: keptCurrentPath(in: outcomes))
    }

    // MARK: Printed steps

    /// The routes to list in `Routes.body`, indented for it (ADR 0029).
    static let routesSnippet = """
                Group(before: StartFormToken(), ResumeSession()) {
                    adminSetup
                    adminSession
                    // Move the pages anyone can read in here, such as
                    // Root(PagesController.home), so that `Current.user`
                    // says who is signed in on them.
                    Group(before: RequireAuthentication()) { adminRoot }
                }
        """

    /// What to add to `app.cumulus.models`, so `db prepare` creates the
    /// unique indexes on `users.email` and `sessions.token`.
    static let modelsLine = "User.self, Session.self"

    /// The `configure` lines that go before `try app.cumulus.routes(Routes.self)`,
    /// in an app that does not configure its secrets yet.
    static let configureSnippet = """
            // Signed cookies, flash and form tokens; reads SECRET_KEY_BASE.
            try app.cumulus.secrets.configure()
        \(passwordsSnippet)
        """

    /// The same for an app that already calls `secrets.configure()`, as one
    /// that followed `cumulus g scaffold`'s steps does.
    static let passwordsSnippet = """
            // A cheap bcrypt cost in tests; elsewhere Vapor's default of 12.
            if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }
        """

    /// The `compose.yaml` line that passes `SECRET_KEY_BASE` to the app. The
    /// `cumulus new` template carries it commented out, behind `# `.
    static let composeSecretLine =
        "SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}"

    /// Where the signing key comes from outside development and testing. True
    /// for an app with no `compose.yaml` and for one whose file already has
    /// the line commented out, so it asserts neither. `cumulus g scaffold`
    /// prints this same string, so edit it knowing both readers.
    static let secretHint = """
        Outside development and testing the app refuses to boot without SECRET_KEY_BASE (at least 32 bytes).
        In compose.yaml, under the app service's environment:, add this line (uncomment it if it is already there):

              \(composeSecretLine)

        Then set SECRET_KEY_BASE in the environment, or in the .env beside compose.yaml. \
        `openssl rand -hex 64` makes one.
        """

    /// The `AppTests` dependency an app made before CumulusTesting was a
    /// product lacks; the generated tests need it.
    static let testingProductLine = #"                .product(name: "CumulusTesting", package: "cumulus"),"#

    /// The step printed when the app's `Current.swift` at `path` was kept
    /// (ADR 0035 decision 3): an app that ran `g auth` before has `session`
    /// and `user` there, which the extension now declares too.
    static func keptCurrentStep(path: String) -> String {
        "In \(path) (kept), delete any `session` or `user` your Current already declares: "
            + "Current+Authentication.swift declares them now."
    }

    /// The steps printed after the `create` lines: the code to add by hand,
    /// since the generator edits no existing file (ADR 0029 §5). `manifest`
    /// is the app's `Package.swift`; the CumulusTesting step is printed only
    /// when it does not name the product. When `configure`, the app's
    /// `configure.swift`, already calls `secrets.configure()`, the call and
    /// the `SECRET_KEY_BASE` step are left out, as `g scaffold` leaves them
    /// out. `keptCurrent`, the kept `Current.swift`'s path, puts
    /// ``keptCurrentStep(path:)`` first (ADR 0035 decision 3).
    static func instructions(
        manifest: String, configure: String = "", keptCurrent: String? = nil
    ) -> String {
        let hasSecrets = GenerateScaffold.callsSecretsConfigure(configure)
        var steps = [
            "In app/config/routes.swift, add inside `body`:\n\n\(routesSnippet)",
            "In app/config/configure.swift, add \(modelsLine) to `app.cumulus.models`.",
            "In app/config/configure.swift, before `try app.cumulus.routes(Routes.self)`, add:\n\n"
                + (hasSecrets ? passwordsSnippet : configureSnippet),
        ]
        if !hasSecrets { steps.append(secretHint) }
        steps.append("Create the indexes: swift run App db prepare")
        if !manifest.contains("CumulusTesting") {
            steps.append(
                "In Package.swift, add to the AppTests target's dependencies:\n\n\(testingProductLine)")
        }
        if let keptCurrent { steps.insert(keptCurrentStep(path: keptCurrent), at: 0) }
        let numbered = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return "\nNext steps:\n\n" + numbered.joined(separator: "\n\n") + "\n"
    }
}
