import Foundation
import Testing

/// The harness testing itself (#9): every failure mode gets a deliberately
/// wrong fixture, so a silent comparison can never masquerade as a green run.
@Suite("Golden harness")
struct GoldenHarnessTests {
    private func fixture(_ name: String) -> GoldenFixture {
        GoldenFixture(
            name: name,
            directory: GoldenCorpus.harnessFixtures.appendingPathComponent(name, isDirectory: true)
        )
    }

    @Test("a correct fixture reports no failures")
    func passingFixture() {
        #expect(GoldenRunner.check(fixture("passing")).isEmpty)
    }

    @Test("a changed token stream fails with a readable diff")
    func mismatchProducesDiff() throws {
        let failures = GoldenRunner.check(fixture("mismatched-tokens"))
        let message = try #require(failures.first)

        #expect(failures.count == 1)
        #expect(message.contains("expected.tokens"))
        #expect(message.contains("--- expected"))
        #expect(message.contains("+++ actual"))
        // The wrong line is removed and the right one added — not just a
        // "files differ" verdict.
        #expect(message.contains("- 1:5 interpolation \"post.headline\""))
        #expect(message.contains("+ 1:5 interpolation \"post.title\""))
    }

    @Test("a pinned diagnostic passes when it still fires")
    func diagnosticsFixtureKind() {
        #expect(GoldenRunner.check(fixture("pinned-diagnostics")).isEmpty)
    }

    @Test("a fixture rejected at codegen, pinning only diagnostics, passes")
    func rejectedAtCodegenFixtureKind() {
        #expect(GoldenRunner.check(fixture("rejected-at-codegen")).isEmpty)
    }

    @Test("a compile failure with nothing pinned is a failure")
    func unpinnedDiagnostics() throws {
        let message = try #require(GoldenRunner.check(fixture("unpinned-diagnostics")).first)
        #expect(message.contains("no expected.diagnostics is checked in"))
        #expect(message.contains("Unterminated"))
    }

    @Test("pinned diagnostics that stop firing is a failure")
    func unexpectedSuccess() throws {
        let message = try #require(GoldenRunner.check(fixture("unexpected-success")).first)
        #expect(message.contains("compiled cleanly"))
    }

    @Test("pinning a stage the compiler cannot run is a failure")
    func unavailableStage() throws {
        let message = try #require(GoldenRunner.check(fixture("unavailable-stage")).first)
        #expect(message.contains("expected.html"))
        #expect(message.contains("cannot run"))
    }

    @Test("a fixture pinning nothing is a failure")
    func noExpectations() throws {
        let message = try #require(GoldenRunner.check(fixture("no-expectations")).first)
        #expect(message.contains("no expectations checked in"))
    }

    @Test("a PENDING marker beside a real expectation is a failure")
    func stalePending() throws {
        let message = try #require(GoldenRunner.check(fixture("stale-pending")).first)
        #expect(message.contains("marked PENDING"))
        #expect(message.contains("expected.tokens"))
    }

    @Test("a PENDING fixture with no expectations passes")
    func pendingFixture() {
        #expect(GoldenRunner.check(fixture("pending")).isEmpty)
    }

    @Test("update mode refuses to bless a PENDING fixture")
    func updateSkipsPending() throws {
        #expect(try GoldenRunner.update(fixture("pending")).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture("pending").url(for: .tokens).path))
    }

