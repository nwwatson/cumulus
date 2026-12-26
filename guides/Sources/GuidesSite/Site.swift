import Foundation

/// The guides site: every `source/*.md`, read and checked.
///
/// Rails analogue: `RailsGuides::Generator`. The divergence is that a sample
/// is a region of a file the compiler builds, not text in the Markdown.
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

    /// The guides that show a line of a sample, for each `path:line:` in a
    /// compiler's error output: `source/trial.md:12 shows Samples/Trial/Post.swift:9`.
    ///
    /// swiftc names a template by its view path with dots
    /// (`posts.show.html:3:26:`, `PragmaFileName`), which does not say whose
    /// it is, so two guides with the same view path are both named.
    public func guidesShowing(errorsIn log: String) -> [String] {
        var notes: [String] = []
        for line in log.split(separator: "\n") where line.contains("error:") {
            let parts = line.split(separator: ":", maxSplits: 2)
            guard parts.count == 3, let number = Int(parts[1]) else { continue }
            let file = String(parts[0])
            for guide in guides {
                for (sample, at) in guide.samples where sample.lines.contains(number) {
                    let pragma = sample.path.firstRange(of: "/views/").map {
                        String(sample.path[$0.upperBound...]).replacing("/", with: ".")
                    }
                    guard file.hasSuffix("/\(sample.path)") || file == pragma else {
                        continue
                    }
                    let note = "source/\(guide.slug).md:\(at) shows \(sample.path):\(number)"
                    if !notes.contains(note) { notes.append(note) }
                }
            }
        }
        return notes
    }
}
