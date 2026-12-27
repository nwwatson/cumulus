import Foundation

/// The app's import map: which module names the browser can `import`, and
/// where each is served from (ADR 0011 decision 4).
///
/// Rails analogue: `config/importmap.rb` (importmap-rails) — `pin`,
/// `pin_all_from`. It diverges deliberately: Rails evaluates a Ruby file at
/// boot; here the map is a typed array literal the compiler checks, there is
/// no parser, and a pin that resolves to nothing is a boot error in
/// production rather than a 404 in the browser.
///
/// ```swift
/// let importmap: Importmap = [
///     .pin("application"),
///     .pin("@hotwired/turbo", to: "turbo.min.js"),
///     .pinAll(from: "app/javascript/controllers", under: "controllers"),
///     .pin("highlight.js", url: "https://cdn.jsdelivr.net/…", preload: false),
/// ]
/// try app.cumulus.assets.configure(importmap: importmap)
/// ```
public struct Importmap: Sendable, Equatable, ExpressibleByArrayLiteral {
    /// The pins in declaration order.
    public let pins: [Pin]

    public init(_ pins: [Pin]) {
        self.pins = pins
    }

    public init(arrayLiteral elements: Pin...) {
        self.pins = elements
    }

    /// One declaration of the map.
    public struct Pin: Sendable, Equatable {
        /// What the pin points at.
        enum Target: Sendable, Equatable {
            case asset(logicalPath: String)
            case url(String)
            case directory(String)
        }

        /// The module name (`"@hotwired/turbo"`); for ``pinAll(from:under:preload:)``
        /// the name prefix.
        public let name: String

        /// Whether a `<link rel="modulepreload">` is rendered for it.
        public let preload: Bool

        let target: Target

        /// Pins `name` to the asset at logical path `to` (default
        /// `"<name>.js"`), served digested in production.
        ///
        /// Rails analogue: `pin "name", to: "x.js"`.
        public static func pin(_ name: String, to logicalPath: String? = nil, preload: Bool = true) -> Pin {
            Pin(name: name, preload: preload, target: .asset(logicalPath: logicalPath ?? name + ".js"))
        }

        /// Pins `name` to an absolute URL, passed through unchanged and never
        /// digested.
        ///
        /// Rails analogue: `pin "name", to: "https://…"`.
        public static func pin(_ name: String, url: String, preload: Bool = true) -> Pin {
            Pin(name: name, preload: preload, target: .url(url))
        }

        /// Pins every `.js` file under `directory` as `<under>/<path>`, where
        /// `<path>` is the file's path below `directory` without `.js`. An
        /// `index.js` names its directory at any depth: directly in
        /// `directory` it is `<under>` itself, and `nested/index.js` is
        /// `<under>/nested`. When both `nested.js` and `nested/index.js`
        /// exist, `nested/index.js` is the one pinned. Both rules are
        /// importmap-rails' (`pin_all_from`).
        ///
        /// Rails analogue: `pin_all_from "dir", under: "name"`. `directory`
        /// must be a load path or inside one (`app/assets/<sub>`,
        /// `app/javascript`, `vendor/javascript`); it is resolved by string,
        /// with no filesystem access.
        public static func pinAll(from directory: String, under prefix: String, preload: Bool = true) -> Pin {
            Pin(name: prefix, preload: preload, target: .directory(directory))
        }
    }

    /// Throws ``AssetError/missingApplicationPin`` unless a pin is named
    /// `application` (the module the rendered tags import).
    public func validate() throws {
        let hasApplication = pins.contains { pin in
            guard pin.name == "application" else { return false }
            if case .directory = pin.target { return false }
            return true
        }
        guard hasApplication else { throw AssetError.missingApplicationPin }
    }

    /// A map resolved to served paths.
    public struct Resolution: Sendable, Equatable {
        /// One resolved module.
        public struct Entry: Sendable, Equatable {
            public var name: String
            public var path: String
            public var preload: Bool

            public init(name: String, path: String, preload: Bool) {
                self.name = name
                self.path = path
                self.preload = preload
            }
        }

        /// The modules in declaration order.
        public var imports: [Entry]

        /// Pins that resolved to nothing; the rest still resolve.
        public var problems: [AssetError]
    }

    /// Resolves the pins against `logicalPaths` (the assets the load paths
    /// hold), mapping each to `servedPath(logicalPath)`. Pure: walks pins in
    /// declaration order; a name pinned twice keeps the later declaration.
    public func resolve(
        logicalPaths: some Sequence<String>, servedPath: (String) -> String
    ) -> Resolution {
        let candidates = Set(logicalPaths)
        var imports: [Resolution.Entry] = []
        var problems: [AssetError] = []

        func add(_ entry: Resolution.Entry) {
            imports.removeAll { $0.name == entry.name }
            imports.append(entry)
        }

        for pin in pins {
            switch pin.target {
            case .asset(let logicalPath):
                if candidates.contains(logicalPath) {
                    add(.init(name: pin.name, path: servedPath(logicalPath), preload: pin.preload))
                } else {
                    problems.append(.unresolvedPin(name: pin.name, logicalPath: logicalPath))
                }
            case .url(let url):
                add(.init(name: pin.name, path: url, preload: pin.preload))
            case .directory(let directory):
                guard let prefix = AssetLoadPaths.logicalPrefix(of: directory) else {
                    problems.append(.pinAllOutsideLoadPaths(directory: directory))
                    continue
                }
                var matches: [(entry: Resolution.Entry, logicalPath: String)] = []
                for logicalPath in candidates
                where logicalPath.hasPrefix(prefix) && logicalPath.hasSuffix(".js") {
                    let relative = String(logicalPath.dropFirst(prefix.count).dropLast(3))
                    guard !relative.isEmpty else { continue }
                    let name: String
                    if relative == "index" {
                        name = pin.name
                    } else if relative.hasSuffix("/index") {
                        name = pin.name + "/" + relative.dropLast(6)
                    } else {
                        name = pin.name + "/" + relative
                    }
                    let entry = Resolution.Entry(
                        name: name, path: servedPath(logicalPath), preload: pin.preload)
                    matches.append((entry, logicalPath))
                }
                if matches.isEmpty {
                    problems.append(.unresolvedDirectory(directory: directory))
                }
                // Same name (`nested.js`, `nested/index.js`): the greater logical
                // path is added last and wins, as in importmap-rails.
                let sorted = matches.sorted {
                    ($0.entry.name, $0.logicalPath) < ($1.entry.name, $1.logicalPath)
                }
                for match in sorted { add(match.entry) }
            }
        }
        return Resolution(imports: imports, problems: problems)
    }
}
