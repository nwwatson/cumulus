import Foundation
import Testing

/// A new app's `AGENTS.md` sends a coding agent to the guide for its task
/// (ADR 0117), so it has to name every guide, and only guides that exist.
/// The check is here because no framework test may read `guides/` (ADR 0098).
@Suite struct AgentsFileTests {
    @Test("a new app's AGENTS.md names every guide once")
    func namesEveryGuide() throws {
        let guides = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = guides.appendingPathComponent("source").path
        let existing = try FileManager.default.contentsOfDirectory(atPath: source)
            .filter { $0.hasSuffix(".md") }

        let agents = try String(
            contentsOf: guides.deletingLastPathComponent()
                .appendingPathComponent("Sources/cumulus/AppTemplate/AGENTS.md"),
            encoding: .utf8)
        let named = agents.split(separator: "\n").compactMap { line in
            line.wholeMatch(of: /\| .+ \| `(?<file>[a-z-]+\.md)` \|/).map { String($0.file) }
        }
        #expect(named.sorted() == existing.sorted())
    }
}
