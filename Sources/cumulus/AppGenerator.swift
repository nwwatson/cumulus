import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// How the generated app's `Package.swift` depends on Cumulus. Rails
/// analogue: `rails new`'s `--dev`/`--edge` gemfile flags, which pin
/// `rails` to a local checkout or a git ref instead of a released gem.
enum CumulusDependency: Equatable, Sendable {
    /// A local path dependency, `.package(name: "cumulus", path: value)`.
    /// `value` is written verbatim into the generated `Package.swift`, so
    /// callers pass the already-relativized path.
    case path(String)
    /// `.package(url: "https://github.com/nwwatson/cumulus.git", branch: "master")`
    /// — the default, until a released tag exists.
    case gitBranch
}

/// Everything that can go wrong generating an app, named the way the CLI
/// reports it. Rails analogue: `rails new`'s own name-validation errors.
enum GeneratorError: Error, CustomStringConvertible, Equatable {
    /// The destination directory exists and is not empty.
    case destinationNotEmpty(String)
    /// The destination path exists and is a regular file, not a directory.
    case destinationNotDirectory(String)
    /// The last path component of `name` is empty, `.`, `..`, or contains a
    /// character outside `[A-Za-z0-9_-]`.
    case invalidName(String)
    /// `Bundle.module` could not locate the `AppTemplate` resource — the
    /// binary was relocated away from its build directory (Risks).
    case templatesMissing(String)
    /// `--path` (as typed) has no `Package.swift` regular file at its root.
    case cumulusCheckoutMissing(String)
    /// An entry yielded by the template walk's `FileManager.enumerator(at:)`
    /// is not under the template root once both are canonicalized — an
    /// enumerator rooted at `root` never produces this; it signals a
    /// programming error rather than a recoverable condition. Also fires if
    /// the entry no longer exists by the time it is relativized —
    /// `canonicalPath` returns its input unresolved when `realpath` fails,
    /// so a vanished entry under a symlinked root no longer shares the
    /// root's resolved prefix.
    case templateEntryOutsideRoot(entry: String, root: String)
    /// A `cumulus g` generator, without `--skip` or `--force`, found these
    /// paths, relative to the app, already present with different contents,
    /// and wrote nothing (ADR 0033 decision 2). Never thrown for a
    /// create-if-missing file, which is kept instead (ADR 0035 decision 2).
    case filesExist([String])
    /// A `cumulus g` generator would leave two `.swift` files with one
    /// basename under `app/`, which Swift refuses in one module; it wrote
    /// nothing, whatever `--skip` or `--force` said (ADR 0034 decision 1).
    /// Not thrown for a create-if-missing file whose twin is already in the
    /// app; that file is kept as `skip` (ADR 0035 decision 2).
    case basenameTaken([BasenameCollision])
    /// A `cumulus g` generator found a directory at one of these target
    /// paths, or a file where one of their parent directories must go, and
    /// wrote nothing, whatever `--skip` or `--force` said.
    case pathBlocked([String])

    /// A planned file, and the other `.swift` file under `app/`, planned or
    /// present, that has its basename.
    struct BasenameCollision: Equatable {
        /// The planned path, relative to the app.
        let path: String
        /// The other file's path, relative to the app.
        let other: String
    }

    var description: String {
        switch self {
        case .destinationNotEmpty(let path):
            return "\(path) already exists and is not empty"
        case .destinationNotDirectory(let path):
            return "\(path) exists and is not a directory"
        case .invalidName(let name):
            return "'\(name)' is not a valid application name (use letters, digits, '_' or '-')"
        case .templatesMissing(let path):
            return "could not find the application template at \(path)"
        case .cumulusCheckoutMissing(let path):
            return "no Cumulus checkout at \(path) (Package.swift not found)"
        case .templateEntryOutsideRoot(let entry, let root):
            return "template entry \(entry) is outside the template root \(root)"
        case .filesExist(let paths):
            return "these files already exist with different contents "
                + "(pass --skip to keep them or --force to overwrite): " + paths.joined(separator: ", ")
        case .basenameTaken(let collisions):
            return
                "Swift refuses two source files with one name in a module; rename or move one of each pair "
                + "(--skip and --force do not apply): "
                + collisions.map { "\($0.path) and \($0.other)" }.joined(separator: "; ")
        case .pathBlocked(let paths):
            return "a directory is at these target paths, or a file is where their directory must go "
                + "(--skip and --force do not apply): " + paths.joined(separator: ", ")
        }
    }
}

