import ArgumentParser
import Foundation

/// One file a generator plans to write: its path relative to the app and
/// its exact bytes.
struct GeneratedFile: Equatable {
    /// The path relative to the app: `app/models/Post.swift`.
    let path: String
    /// The file's bytes, written verbatim.
    let contents: Data
    /// Written only when the target is missing (ADR 0035 decision 2): a
    /// target with other bytes is kept as `skip` under every policy,
    /// `--force` included, and is never a conflict; a `.swift` file with its
    /// basename elsewhere under `app/` makes it `skip`, not a refusal.
    let createIfMissing: Bool

    init(path: String, contents: Data, createIfMissing: Bool = false) {
        self.path = path
        self.contents = contents
        self.createIfMissing = createIfMissing
    }

    /// A file whose contents are `text`, UTF-8 encoded.
    init(path: String, text: String, createIfMissing: Bool = false) {
        self.init(path: path, contents: Data(text.utf8), createIfMissing: createIfMissing)
    }
}

/// What a generator does with a target that exists with other bytes (ADR
/// 0033 decision 2). A missing target is always created, and one with the
/// same bytes is always left alone. A create-if-missing file
/// (``GeneratedFile/createIfMissing``) ignores the policy: other bytes are
/// always kept (ADR 0035 decision 2).
enum WritePolicy: Equatable {
    /// Refuse the whole run and write nothing (the default).
    case refuse
    /// Keep the existing file (`--skip`).
    case skip
    /// Overwrite it (`--force`).
    case force
}

/// Writes a generator's files into an app under one policy, shared by every
/// `cumulus g` generator (ADR 0033 decision 2).
///
/// Rails analogue: `Rails::Generators::Actions#create_file` with its
/// `create`, `identical`, `skip` and `force` statuses. The divergence:
/// Rails prompts per conflicting file; this refuses the run unless
/// `--skip` or `--force` says what to do, so it works from scripts and
/// tests.
struct GeneratedFileWriter {
    /// The app's root directory, already checked by `Dev.applicationDirectory`.
    let app: URL

    /// What happened to one planned file.
    struct Outcome: Equatable {
        /// What the writer did.
        enum Action: Equatable {
            /// The target did not exist; it was written.
            case create
            /// The target held the same bytes; it was left untouched.
            case identical
            /// The target held other bytes and `--skip` kept them; or the file
            /// is create-if-missing and the target held other bytes, or its
            /// basename is on another `.swift` file under `app/` (ADR 0035
            /// decision 2), under every policy.
            case skip
            /// The target held other bytes and `--force` replaced them.
            case force
        }

        /// The path relative to the app.
        let path: String
        /// What the writer did.
        let action: Action

        /// The Rails-style status line: `create  <path>`, `identical  <path>`,
        /// `skip    <path>` or `force   <path>`. `create` and `force` keep the
        /// eight columns `cumulus new` and `g auth` print; `identical` is one
        /// column wider than its word. A kept create-if-missing file prints
        /// `skip`, as `--skip` does.
        var line: String {
            let status =
                switch action {
                case .create: "create  "
                case .identical: "identical  "
                case .skip: "skip    "
                case .force: "force   "
                }
            return status + path
        }
    }

    /// Writes `files` under `policy`, in two phases. First, before anything
    /// is written: a directory at a target path, or a file where a target's
    /// directory must go, throws `GeneratorError.pathBlocked`; a planned
    /// `.swift` file under `app/` whose basename another `.swift` file under
    /// `app/` has, planned or present at another path, throws
    /// `GeneratorError.basenameTaken` (ADR 0034 decision 1) — both under
    /// every policy; then every file is classified (`create` when absent,
    /// `identical` when the bytes match, otherwise a conflict), and under
    /// `.refuse` any conflict throws `GeneratorError.filesExist` naming
    /// every conflicting path, in input order. Second, the directories are
    /// created and each `create` or `force` file is written atomically.
    /// Returns one outcome per file, in input order.
    ///
    /// A create-if-missing file (ADR 0035 decision 2) is never a conflict:
    /// with other bytes at its target it is `skip` under every policy; with
    /// its target absent and its basename on a `.swift` file present
    /// elsewhere under `app/`, it is `skip` rather than `basenameTaken`. A
    /// basename it shares with another *planned* file is still refused.
    func write(_ files: [GeneratedFile], policy: WritePolicy) throws -> [Outcome] {
        let fileManager = FileManager.default
        let blocked = files.map(\.path).filter(isBlocked)
        if !blocked.isEmpty { throw GeneratorError.pathBlocked(blocked) }
        let (collisions, twinned) = basenameCollisions(files)
        if !collisions.isEmpty { throw GeneratorError.basenameTaken(collisions) }
        var conflicts: [String] = []
        let outcomes = files.map { file -> Outcome in
            let target = app.appendingPathComponent(file.path)
            guard fileManager.fileExists(atPath: target.path) else {
                let kept = file.createIfMissing && twinned.contains(Self.normalized(file.path))
                return Outcome(path: file.path, action: kept ? .skip : .create)
            }
            if let existing = try? Data(contentsOf: target), existing == file.contents {
                return Outcome(path: file.path, action: .identical)
            }
            if file.createIfMissing { return Outcome(path: file.path, action: .skip) }
            conflicts.append(file.path)
            return Outcome(path: file.path, action: policy == .force ? .force : .skip)
        }
        if policy == .refuse, !conflicts.isEmpty {
            throw GeneratorError.filesExist(conflicts)
        }
        for (file, outcome) in zip(files, outcomes)
        where outcome.action == .create || outcome.action == .force {
            let target = app.appendingPathComponent(file.path)
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.contents.write(to: target, options: .atomic)
        }
        return outcomes
    }

