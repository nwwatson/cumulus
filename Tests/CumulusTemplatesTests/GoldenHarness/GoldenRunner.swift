import Foundation

/// Runs one fixture: compile the input, then either compare every checked-in
/// expectation (check mode) or rewrite them (update mode).
enum GoldenRunner {
    /// Set `CUMULUS_UPDATE_GOLDENS=1` to bless the current output. CI never
    /// sets it — see .github/workflows/ci.yml.
    static var isUpdating: Bool {
        ProcessInfo.processInfo.environment["CUMULUS_UPDATE_GOLDENS"] == "1"
    }

    /// What the compiler produced for a fixture, before any comparison.
    struct Output {
        var stages: [GoldenStage: String] = [:]
        var unavailable: Set<GoldenStage> = []
        var diagnostics: String?
        /// `warning: line:col: message` lines, filled only when the Swift stage
        /// produced output. A golden fixture must leave this empty: the harness
        /// has no warning channel until #8.
        var warnings: [String] = []
    }

    static func compile(_ fixture: GoldenFixture) throws -> Output {
        let source = try fixture.source()
        var output = Output()

        for stage in GoldenStage.allCases {
            do {
                if let produced = try GoldenCompiler.produce(stage, fixture: fixture, source: source) {
                    output.stages[stage] = produced
                } else {
                    output.unavailable.insert(stage)
                }
            } catch {
                // Diagnostics are the shared failure channel: the first stage
                // to throw ends the run, exactly as the real compiler would.
                output.diagnostics = GoldenCompiler.describe(error)
                output.unavailable.formUnion(
                    GoldenStage.allCases.filter { output.stages[$0] == nil }
                )
                break
            }
        }
        if output.stages[.swift] != nil {
            output.warnings = try GoldenCompiler.warnings(fixture: fixture, source: source)
        }
        return output
    }

    // MARK: Check

    /// Returns one message per mismatch. Empty means the fixture passes.
    static func check(_ fixture: GoldenFixture) -> [String] {
        if fixture.pendingReason != nil { return checkPending(fixture) }

        let output: Output
        do {
            output = try compile(fixture)
        } catch {
            return ["\(fixture.name): could not read \(fixture.inputURL.lastPathComponent) — \(error)"]
        }

        var failures = checkDiagnostics(fixture, output)
        var pinnedAny = FileManager.default.fileExists(atPath: fixture.diagnosticsURL.path)

        for stage in GoldenStage.allCases {
            let url = fixture.url(for: stage)
            guard let expected = read(url) else { continue }
            pinnedAny = true

            guard let actual = output.stages[stage] else {
                if output.diagnostics != nil {
                    failures.append(
                        """
                        \(fixture.name)/\(stage.filename): compilation failed, so the stage \
                        produced nothing.
                        \(output.diagnostics ?? "")
                        """
                    )
                } else {
                    failures.append(
                        """
                        \(fixture.name)/\(stage.filename): pinned, but the compiler cannot run the \
                        '\(stage.rawValue)' stage yet. Remove the expectation or land the stage.
                        """
                    )
                }
                continue
            }

            if normalize(expected) != normalize(actual) {
                failures.append(
                    """
                    \(fixture.name)/\(stage.filename): output changed.
                    \(GoldenDiff.format(expected: expected, actual: actual, label: stage.filename))
                    """
                )
            }
        }

        for warning in output.warnings {
            failures.append(
                """
                \(fixture.name): compiled, but warned — the harness has no warning channel to pin \
                this in until #8 lands, so a golden fixture must not warn.
                \(warning)
                """
            )
        }

        if !pinnedAny {
            failures.append(
                """
                \(fixture.name): no expectations checked in. Add one of \
                \(GoldenStage.allCases.map(\.filename).joined(separator: ", ")) or \
                \(GoldenStage.diagnosticsFilename), or run with CUMULUS_UPDATE_GOLDENS=1.
                """
            )
        }
        return failures
    }

    /// A pending fixture is an agreed input with no expectations. The only way
    /// it can fail is by holding one anyway — which means the marker is stale.
    private static func checkPending(_ fixture: GoldenFixture) -> [String] {
        let pinned = fixture.expectationFileNames.filter { name in
            FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent(name).path)
        }

        guard !pinned.isEmpty else { return [] }
        return [
            """
            \(fixture.name): marked PENDING but pins \(pinned.joined(separator: ", ")). \
            Delete the PENDING file — the stage it waits on has landed.
            """
        ]
    }

    private static func checkDiagnostics(_ fixture: GoldenFixture, _ output: Output) -> [String] {
        let expected = read(fixture.diagnosticsURL)

        switch (expected, output.diagnostics) {
        case (nil, nil):
            return []
        case (nil, .some(let actual)):
            return [
                """
                \(fixture.name): compilation failed, but no \(GoldenStage.diagnosticsFilename) is \
                checked in.
                \(actual)
                """
            ]
        case (.some, nil):
            return [
                """
                \(fixture.name)/\(GoldenStage.diagnosticsFilename): expected the input to be \
                rejected, but it compiled cleanly.
                """
            ]
        case (.some(let expected), .some(let actual)):
            guard normalize(expected) != normalize(actual) else { return [] }
            return [
                """
                \(fixture.name)/\(GoldenStage.diagnosticsFilename): diagnostics changed.
                \(GoldenDiff.format(
                    expected: expected,
                    actual: actual,
                    label: GoldenStage.diagnosticsFilename
                ))
                """
            ]
        }
    }

    // MARK: Update

    /// Rewrites expectations in place. Returns the paths touched.
    ///
    /// A stage the compiler cannot run is left alone rather than deleted — a
    /// lexer-only build must not wipe goldens a later stage owns.
    @discardableResult
    static func update(_ fixture: GoldenFixture) throws -> [String] {
        // A pending fixture is waiting on a stage that cannot run; blessing
        // whatever today's compiler makes of it would pin nonsense.
        if fixture.pendingReason != nil { return [] }

        let output = try compile(fixture)
        var touched: [String] = []

        for stage in GoldenStage.allCases {
            let url = fixture.url(for: stage)
            guard let produced = output.stages[stage] else { continue }
            if try write(normalize(produced), to: url) { touched.append(stage.filename) }
        }

        let diagnosticsURL = fixture.diagnosticsURL
        if let diagnostics = output.diagnostics {
            if try write(normalize(diagnostics), to: diagnosticsURL) {
                touched.append(GoldenStage.diagnosticsFilename)
            }
        } else if FileManager.default.fileExists(atPath: diagnosticsURL.path) {
            try FileManager.default.removeItem(at: diagnosticsURL)
            touched.append("\(GoldenStage.diagnosticsFilename) (removed)")
        }
        return touched
    }

    // MARK: Files

    private static func read(_ url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    /// Writes only when the content actually differs, so update mode leaves
    /// unchanged fixtures with unchanged mtimes.
    private static func write(_ content: String, to url: URL) throws -> Bool {
        if let existing = read(url), existing == content { return false }
        try content.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// Expectation files end with exactly one newline; comparison ignores the
    /// difference so an editor's trailing newline never reads as a diff.
    private static func normalize(_ content: String) -> String {
        var trimmed = Substring(content)
        while trimmed.last == "\n" { trimmed = trimmed.dropLast() }
        return trimmed.isEmpty ? "" : String(trimmed) + "\n"
    }
}