/// Generates a new Cumulus application from the `AppTemplate` resource tree.
/// Rails analogue: `Rails::Generators::AppGenerator` (`rails new`), with a
/// checked-in file tree instead of ERB templates run through a runtime
/// generator DSL — Swift has no runtime metaprogramming to drive one.
struct AppGenerator {
    let destination: URL
    let appName: String
    let cumulusDependency: CumulusDependency

    /// Locates the `AppTemplate` resource bundled with the CLI executable.
    static func templateRoot() throws -> URL {
        guard let url = Bundle.module.url(forResource: "AppTemplate", withExtension: nil) else {
            throw GeneratorError.templatesMissing(Bundle.module.bundleURL.path)
        }
        return url
    }

    /// Computes a relative path from `base` to `target` (both directories),
    /// standardized first: one `..` per named directory in `base` beyond
    /// their common ancestor, then the rest of `target`'s named directories
    /// — the same algorithm as POSIX `relpath`. Falls back to `target`'s
    /// absolute path when the two share no common ancestor at all (e.g.
    /// different volumes; never happens for two POSIX absolute paths, which
    /// always share at least `/`).
    ///
    /// `base` need not exist yet (the destination directory is usually
    /// created after this is called): symlinks are resolved on the nearest
    /// existing ancestor of each path, not the leaf, so a `/tmp`-style
    /// symlinked parent (`/tmp` → `/private/tmp` on macOS) doesn't make the
    /// count of `..` mismatch what SwiftPM sees once the directory exists
    /// and it resolves the manifest's own path.
    static func relativePath(from base: URL, to target: URL) -> String {
        let fullBase = Self.resolvingExistingAncestor(base).pathComponents
        let fullTarget = Self.resolvingExistingAncestor(target).pathComponents

        guard fullBase.first == fullTarget.first else {
            // Different volumes/roots: no relative path exists.
            return target.standardizedFileURL.path
        }

        // Drop the shared leading root component: it does not itself cost a
        // `..` to pass through.
        let baseComponents = Array(fullBase.dropFirst())
        let targetComponents = Array(fullTarget.dropFirst())

        var commonPrefix = 0
        while commonPrefix < baseComponents.count, commonPrefix < targetComponents.count,
            baseComponents[commonPrefix] == targetComponents[commonPrefix]
        {
            commonPrefix += 1
        }

        let ups = Array(repeating: "..", count: baseComponents.count - commonPrefix)
        let downs = targetComponents[commonPrefix...]
        let path = (ups + downs).joined(separator: "/")
        return path.isEmpty ? "." : path
    }

