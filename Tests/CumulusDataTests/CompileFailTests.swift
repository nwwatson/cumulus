import CumulusTestSubprocess
import Foundation
import Testing

/// Compile-time guarantees of the query builder (#104, ADR 0013 §3), the
/// routes DSL (#112, ADR 0010 §1 and §7, and #207, ADR 0027 decision 4: the
/// `routes-` fixtures, the two `…write-action-returns-page.swift`, #394, ADR 0063
/// decision 3: `routes-stream-outcome-takes-no-page.swift`, and #439, ADR 0070
/// decision 2: `routes-write-action-accepts-json.swift`, which must compile, and #482,
/// ADR 0077 decision 1: `outcome-external-redirect-takes-url.swift`), the
/// non-HTML buffers (#173, ADR 0012, the `view-` fixtures) and `HTMLBuffer.css`
/// inside `<style>` (#165, ADR 0021, the `view-css-` fixtures),
/// `HTMLBuffer.escaped` in text-only positions (#274, ADR 0038, the
/// `view-escaped-` fixtures), an `EncryptedString` in a template (#442, ADR
/// 0073 decision 5, `view-encrypted-string.swift`), the validation rules (#204, ADR 0030, the `validation-` fixture), and
/// `Query.updateAll` with no change (#295, ADR 0046, `update-all-without-changes.swift`),
/// a `PrivateAttachment` with no `url` (#437, ADR 0069 decision 3,
/// `attachments-private-has-no-url.swift`),
/// `FieldUpdate.increment` on a non-numeric field (#392, ADR 0066,
/// `increment-non-numeric-field.swift`), a date-bucketed count on a non-`Date`
/// field (#480, ADR 0076, `date-bucket-non-date-field.swift`), and
/// `readonlyFields` declared where it would miss the requirement (#376, ADR 0062, the
/// `readonly-fields-` fixtures, which expand the real `@Model` plugin) that no
/// runtime test can pin: each fixture under `CompileFail/` is handed to
/// `swiftc -typecheck` against the `CumulusData` module `swift build` just
/// produced, and must fail at its marked line.
///
/// The harness reads SwiftPM's build directory — `.build/debug` (a symlink
/// under both build systems) and the clang module maps the real
/// `CumulusData` import needs — which is an implementation detail a
/// toolchain bump can move. Every negative therefore has a positive
/// control: the same fixture with the marked line removed must typecheck
/// cleanly. If the layout moves, the control fails loudly instead of the
/// negative passing on a "missing module" error.
///
/// `query-type-names-beside-vapor.swift` (#139, ADR 0023) is the one fixture
/// that must compile, warning-free; it has no marked line and no control,
/// because a positive cannot pass vacuously: a missing module fails it.
/// `objectid-keyed-stored-property.swift` (#362, ADR 0060) is the second, and
/// `driver-document-not-reexported.swift` pins that the one re-exported name,
/// `ObjectId`, brings no other driver name with it.
/// `attachment-only-name-from-core.swift` (#537, ADR 0086) pins the same for
/// the one re-exported CumulusCore name, `Attachment`.
///
/// The suite is `.serialized` so at most one compiler per suite runs at a
/// time (with `PublicTypeNameTests`, two at once) and the compilers do not
/// starve the other tests' CPU (#365).
@Suite("Compile-fail fixtures", .serialized)
struct CompileFailTests {
    /// Whether a `swiftc` on `PATH` runs at all; the suite skips without one,
    /// the courtesy `SourceLocationTests` extends.
    private static let swiftcProbe = Task {
        (try? await CompileFailTests.swiftc(["-version"]))?.status == 0
    }

    static var swiftcRuns: Bool { get async { await swiftcProbe.value } }

