import Foundation

/// The guides site: every `source/*.md`, read and checked.
///
/// Rails analogue: `RailsGuides::Generator`. The divergence is that a sample
/// is compiled: its text is in the Markdown, and `extract()` writes it out.
public struct Site {
    let root: URL
    let guides: [Guide]

    /// Reads every guide under `root`, the `guides/` directory. Throws
    /// `GuideErrors` with all of their faults.
    public init(root: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("source").path)
        var guides: [Guide] = []
        var errors: [GuideError] = []
        for file in files.sorted() where file.hasSuffix(".md") {
            do {
                guides.append(try Guide.load(slug: String(file.dropLast(3)), root: root))
            } catch let error as GuideErrors {
                errors += error.errors
            }
        }
        guard errors.isEmpty else { throw GuideErrors(errors: errors) }
        self.root = root
        self.guides = guides
    }

    /// Writes the site to `output`: plain files with relative links, so it
    /// reads from any host, any base path, or a local folder.
    public func write(to output: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        for guide in guides {
            let page = GuidesShow(guide: guide).renderedHTML()
            try page.write(
                to: output.appendingPathComponent("\(guide.slug).html"), atomically: true, encoding: .utf8)
        }
        let index = GuidesIndex(guides: guides).renderedHTML()
        try index.write(to: output.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let css = try Data(contentsOf: root.appendingPathComponent("assets/guides.css"))
        try css.write(to: output.appendingPathComponent("guides.css"))
    }

    /// Writes every guide's code blocks to the files they name, under
    /// `Samples/`, for the compiler. Returns the guides' modules. An
    /// unchanged file is not written again, so the next build skips it, and a
    /// file no guide names any more is removed.
    public func extract() throws -> [String] {
        let files = FileManager.default
        let directory = root.appendingPathComponent("Samples")
        let samples = guides.flatMap(\.samples)
        let paths = Set(samples.map(\.path))
        for path in (try? files.subpathsOfDirectory(atPath: directory.path)) ?? [] {
            let url = directory.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                !paths.contains("Samples/\(path)")
            else { continue }
            try files.removeItem(at: url)
        }
        for sample in samples {
            let url = root.appendingPathComponent(sample.path)
            if let old = try? String(contentsOf: url, encoding: .utf8), old == sample.source { continue }
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sample.source.write(to: url, atomically: true, encoding: .utf8)
        }
        return guides.filter { !$0.samples.isEmpty }.map(\.module)
    }

    /// The errors in a compiler's or swift-format's output that come from a
    /// guide's code, each at its line in the Markdown:
    /// `source/trial.md:14:9: error: …`.
    ///
    /// swiftc names a template by its view path with dots
    /// (`posts.show.html:3:26:`, `PragmaFileName`), which does not say whose
    /// it is, so two guides with the same view path are both named.
    public func guideErrors(in log: String) -> [String] {
        var found: [String] = []
        // The compiler colours its output even into a pipe.
        let log = log.replacing(#/\u{1B}\[[0-9;]*m/#, with: "")
        for line in log.split(separator: "\n") {
            // The second form is a missing module's:
            // `error: A.swift:3:8 unable to resolve module dependency: 'X'`.
            guard
                let match = line.firstMatch(of: #/^([^:]+):(\d+):(\d+): error: (.*)/#)
                    ?? line.firstMatch(of: #/^error: ([^:]+):(\d+):(\d+) (.*)/#),
                let number = Int(match.2), let column = Int(match.3)
            else { continue }
            let file = String(match.1)
            for guide in guides {
                for sample in guide.samples where sample.origins.indices.contains(number - 1) {
                    let pragma = sample.path.firstRange(of: "/views/").map {
                        String(sample.path[$0.upperBound...]).replacing("/", with: ".")
                    }
                    guard file.hasSuffix("/\(sample.path)") || file == sample.path || file == pragma else {
                        continue
                    }
                    let origin = sample.origins[number - 1]
                    let at = "\(origin.line):\(origin.isHidden ? column + 2 : column)"
                    let error = "source/\(guide.slug).md:\(at): error: \(match.4)"
                    if !found.contains(error) { found.append(error) }
                }
            }
        }
        return found
    }
}
