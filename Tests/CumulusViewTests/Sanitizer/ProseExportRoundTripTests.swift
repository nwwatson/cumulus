import Foundation
import Testing

@testable import CumulusView

/// ADR 0031 acceptance criterion 5: every Prose body passes through the
/// sanitizer with nothing removed. Runs only when `CUMULUS_PROSE_EXPORT_DIR`
/// names a `prose:export` directory; an export holds real content and is
/// never committed. `docs/security/html-sanitizer-audit.md` records which
/// export it last ran against. #476 (prose-swift) deleted the export script,
/// so this test runs only against an export produced from git history.
@Suite("Prose export round-trip")
struct ProseExportRoundTripTests {
    static var exportDirectory: String? {
        ProcessInfo.processInfo.environment["CUMULUS_PROSE_EXPORT_DIR"]
    }

    @Test(
        "every exported post and page body sanitizes with nothing removed",
        .enabled("CUMULUS_PROSE_EXPORT_DIR is not set") { Self.exportDirectory != nil })
    func roundTrip() throws {
        let directory = URL(fileURLWithPath: try #require(Self.exportDirectory))
        let sanitizer = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])
        var records = 0
        for file in ["posts.jsonl", "pages.jsonl"] {
            let text = String(
                decoding: try Data(contentsOf: directory.appendingPathComponent(file)), as: UTF8.self)
            for line in text.split(separator: "\n") where !line.isEmpty {
                let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
                let record = try #require(object as? [String: Any], "\(file): a line is not an object")
                let slug = record["slug"] as? String ?? "(no slug)"
                let html = try #require(record["content_html"] as? String, "\(file) \(slug): no content_html")
                records += 1
                let removals = sanitizer.removals(in: html)
                #expect(removals.isEmpty, "\(file) \(slug): \(removals)")
            }
        }
        #expect(records > 0, "the export has no posts or pages")
    }
}