    /// Whether a directory is at `path`, or a file is at one of its parent
    /// directories.
    private func isBlocked(_ path: String) -> Bool {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: app.appendingPathComponent(path).path, isDirectory: &isDirectory),
            isDirectory.boolValue
        {
            return true
        }
        var parent = app
        for component in Self.components(path).dropLast() {
            parent.appendPathComponent(component)
            if fileManager.fileExists(atPath: parent.path, isDirectory: &isDirectory), !isDirectory.boolValue
            {
                return true
            }
        }
        return false
    }

    /// Each planned `.swift` file under `app/` paired with the first other
    /// `.swift` file under `app/`, planned earlier or present, that has its
    /// basename at another path; and, apart, the normalized paths of the
    /// create-if-missing files whose only twin is a present file, which are
    /// not collisions (ADR 0035 decision 2). Paths are compared after the
    /// same normalization, so a re-run is never its own twin.
    private func basenameCollisions(
        _ files: [GeneratedFile]
    ) -> (collisions: [GeneratorError.BasenameCollision], twinned: Set<String>) {
        let marked = Set(files.filter(\.createIfMissing).map { Self.normalized($0.path) })
        let planned = files.map { Self.normalized($0.path) }.filter(Self.isAppSwiftFile)
        guard !planned.isEmpty else { return ([], []) }
        var others: [String] = []
        if let enumerator = FileManager.default.enumerator(atPath: app.appendingPathComponent("app").path) {
            for case let relative as String in enumerator {
                let path = Self.normalized("app/" + relative)
                if Self.isAppSwiftFile(path), !planned.contains(path) { others.append(path) }
            }
        }
        others.sort()
        var collisions: [GeneratorError.BasenameCollision] = []
        var twinned: Set<String> = []
        var seen: [String] = []
        for path in planned where !seen.contains(path) {
            let basename = Self.components(path).last
            if let other = seen.first(where: { Self.components($0).last == basename }) {
                collisions.append(.init(path: path, other: other))
            } else if let other = others.first(where: { Self.components($0).last == basename }) {
                if marked.contains(path) {
                    twinned.insert(path)
                } else {
                    collisions.append(.init(path: path, other: other))
                }
            }
            seen.append(path)
        }
        return (collisions, twinned)
    }

    /// `path`'s components, without empty or `.` ones.
    private static func components(_ path: String) -> [String] {
        path.split(separator: "/").map(String.init).filter { $0 != "." }
    }

    /// `path` with its components joined by single slashes.
    private static func normalized(_ path: String) -> String {
        components(path).joined(separator: "/")
    }

    /// A `.swift` file under `app/`.
    private static func isAppSwiftFile(_ path: String) -> Bool {
        path.hasPrefix("app/") && path.hasSuffix(".swift")
    }
}

extension GeneratedFileWriter {
    /// What a generator prints: one status line per outcome, then, when
    /// there are any, the numbered steps to do by hand, laid out as
    /// `cumulus g auth` prints them (ADR 0029 decision 5).
    static func report(_ outcomes: [Outcome], steps: [String]) -> String {
        var text = outcomes.map { $0.line + "\n" }.joined()
        if !steps.isEmpty {
            let numbered = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
            text += "\nNext steps:\n\n" + numbered.joined(separator: "\n\n") + "\n\n"
        }
        return text
    }
}

/// `--force` and `--skip`, shared by every `cumulus g` generator. Rails
/// analogue: the generators' `--force` and `--skip` options.
struct WriteOptions: ParsableArguments {
    @Flag(help: "Overwrite files that already exist with different contents.")
    var force = false

    @Flag(help: "Keep files that already exist with different contents.")
    var skip = false

    /// The policy the flags select; `--skip` with `--force` is a usage error.
    /// Each command calls this from its own `validate()`.
    func policy() throws -> WritePolicy {
        switch (force, skip) {
        case (true, true): throw ValidationError("--force and --skip cannot be used together")
        case (true, false): return .force
        case (false, true): return .skip
        case (false, false): return .refuse
        }
    }
}