    /// Standardizes `url`, canonicalizes the nearest ancestor that actually
    /// exists on disk with the real `realpath(3)`, then reappends the
    /// (possibly nonexistent) remainder unresolved. `realpath` is used
    /// instead of `URL.resolvingSymlinksInPath()`, which deliberately does
    /// not resolve `/tmp`, `/var` or `/etc` on Darwin (Apple special-cases
    /// them so paths look stable to users) — but SwiftPM's own
    /// canonicalization of `--package-path` does resolve them, so computing
    /// `..` counts against the unresolved form under-counts by exactly the
    /// `/private` segment and points the generated dependency at the wrong
    /// directory.
    private static func resolvingExistingAncestor(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        var existing = standardized
        var suffix: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path) {
            let parent = existing.deletingLastPathComponent()
            guard parent.path != existing.path else { break }
            suffix.insert(existing.lastPathComponent, at: 0)
            existing = parent
        }
        let resolved = Self.canonicalPath(existing.path)
        return suffix.reduce(URL(fileURLWithPath: resolved)) { $0.appendingPathComponent($1) }
    }

    /// The real, symlink-resolved form of an existing path, via POSIX
    /// `realpath(3)`. Falls back to the input path if `realpath` fails. Used
    /// by both the `--path` computation above and the template walk's
    /// `relativePath(of:under:)` below, and by the test suite to gate the
    /// `/private/tmp`-specific case on the same canonicalizer this code
    /// path uses.
    static func canonicalPath(_ path: String) -> String {
        var buffer = [Int8](repeating: 0, count: Int(PATH_MAX))
        guard let result = realpath(path, &buffer) else { return path }
        return String(cString: result)
    }

    /// `entry`'s path relative to `root`, with both canonicalized by
    /// `realpath(3)` first. `FileManager.enumerator(at:)` on Darwin
    /// reports entries symlink-resolved (`/tmp/…` becomes
    /// `/private/tmp/…`) while `Bundle.module` reports the root as
    /// typed, and Linux Foundation does neither — so a plain string
    /// prefix test on the two spellings is false on macOS for every
    /// entry under `/private/*` (#84). `nil` when `entry` is not under
    /// `root` at all, which an enumerator rooted at `root` never produces.
    static func relativePath(of entry: URL, under root: URL) -> String? {
        let rootPath = Self.canonicalPath(root.path)
        let entryPath = Self.canonicalPath(entry.path)
        guard entryPath.hasPrefix(rootPath + "/") else { return nil }
        return String(entryPath.dropFirst(rootPath.count + 1))
    }

    /// Names that are never template content, matched against every
    /// `/`-separated path component of an entry (any depth), by exact name.
    /// SwiftPM's `.copy("AppTemplate")` bundles the directory as it sits on
    /// disk, and `exclude:` does not reach inside a copied directory (probed
    /// on Swift 6.4.2 and 6.2.4), so the walk skips these instead (#142).
    /// Each is created unasked by a tool, hidden from the developer by the
    /// repo's root `.gitignore`, and already ignored by the generated app's
    /// own `.gitignore`:
    ///
    /// - `.build`: SourceKit-LSP or `swift build` run against the template's
    ///   `Package.swift` (the #120 case, `.build/index-build`).
    /// - `.swiftpm`: Xcode or SwiftPM opening the template's `Package.swift`.
    /// - `.DS_Store`: Finder.
    ///
    /// The match is on exact names, not on a leading dot: tracked template
    /// entries such as `.gitignore`, `.env.example`, `.dockerignore`,
    /// `.swift-format`, `.github/workflows/ci.yml` and the `.keep` files must
    /// still be generated. Rails analogue: none. `rails new` renders
    /// templates from a gem's packaged file list, while SwiftPM copies the
    /// working-tree directory.
    static let excludedTemplateEntryNames: Set<String> = [".build", ".swiftpm", ".DS_Store"]

    /// True when any `/`-separated component of `relative` (a path relative
    /// to the template root) is in `excludedTemplateEntryNames`.
    static func isExcludedTemplateEntry(_ relative: String) -> Bool {
        relative.split(separator: "/").contains { excludedTemplateEntryNames.contains(String($0)) }
    }

    /// Validates `name` and returns its last path component, the app name.
    /// Works on the string directly rather than `URL`/`FileManager`, whose
    /// `lastPathComponent` resolves `.`/`..` against the current directory
    /// instead of rejecting them.
    static func validate(name: String) throws -> String {
        let last = name.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        guard !last.isEmpty, last != ".", last != ".." else {
            throw GeneratorError.invalidName(name)
        }
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        guard last.unicodeScalars.allSatisfy(allowed.contains) else {
            throw GeneratorError.invalidName(name)
        }
        return last
    }

    /// Validates that `path` (as typed on `--path`) points at a Cumulus
    /// checkout — a directory containing a `Package.swift` regular file —
    /// and returns it as a `URL`. Rails analogue: the path checks behind
    /// `rails new --dev`/`--edge`, which refuse a gemfile pointed at nothing
    /// before generating anything. A relative `path` is resolved against the
    /// current directory, the same base `relativePath(from:to:)` and SwiftPM
    /// itself use, so a later `swift build` resolves the same checkout this
    /// validated. Existence of `Package.swift` is the whole check (Non-Goals
    /// in the issue plan): its contents are never parsed.
    static func validate(cumulusPath path: String) throws -> URL {
        let url = URL(fileURLWithPath: path)
        let manifest = url.appendingPathComponent("Package.swift")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: manifest.path, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            throw GeneratorError.cumulusCheckoutMissing(path)
        }
        return url
    }

    /// Walks the template tree, applies substitutions, and writes the result
    /// under `destination`. Returns every path written, relative to
    /// `destination`, in the order created — the CLI prints these Rails
    /// `create`-style.
    func generate() throws -> [String] {
        try prepareDestination()
        return try walk(root: Self.templateRoot())
    }

    /// `generate()` against an explicit template `root` instead of the
    /// bundled one. A test seam: it lets a test point the walk at a copy of
    /// the template with artifacts planted in it. Not exposed on the command
    /// line.
    func generate(from root: URL) throws -> [String] {
        try prepareDestination()
        return try walk(root: root)
    }

    /// Validates `destination` (absent, or an empty directory) and creates
    /// it. Runs before the template lookup so the destination errors keep
    /// their precedence.
    private func prepareDestination() throws {
        let fileManager = FileManager.default

        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw GeneratorError.destinationNotDirectory(destination.path)
            }
            let contents = try fileManager.contentsOfDirectory(atPath: destination.path)
            guard contents.isEmpty else {
                throw GeneratorError.destinationNotEmpty(destination.path)
            }
        } else {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        }
    }

    /// Writes every non-excluded template entry under `root` into
    /// `destination`.
    private func walk(root: URL) throws -> [String] {
        let fileManager = FileManager.default
        guard
            let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
        else {
            throw GeneratorError.templatesMissing(root.path)
        }

        var created: [String] = []
        for case let source as URL in enumerator {
            guard let relative = Self.relativePath(of: source, under: root) else {
                throw GeneratorError.templateEntryOutsideRoot(entry: source.path, root: root.path)
            }
            let resourceValues = try source.resourceValues(forKeys: [.isDirectoryKey])
            if Self.isExcludedTemplateEntry(relative) {
                if resourceValues.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            let target = destination.appendingPathComponent(relative)

            if resourceValues.isDirectory == true {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                let data = try Data(contentsOf: source)
                let text = String(decoding: data, as: UTF8.self)
                let substituted = substitute(text)
                try substituted.write(to: target, atomically: true, encoding: .utf8)
                if relative.hasPrefix("bin/") {
                    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
                }
            }
            created.append(relative)
        }
        return created.sorted()
    }

    /// The app name as a MongoDB database name: lowercased, `-` → `_`.
    /// Mirrors `DatabaseURL.databaseName(for:)` in CumulusData, which derives
    /// the framework's development default from the app directory's name —
    /// keep the two in step so `.env.example` names the database the
    /// default connects to. (The CLI stays Foundation-only, so it cannot
    /// call CumulusData's copy.)
    static func databaseName(for appName: String) -> String {
        appName.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    /// Applies the template placeholders (Files to Touch, `New.swift` doc):
    /// `__APP_NAME__`, `__DATABASE_NAME__` (#103), the exact dependency
    /// expression written for `--path` or the git-branch form, and
    /// `__CUMULUS_CHECKOUT__`, where that dependency's files are on disk:
    /// `AGENTS.md` points at the guides there (ADR 0117). SwiftPM clones a git
    /// dependency to `.build/checkouts/<repository name>`.
    private func substitute(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "__APP_NAME__", with: appName)
        result = result.replacingOccurrences(of: "__DATABASE_NAME__", with: Self.databaseName(for: appName))
        switch cumulusDependency {
        case .path(let path):
            result = result.replacingOccurrences(of: "__CUMULUS_PATH__", with: path)
            result = result.replacingOccurrences(of: "__CUMULUS_CHECKOUT__", with: path)
        case .gitBranch:
            result = result.replacingOccurrences(
                of: ".package(name: \"cumulus\", path: \"__CUMULUS_PATH__\")",
                with: ".package(url: \"https://github.com/nwwatson/cumulus.git\", branch: \"master\")"
            )
            result = result.replacingOccurrences(
                of: "__CUMULUS_CHECKOUT__", with: ".build/checkouts/cumulus")
        }
        return result
    }
}