    @Test(
        "a condition on a KeyPath rooted at another model does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func wrongRootKeyPathDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "wrong-root-keypath.swift",
            naming: ["KeyPath<Category, String>", "KeyPath<Post, String>"]
        )
    }

    @Test(
        "an index key rooted at another model does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func wrongRootIndexKeyPathDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "wrong-root-index-keypath.swift",
            naming: ["PartialKeyPath<Category>", "PartialKeyPath<Post>"]
        )
    }

    @Test(
        "a validation rule on a KeyPath rooted at another model does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func wrongRootValidationKeyPathDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "validation-wrong-root-keypath.swift",
            naming: ["KeyPath<Category, String>", "KeyPath<Post, String>"]
        )
    }

    @Test(
        "a text search nested in or does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func orNestedTextDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "or-nested-text.swift",
            naming: ["Query<Post>", "Condition<Post>"]
        )
    }

    @Test(
        "Condition and SortDirection are spellable beside Foundation and Vapor",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func queryTypeNamesCompileBesideFoundationAndVapor() async throws {
        try await Self.expectCompiles(fixture: "query-type-names-beside-vapor.swift")
    }

    @Test(
        "a stored property keyed by ObjectID compiles without a warning",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func objectIDKeyedStoredPropertyCompilesWithoutAWarning() async throws {
        try await Self.expectCompiles(fixture: "objectid-keyed-stored-property.swift")
    }

    /// The issue's case on generated code: `codegen-imported-names.swift` is a
    /// byte-identical copy of real codegen output (kept so by
    /// `CompiledGoldenTests`) and stores `[ObjectID: String]`. The diagnostic
    /// exists only on Swift 6.4 and later, so on 6.2 this passes before and
    /// after the fix; the macOS run is the one that proves it.
    @Test(
        "a generated template with an ObjectID-keyed prop compiles without a warning",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func generatedObjectIDKeyedPropCompilesWithoutAWarning() async throws {
        let file = Self.packageRoot.appending(
            path: "Tests/CumulusViewTests/CompiledGoldens/codegen-imported-names.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        try #require(text.contains("[ObjectID:"), "the golden no longer stores an ObjectID-keyed prop")
        try await Self.expectCompilesWithoutWarnings(file)
    }

    @Test(
        "no driver name but ObjectId comes with CumulusData",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func noDriverNameButObjectIdComesWithCumulusData() async throws {
        try await Self.expectCompileFailure(
            fixture: "driver-document-not-reexported.swift",
            naming: ["cannot find type 'Document' in scope"]
        )
    }

    @Test(
        "no CumulusCore name but Attachment comes with CumulusData",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func noCoreNameButAttachmentComesWithCumulusData() async throws {
        try await Self.expectCompileFailure(
            fixture: "attachment-only-name-from-core.swift",
            naming: ["cannot find type 'PrivateAttachment' in scope"]
        )
    }

    @Test(
        "a Resources action the controller does not define does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func routesUnknownActionDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "routes-unknown-action.swift",
            naming: ["type 'PostsController' has no member 'edit'"]
        )
    }

    @Test(
        "a Get without a placeholder has no path(_:) helper",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func routesGetWithoutPlaceholderPathDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "routes-get-without-placeholder-path.swift",
            naming: ["cannot conform to 'LosslessStringConvertible'"]
        )
    }

    @Test(
        "a write action that returns a page does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func routesWriteActionReturningAPageDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "routes-write-action-returns-page.swift",
            naming: ["to expected argument type", "async throws -> any WriteResponse'"]
        )
    }

    @Test(
        "every write-action builder accepts a JSONResponse, a FormOutcome and any WriteResponse",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func writeActionsAcceptJSONResponse() async throws {
        try await Self.expectCompiles(fixture: "routes-write-action-accepts-json.swift")
    }

    @Test(
        "a singular resource's write action that returns a page does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func singularWriteActionReturningAPageDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "routes-singular-write-action-returns-page.swift",
            naming: ["to expected argument type", "async throws -> any WriteResponse'"]
        )
    }

    @Test(
        "a stream outcome does not take a rendered page",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func streamOutcomeTakesNoPage() async throws {
        try await Self.expectCompileFailure(
            fixture: "routes-stream-outcome-takes-no-page.swift",
            naming: ["to expected argument type 'TurboStream'"]
        )
    }

    @Test(
        "an off-site redirect does not take a String",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func offSiteRedirectTakesNoString() async throws {
        try await Self.expectCompileFailure(
            fixture: "outcome-external-redirect-takes-url.swift",
            naming: ["to expected argument type 'URL'"]
        )
    }

    @Test(
        "SafeHTML does not reach an XMLBuffer",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func safeHTMLDoesNotReachAnXMLBuffer() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-safehtml-into-xml-buffer.swift",
            naming: ["requires that 'SafeHTML' conform to 'CustomStringConvertible'"]
        )
    }

    @Test(
        "a String inside style does not compile, and the message names the remedy",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func cssOfAStringDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-css-string.swift",
            naming: ["'css' is unavailable", "a String inside <style>", "SafeCSS(trusted:)", "style="]
        )
    }

    @Test(
        "a Substring inside style does not compile, and the message names the remedy",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func cssOfASubstringDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-css-substring.swift",
            naming: ["'css' is unavailable", "a Substring inside <style>", "SafeCSS(trusted:)", "style="]
        )
    }

    @Test(
        "SafeHTML inside style does not compile, and the message names the remedy",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func cssOfSafeHTMLDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-css-safehtml.swift",
            naming: ["'css' is unavailable", "SafeHTML is trusted as HTML", "SafeCSS(trusted:)", "style="]
        )
    }

    @Test(
        "any other describable value inside style does not compile, and the message names the remedy",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func cssOfADescribableValueDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-css-describable.swift",
            naming: ["'css' is unavailable", "only SafeCSS and numbers", "SafeCSS(trusted:)", "style="]
        )
    }

    @Test(
        "SafeHTML in a text-only position does not compile, and the message names .value",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func escapedOfSafeHTMLDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-escaped-safehtml.swift",
            naming: ["'escaped' is unavailable", "SafeHTML is written raw", "`.value`"]
        )
    }

    @Test(
        "an optional SafeHTML in a text-only position does not compile, and the message names ?.value",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func escapedOfOptionalSafeHTMLDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-escaped-optional-safehtml.swift",
            naming: ["'escaped' is unavailable", "SafeHTML is written raw", "`?.value`"]
        )
    }

    @Test(
        "updateAll with no change does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func updateAllWithoutChangesDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "update-all-without-changes.swift",
            naming: ["missing argument for parameter #1"]
        )
    }

    @Test(
        "an increment of a non-numeric field does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func incrementOfANonNumericFieldDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "increment-non-numeric-field.swift",
            naming: ["KeyPath<Post, String>", "KeyPath<Post, Int>"]
        )
    }

    @Test(
        "a readonlyFields declared in an extension does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func readonlyFieldsInAnExtensionDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "readonly-fields-in-extension.swift",
            naming: ["invalid redeclaration of 'readonlyFields'"]
        )
    }

    @Test(
        "an instance readonlyFields declared in an extension does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func instanceReadonlyFieldsInAnExtensionDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "readonly-fields-instance-in-extension.swift",
            naming: ["invalid redeclaration of 'readonlyFields'"]
        )
    }

    @Test(
        "a readonlyFields of inferred type does not compile, and the message names the spelling",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func readonlyFieldsOfInferredTypeDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "readonly-fields-inferred-type.swift",
            naming: ["'readonlyFields' must be declared as", "[PartialKeyPath<Post>]"]
        )
    }

    @Test(
        "a hand-written Model without readonlyFields does not conform",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func handWrittenModelWithoutReadonlyFieldsDoesNotConform() async throws {
        try await Self.expectCompileFailure(
            fixture: "readonly-fields-hand-conformance.swift",
            naming: ["does not conform to protocol 'Model'", "protocol requires property 'readonlyFields'"]
        )
    }

    @Test(
        "an EncryptedString does not render in a template",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func encryptedStringDoesNotRender() async throws {
        try await Self.expectCompileFailure(
            fixture: "view-encrypted-string.swift",
            naming: ["EncryptedString", "CustomStringConvertible"]
        )
    }

    @Test(
        "a PrivateAttachment has no url",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func privateAttachmentHasNoPublicURL() async throws {
        try await Self.expectCompileFailure(
            fixture: "attachments-private-has-no-url.swift",
            naming: ["PrivateAttachment", "url"]
        )
    }

    @Test(
        "a date-bucketed count on a non-Date field does not compile",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }
    )
    func dateBucketOfANonDateFieldDoesNotCompile() async throws {
        try await Self.expectCompileFailure(
            fixture: "date-bucket-non-date-field.swift",
            naming: ["no exact matches in call to instance method 'count'", "KeyPath<Post, String>"]
        )
    }

    // MARK: Harness

    /// The marker a fixture puts on the one line that must not compile.
    static let marker = "// COMPILE-FAIL"

    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Typechecks `fixture` (must fail at its marked line, and the message
    /// must contain every one of `naming`), then the fixture without that
    /// line (must succeed, with no warnings).
    static func expectCompileFailure(
        fixture: String, naming: [String], sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let fixtureURL = packageRoot.appending(path: "Tests/CumulusDataTests/CompileFail/\(fixture)")
        let source = try String(contentsOf: fixtureURL, encoding: .utf8)
        let lines = source.components(separatedBy: "\n")
        let marked = try #require(
            lines.firstIndex { $0.contains(marker) }, "\(fixture) has no \(marker) line",
            sourceLocation: sourceLocation)

        let negative = try await swiftc(typecheckArguments(for: fixtureURL))
        #expect(negative.status != 0, "\(fixture) compiled", sourceLocation: sourceLocation)
        #expect(
            negative.stderr.contains("\(fixture):\(marked + 1):"),
            "no error at \(fixture):\(marked + 1):\n\(negative.stderr)", sourceLocation: sourceLocation)
        for name in naming {
            #expect(
                negative.stderr.contains(name), "the error does not name \(name):\n\(negative.stderr)",
                sourceLocation: sourceLocation)
        }

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-compile-fail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var controlLines = lines
        controlLines.remove(at: marked)
        let control = directory.appending(path: fixture)
        try controlLines.joined(separator: "\n").write(to: control, atomically: true, encoding: .utf8)

        let positive = try await swiftc(typecheckArguments(for: control) + ["-warnings-as-errors"])
        #expect(
            positive.status == 0,
            "the control (\(fixture) without its \(marker) line) did not typecheck — has the .build layout moved?\n\(positive.stderr)",
            sourceLocation: sourceLocation)
    }

    /// Typechecks `fixture` in place, warnings as errors; it must succeed.
    static func expectCompiles(
        fixture: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let fixtureURL = packageRoot.appending(path: "Tests/CumulusDataTests/CompileFail/\(fixture)")
        try await expectCompilesWithoutWarnings(fixtureURL, sourceLocation: sourceLocation)
    }

    /// Typechecks `file` with `-warnings-as-errors` and requires exit status 0
    /// and no `warning:` in stderr. Status alone is not enough: `swiftc`
    /// prints the "'BSON' was not imported by this file" diagnostic (#362) as
    /// a warning and still exits 0 under `-warnings-as-errors`.
    static func expectCompilesWithoutWarnings(
        _ file: URL, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let result = try await swiftc(typecheckArguments(for: file) + ["-warnings-as-errors"])
        let name = file.lastPathComponent
        #expect(
            result.status == 0,
            "\(name) did not typecheck — a name clash in the file, or has the .build layout moved?\n\(result.stderr)",
            sourceLocation: sourceLocation)
        #expect(
            !result.stderr.contains("warning:"),
            "\(name) typechecked with a warning:\n\(result.stderr)",
            sourceLocation: sourceLocation)
    }

    /// `-typecheck` in Swift 6 mode against the built modules: `-I` for the Swift modules,
    /// `-fmodule-map-file` for every clang module map the import graph can
    /// reach (SwiftPM's generated maps, the native build system's per-target
    /// maps, and the checkouts' `include/` maps), and `-load-plugin-executable`
    /// for the `@Model` plugin when it is built (`CumulusDataMacros-tool` in a
    /// Linux native build, `CumulusDataMacros` on macOS).
    static func typecheckArguments(for file: URL) -> [String] {
        let manager = FileManager.default
        let build = packageRoot.appending(path: ".build")
        let debug = build.appending(path: "debug").resolvingSymlinksInPath()

        var moduleMaps: [String] = []
        // `GeneratedModuleMaps` on macOS, `GeneratedModuleMaps-linux-<arch>`
        // under Swift 6.4's swiftbuild on Linux (#593).
        let intermediates = build.appending(path: "out/Intermediates.noindex")
        for directory in (try? manager.contentsOfDirectory(atPath: intermediates.path)) ?? []
        where directory.hasPrefix("GeneratedModuleMaps") {
            let generated = intermediates.appending(path: directory)
            for name in (try? manager.contentsOfDirectory(atPath: generated.path)) ?? []
            where name.hasSuffix(".modulemap") {
                moduleMaps.append(generated.appending(path: name).path)
            }
        }
        for name in (try? manager.contentsOfDirectory(atPath: debug.path)) ?? []
        where name.hasSuffix(".build") {
            let map = debug.appending(path: "\(name)/module.modulemap")
            if manager.fileExists(atPath: map.path) { moduleMaps.append(map.path) }
        }
        let checkouts = build.appending(path: "checkouts")
        // `<checkout>/Sources/<target>/include/module.modulemap` only: a
        // benchmark's or test's map would declare a module twice.
        for checkout in (try? manager.contentsOfDirectory(atPath: checkouts.path)) ?? [] {
            let sources = checkouts.appending(path: "\(checkout)/Sources")
            for target in (try? manager.contentsOfDirectory(atPath: sources.path)) ?? [] {
                let map = sources.appending(path: "\(target)/include/module.modulemap")
                if manager.fileExists(atPath: map.path) { moduleMaps.append(map.path) }
            }
        }

        // Swift 6 mode, like every target in the package: in the default
        // Swift 5 mode an unapplied method reference is not inferred
        // `@Sendable` (SE-0418), and 6.2.4 promotes the resulting warning
        // under the control's `-warnings-as-errors` (#112).
        // The `readonly-fields-` fixtures expand the real `@Model`; their
        // controls fail if the plugin did not load.
        let plugins = ["CumulusDataMacros-tool", "CumulusDataMacros"]
            .map { debug.appending(path: $0).path }
            .filter { manager.isExecutableFile(atPath: $0) }
            .prefix(1)
            .flatMap { ["-load-plugin-executable", "\($0)#CumulusDataMacros"] }

        return [
            "-typecheck", "-swift-version", "6", "-I", debug.path, "-I",
            debug.appending(path: "Modules").path,
        ]
            + moduleMaps.flatMap { ["-Xcc", "-fmodule-map-file=\($0)"] }
            + plugins
            + [file.path]
    }

    /// Runs `swiftc` in the temporary directory and returns its exit status
    /// and standard error, suspending rather than blocking until it exits
    /// (#365): `TestSubprocess.run` says why.
    static func swiftc(_ arguments: [String]) async throws -> (status: Int32, stderr: String) {
        let run = try await TestSubprocess.run(
            ["swiftc"] + arguments, in: FileManager.default.temporaryDirectory, capturing: .standardError)
        return (run.status, run.output)
    }
}
