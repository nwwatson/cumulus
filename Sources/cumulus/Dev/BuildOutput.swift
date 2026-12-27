import Foundation

/// Tidies what `swift build` writes to stderr, line by line, so a mistake in
/// a template reads as one short error at a path an editor can open (#662):
///
/// - The failed compile command, several screens of flags that SwiftPM prints
///   around the error, is left out.
/// - A template error's `layouts.application.html:12:35:` becomes the file's
///   path. swiftc must be given the dotted name (see `PragmaFileName` in
///   CumulusTemplates), so the translation is made here.
///
/// Every other line passes through as it came, colors included. Only
/// patterns known from real output are touched, so a change in SwiftPM's
/// wording shows too much rather than hiding an error.
///
/// Rails analogue: none — ERB is compiled in-process, and its errors name
/// the template.
struct BuildOutput {
    /// Pragma name (`posts.show.html`) → absolute path of the view.
    private let views: [String: String]
    /// The headings of the compile commands left out, kept for ``finish(failed:)``.
    private var droppedHeadings: [String] = []
    private var sawLocatedError = false
    private var skipping: Skip?

    private enum Skip {
        /// The indented rest of a command line.
        case indented
        /// The one line after `Failed frontend command:`.
        case oneLine
    }

    /// `views` maps each pragma name to a path; see ``viewPaths(app:)``.
    init(views: [String: String]) {
        self.views = views
    }

    /// The text to print for `line` (no newline), or `nil` to leave it out.
    mutating func filter(_ line: String) -> String? {
        let plain = Self.withoutColors(line)
        switch skipping {
        case .oneLine:
            skipping = nil
            return nil
        case .indented:
            if plain.hasPrefix("    ") { return nil }
            skipping = nil
        case nil:
            break
        }
        if plain == "Failed frontend command:" {
            skipping = .oneLine
            return nil
        }
        if plain.hasPrefix("error: "), let end = plain.range(of: ". Command line:") {
            skipping = .indented
            let heading = String(plain[..<end.lowerBound])
            // A compile that failed says why below; another command (a link,
            // a build tool) may not, so its heading stays.
            guard plain.hasPrefix("error: Swift") else { return heading }
            droppedHeadings.append(heading)
            return nil
        }
        return translated(line, plain: plain)
    }

    /// What to print after the last line: the headings left out, when the
    /// build failed and no error with a location explained it.
    func finish(failed: Bool) -> [String] {
        failed && !sawLocatedError ? droppedHeadings : []
    }

    /// `line` with the view's path for its pragma name, when it starts with
    /// `<name>:<line>:<column>:`.
    private mutating func translated(_ line: String, plain: String) -> String {
        guard let match = plain.prefixMatch(of: /([^:]+):\d+:\d+: (error)?/) else { return line }
        if match.output.2 != nil { sawLocatedError = true }
        let name = String(match.output.1)
        guard let path = views[name], let range = line.range(of: name) else { return line }
        return line.replacingCharacters(in: range, with: path)
    }

    /// `line` without its ANSI color sequences.
    private static func withoutColors(_ line: String) -> String {
        line.replacing(/\u{1B}\[[0-9;]*m/, with: "")
    }

    /// Every file under the app's `app/views`, keyed by the name the build
    /// tool writes into `#sourceLocation`: the path below the views root with
    /// `.` for `/`. A copy of CumulusTemplates' `PragmaFileName.derive`, which
    /// the CLI does not link; `BuildOutputTests` checks them against each
    /// other.
    static func viewPaths(app: URL) -> [String: String] {
        let root = app.appendingPathComponent("app/views").standardizedFileURL.path
        var paths: [String: String] = [:]
        for case let relative as String in FileManager.default.enumerator(atPath: root) ?? .init() {
            paths[relative.replacingOccurrences(of: "/", with: ".")] = root + "/" + relative
        }
        return paths
    }
}