    @Test("update mode rewrites the expectation in place")
    func updateModeBlessesOutput() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture("mismatched-tokens").directory, to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "mismatched-tokens", directory: scratch)
        #expect(!GoldenRunner.check(copy).isEmpty)

        // Update mode blesses every stage the compiler can run *and the input
        // compiles cleanly enough to reach*, in pipeline order — which is how
        // a fixture picks up a stage as one lands. A rejected fixture is
        // covered separately by updateModeIsDiagnosticOnlyWhenRejected.
        let touched = try GoldenRunner.update(copy)
        #expect(touched == ["expected.tokens", "expected.ast", "expected.swift"])
        #expect(GoldenRunner.check(copy).isEmpty)

        let blessed = try String(contentsOf: copy.url(for: .tokens), encoding: .utf8)
        #expect(blessed.contains("interpolation \"post.title\""))
        #expect(blessed.hasSuffix("\n"), "expectations end with exactly one newline")

        // Idempotent: a second pass touches nothing.
        #expect(try GoldenRunner.update(copy).isEmpty)
    }

    /// A rejected fixture pins only its diagnostics. The lexer and parser
    /// accept this input — `produce` could describe both — and update mode
    /// must not bless output for stages nobody chose to pin (#36).
    @Test("update mode on a rejected fixture writes only expected.diagnostics")
    func updateModeIsDiagnosticOnlyWhenRejected() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(
            at: fixture("rejected-at-codegen").directory,
            to: scratch
        )
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "rejected-at-codegen", directory: scratch)

        // The scratch copy already holds the committed expected.diagnostics;
        // delete it so the first update below actually has something to
        // write, or `touched` comes back empty and proves nothing.
        try FileManager.default.removeItem(at: copy.diagnosticsURL)

        let touched = try GoldenRunner.update(copy)
        #expect(touched == ["expected.diagnostics"])

        let listing = try FileManager.default.contentsOfDirectory(atPath: scratch.path).sorted()
        #expect(listing == ["expected.diagnostics", "input.html"])

        #expect(GoldenRunner.check(copy).isEmpty)

        // Idempotent: a second pass touches nothing.
        #expect(try GoldenRunner.update(copy).isEmpty)

        let diagnostics = try String(contentsOf: copy.diagnosticsURL, encoding: .utf8)
        #expect(diagnostics.contains("error: An interpolation inside a tag"))
    }

    @Test("a fixture rejected at the parser, pinning only diagnostics, passes")
    func rejectedAtParserFixtureKind() {
        #expect(GoldenRunner.check(fixture("rejected-at-parser")).isEmpty)
    }

    /// Check mode's mirror of #36's update-mode rule: any stage file beside a
    /// rejected fixture is refused, whether it still matches what the lexer
    /// or parser make of the input (the tokens copy below), has drifted (the
    /// ast copy), or was never producible at all (the swift copy — the one
    /// the old "produced nothing" branch handled) — none of the three reads
    /// "output changed." nor "produced nothing" (#68).
    @Test(
        "check mode refuses every stale stage file beside a codegen-rejected fixture"
    )
    func checkModeRefusesStaleStagesBesideCodegenRejection() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(
            at: fixture("rejected-at-codegen").directory,
            to: scratch
        )
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "rejected-at-codegen", directory: scratch)
        let output = try GoldenRunner.compile(copy)
        #expect(output.hasErrors)

        let tokens = try #require(output.stages[.tokens])
        try tokens.write(to: copy.url(for: .tokens), atomically: true, encoding: .utf8)

        let ast = try #require(output.stages[.ast])
        try (ast + "\n// DRIFT\n").write(to: copy.url(for: .ast), atomically: true, encoding: .utf8)

        // expected.swift is the one stage the old "produced nothing"
        // branch could reach here: codegen refused the input, so
        // `produce(.swift)` is nil. Writing it proves the two messages
        // are reconciled into one, not stacked.
        #expect(output.stages[.swift] == nil)
        try "// stale\n".write(to: copy.url(for: .swift), atomically: true, encoding: .utf8)

        let failures = GoldenRunner.check(copy)
        #expect(failures.count == 3)
        #expect(failures.allSatisfy { $0.contains("pins only expected.diagnostics") })
        #expect(failures.contains { $0.contains("rejected-at-codegen/expected.tokens") })
        #expect(failures.contains { $0.contains("rejected-at-codegen/expected.ast") })
        #expect(failures.contains { $0.contains("rejected-at-codegen/expected.swift") })
        #expect(!failures.contains { $0.contains("output changed") })
        #expect(!failures.contains { $0.contains("produced nothing") })

        #expect(try GoldenRunner.update(copy).isEmpty)
        #expect(FileManager.default.fileExists(atPath: copy.url(for: .tokens).path))
        #expect(FileManager.default.fileExists(atPath: copy.url(for: .ast).path))
        #expect(FileManager.default.fileExists(atPath: copy.url(for: .swift).path))

        try FileManager.default.removeItem(at: copy.url(for: .tokens))
        try FileManager.default.removeItem(at: copy.url(for: .ast))
        try FileManager.default.removeItem(at: copy.url(for: .swift))
        #expect(GoldenRunner.check(copy).isEmpty)
    }

    @Test(
        "check mode refuses a stale expected.tokens beside a parser-rejected fixture"
    )
    func checkModeRefusesStaleTokensBesideParserRejection() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(
            at: fixture("rejected-at-parser").directory,
            to: scratch
        )
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "rejected-at-parser", directory: scratch)
        let output = try GoldenRunner.compile(copy)
        #expect(output.stages[.tokens] != nil)
        #expect(output.stages[.ast] == nil)

        let tokens = try #require(output.stages[.tokens])
        try tokens.write(to: copy.url(for: .tokens), atomically: true, encoding: .utf8)

        let failures = GoldenRunner.check(copy)
        #expect(failures.count == 1)
        let message = try #require(failures.first)
        #expect(message.contains("rejected-at-parser/expected.tokens"))
        #expect(message.contains("pins only expected.diagnostics"))

        try FileManager.default.removeItem(at: copy.url(for: .tokens))
        #expect(GoldenRunner.check(copy).isEmpty)
    }

    /// A warning is not a rejection: the input compiles, so every stage is
    /// blessed beside the pinned warning — the `error:`-only rule from #8.
    @Test("update mode on a fixture that only warns still blesses every stage")
    func updateModeBlessesStagesBesideWarning() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture("pinned-warning").directory, to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "pinned-warning", directory: scratch)

        let touched = try GoldenRunner.update(copy)
        #expect(touched == ["expected.tokens", "expected.ast", "expected.swift"])
        #expect(GoldenRunner.check(copy).isEmpty)

        // Idempotent: a second pass touches nothing.
        #expect(try GoldenRunner.update(copy).isEmpty)
    }

    @Test("update mode removes a diagnostic that no longer fires")
    func updateModeRemovesStaleDiagnostics() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture("unexpected-success").directory, to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let copy = GoldenFixture(name: "unexpected-success", directory: scratch)
        let touched = try GoldenRunner.update(copy)

        #expect(touched.contains("expected.diagnostics (removed)"))
        #expect(!FileManager.default.fileExists(atPath: copy.diagnosticsURL.path))
        #expect(GoldenRunner.check(copy).isEmpty)
    }

    /// A companion template (`GoldenHarnessFixtures/companion/part.html`) is
    /// compiler input too: it runs as its own case, with its expectations
    /// beside it under its stem (`part.expected.swift`). One a directory down
    /// (`layout-basic/layouts/public.html`) is compiled by its
    /// fixture-relative view path, so a `layouts/` companion derives
    /// `Layouts.<Name>` exactly as an app's layout does.
    @Test("a companion template is discovered and checked as its own fixture")
    func companionTemplates() throws {
        let discovered = GoldenFixture.discover(in: GoldenCorpus.harnessFixtures)
        let names = discovered.map(\.name)
        #expect(names.contains("companion"))
        #expect(names.contains("companion/part"))

        let part = try #require(discovered.first { $0.name == "companion/part" })
        #expect(part.inputURL.lastPathComponent == "part.html")
        #expect(part.url(for: .tokens).lastPathComponent == "part.expected.tokens")
        #expect(part.diagnosticsURL.lastPathComponent == "part.expected.diagnostics")
        #expect(GoldenRunner.check(part).isEmpty)

        let primary = try #require(discovered.first { $0.name == "companion" })
        #expect(primary.url(for: .tokens).lastPathComponent == "expected.tokens")
        #expect(primary.viewPath == "companion.html")
        #expect(GoldenRunner.check(primary).isEmpty)

        #expect(part.viewPath == "companion/part.html")

        let wrapper = try #require(discovered.first { $0.name == "companion/layouts/wrapper" })
        #expect(wrapper.inputFileName == "layouts/wrapper.html")
        #expect(wrapper.viewPath == "layouts/wrapper.html")
        #expect(wrapper.url(for: .swift).path.hasSuffix("companion/layouts/wrapper.expected.swift"))
        #expect(wrapper.pendingURL == primary.pendingURL)
        #expect(GoldenRunner.check(wrapper).isEmpty)
        let swift = try #require(try GoldenRunner.compile(wrapper).stages[.swift])
        #expect(swift.contains("extension Layouts {\n    struct Wrapper: Layout {"))
        #expect(swift.contains(#"#sourceLocation(file: "companion/layouts/wrapper.html", line: 1)"#))
    }

    /// A primary is `input.<ext>` for any template extension (ADR 0012): the
    /// fixture compiles under `<name>.<ext>`, so the format comes from the same
    /// view path an app's would, and the pragmas and diagnostics carry it.
    @Test("a non-HTML primary is discovered and named with its extension")
    func aNonHTMLPrimaryIsDiscoveredAndNamedWithItsExtension() throws {
        let discovered = GoldenFixture.discover(in: GoldenCorpus.harnessFixtures)
        let text = try #require(discovered.first { $0.name == "text-primary" })
        #expect(!discovered.contains { $0.name.hasPrefix("text-primary/") })
        #expect(text.inputFileName == "input.txt")
        #expect(text.viewPath == "text-primary.txt")
        #expect(GoldenCompiler.path(of: text) == "text-primary.txt")
        #expect(fixture("text-primary").inputFileName == "input.txt")
        #expect(GoldenRunner.check(text).isEmpty)

        let swift = try #require(try GoldenRunner.compile(text).stages[.swift])
        #expect(swift.contains(#"#sourceLocation(file: "text-primary.txt", line: 1)"#))
        #expect(swift.contains("struct TextPrimary: TextTemplate {"))
    }

    @Test("two primaries in one fixture is a failure")
    func twoPrimariesInOneFixtureIsAFailure() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cumulus-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture("passing").directory, to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try "<h1>{ post.title }</h1>\n".write(
            to: scratch.appendingPathComponent("input.txt"), atomically: true, encoding: .utf8)

        let copy = GoldenFixture(name: "passing", directory: scratch)
        let failures = GoldenRunner.check(copy)
        #expect(failures.count == 1)
        let message = try #require(failures.first)
        #expect(message.contains("input.html, input.txt"))
        #expect(message.contains("exactly one"))
        // Update mode cannot bless either input, so it fails rather than
        // silently skipping the fixture.
        #expect(throws: GoldenFixture.AmbiguousPrimary.self) { try GoldenRunner.update(copy) }
    }

    /// A warning is a diagnostic like any other: a fixture that compiles and
    /// warns with no `expected.diagnostics` checked in is a failure rather
    /// than a silent pass. No false positive on a warning-free fixture:
    /// `passingFixture` covers it.
    @Test("a fixture that warns with nothing pinned is a failure")
    func unexpectedWarning() throws {
        let failures = GoldenRunner.check(fixture("unexpected-warning"))
        let message = try #require(failures.first)

        #expect(failures.count == 1)
        #expect(message.contains("no expected.diagnostics is checked in"))
        #expect(message.contains("warning:"))
        #expect(message.contains("children: Slot"))
    }

    @Test("a fixture that warns passes when the warning is pinned")
    func pinnedWarning() {
        #expect(GoldenRunner.check(fixture("pinned-warning")).isEmpty)
    }

    @Test("the diff marks only the lines that moved")
    func diffFormatting() {
        let diff = GoldenDiff.format(expected: "a\nb\nc", actual: "a\nx\nc", label: "expected.tokens")
        #expect(diff.contains("  a"))
        #expect(diff.contains("- b"))
        #expect(diff.contains("+ x"))
        #expect(diff.contains("  c"))
    }
}
