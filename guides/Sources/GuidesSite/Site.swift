import Foundation

/// The guides site: every `source/*.md`, read and checked.
///
/// Rails analogue: `RailsGuides::Generator`. The divergence is that a sample
/// is compiled: its text is in the Markdown, and `extract()` writes it out.
public struct Site {
    let root: URL
    /// The guides that are written, in the site's order.
    let guides: [Guide]
    /// The same guides by group, without the groups that have none yet.
    let groups: [GroupedGuides]

    /// Reads every guide under `root`, the `guides/` directory. Throws
    /// `GuideErrors` with all of their faults.
    public init(root: URL) throws {
        try self.init(root: root, groups: GuideGroup.all)
    }

    init(root: URL, groups: [GuideGroup]) throws {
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
        let slugs = groups.flatMap(\.slugs)
        for guide in guides where !slugs.contains(guide.slug) {
            let message = "no group has this guide: add \"\(guide.slug)\" to GuideGroup.all"
            errors.append(GuideError(file: "source/\(guide.slug).md", line: 1, message: message))
        }
        if errors.isEmpty { errors = Self.linkFaults(in: guides) }
        guard errors.isEmpty else { throw GuideErrors(errors: errors) }
        self.root = root
        self.groups = groups.map { group in
            GroupedGuides(
                name: group.name,
                guides: group.slugs.compactMap { slug in guides.first { $0.slug == slug } })
        }.filter { !$0.guides.isEmpty }
        self.guides = self.groups.flatMap(\.guides)
    }

    /// Links that lead nowhere, and a "What's next" that does not name two or
    /// three guides. While there are fewer than three, it names those there are.
    private static func linkFaults(in guides: [Guide]) -> [GuideError] {
        var errors: [GuideError] = []
        for guide in guides {
            func fail(_ line: Int, _ message: String) {
                errors.append(GuideError(file: "source/\(guide.slug).md", line: line, message: message))
            }
            for link in guide.links {
                guard let target = guides.first(where: { $0.slug == link.slug }) else {
                    fail(link.line, "there is no guide \(link.slug).md")
                    continue
                }
                if let anchor = link.anchor, !target.sections.contains(where: { $0.anchor == anchor }) {
                    fail(link.line, "\(link.slug).md has no section #\(anchor)")
                }
            }
            let next = Set(guide.links.filter(\.isNext).map(\.slug)).subtracting([guide.slug])
            let least = min(2, guides.count - 1)
            if !(least...3).contains(next.count) {
                let wanted = least == 2 ? "two or three" : least == 1 ? "the other" : "at most three"
                fail(
                    guide.nextLine,
                    "\"\(GuideShape.end)\" links to \(wanted) guide\(least == 1 ? "" : "s"), not \(next.count)"
                )
            }
        }
        return errors
    }

    /// Compiles every block that is meant to fail, and every earlier version
    /// of a guide's files, with the products of a built package
    /// (`swift build --show-bin-path`). Returns how many failing blocks there
    /// are. Throws `GuideErrors` for those that compile or give another error,
    /// and for earlier versions that do not compile.
    public func checkFailing(bin: URL) throws -> Int {
        let products = BuildProducts(bin: bin, build: root.appendingPathComponent(".build"))
        let check = FailingBlockCheck(root: root, products: products)
        let errors = try guides.flatMap { try check.earlierFaults(in: $0) + check.faults(in: $0) }
        guard errors.isEmpty else { throw GuideErrors(errors: errors) }
        return guides.map(\.failing.count).reduce(0, +)
    }

    /// Writes the site to `output`: plain files with relative links, so it
    /// reads from any host, any base path, or a local folder.
    public func write(to output: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        func write(_ text: String, _ name: String) throws {
            try text.write(to: output.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        for (index, guide) in guides.enumerated() {
            let page = GuidesShow(
                guide: guide, groups: groups,
                previous: index > 0 ? guides[index - 1] : nil,
                next: index + 1 < guides.count ? guides[index + 1] : nil)
            try write(page.renderedHTML(), "\(guide.slug).html")
            try write(guide.markdown, "\(guide.slug).md")
        }
        try write(GuidesIndex(groups: groups).renderedHTML(), "index.html")
        try write(AgentIndex(groups: groups).text, "llms.txt")
        try write(SearchIndex(guides: guides).script(), "search-index.js")
        for asset in ["guides.css", "search.js"] {
            let data = try Data(contentsOf: root.appendingPathComponent("assets/\(asset)"))
            try data.write(to: output.appendingPathComponent(asset))
        }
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
    /// `source/writes.md:14:9: error: …`.
    ///
    /// swiftc names a template by its view path with dots
    /// (`posts.show.html:3:26:`, `PragmaFileName`), which does not say whose
    /// it is, so two guides with the same view path are both named.
    public func guideErrors(in log: String) -> [String] {
        var found: [String] = []
        for guide in guides {
            let samples = Dictionary(uniqueKeysWithValues: guide.samples.map { ($0.path, $0) })
            for place in guide.places(in: log, samples: samples) {
                let error = "source/\(guide.slug).md:\(place.line):\(place.column): error: \(place.message)"
                if !found.contains(error) { found.append(error) }
            }
        }
        return found
    }
}

extension Guide {
    /// Where a compiler's errors are in this guide's Markdown, for a log of
    /// compiling `samples`.
    func places(in log: String, samples: [String: Sample]) -> [(line: Int, column: Int, message: String)] {
        var found: [(line: Int, column: Int, message: String)] = []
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
            for (name, sample) in samples.sorted(by: { $0.key < $1.key })
            where sample.origins.indices.contains(number - 1) {
                let pragma = sample.path.firstRange(of: "/views/").map {
                    String(sample.path[$0.upperBound...]).replacing("/", with: ".")
                }
                guard file.hasSuffix("/\(name)") || file == name || file == pragma else { continue }
                let origin = sample.origins[number - 1]
                found.append((origin.line, origin.isHidden ? column + 2 : column, String(match.4)))
            }
        }
        return found
    }
}
