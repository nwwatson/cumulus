import Foundation
import Testing

/// The compiler's contract. Every fixture under `Goldens/` runs as its own
/// test case; see `.claude/commands/golden.md` for the authoring loop.
@Suite("Golden files")
struct GoldenTests {
    @Test("the corpus is not empty")
    func corpusIsNotEmpty() {
        #expect(!GoldenFixture.all.isEmpty, "no fixtures found under \(GoldenCorpus.goldens.path)")
    }

    @Test(arguments: GoldenFixture.all)
    func fixture(_ fixture: GoldenFixture) throws {
        if let reason = fixture.pendingReason {
            // Input-only fixtures pin syntax ahead of the stage that compiles
            // them; they are checked for contradictions, then skipped.
            for failure in GoldenRunner.check(fixture) {
                Issue.record(Comment(rawValue: failure))
            }
            print("golden: \(fixture.name) pending — \(reason)")
            return
        }

        guard !GoldenRunner.isUpdating else {
            let touched = try GoldenRunner.update(fixture)
            if !touched.isEmpty {
                print("golden: rewrote \(fixture.name)/{\(touched.joined(separator: ", "))}")
            }
            return
        }

        for failure in GoldenRunner.check(fixture) {
            Issue.record(Comment(rawValue: failure))
        }
    }
}
