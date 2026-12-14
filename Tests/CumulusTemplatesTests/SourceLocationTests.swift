import CumulusTemplates
import CumulusTestSubprocess
import Foundation
import Testing

/// `#sourceLocation` end to end (#8): generate Swift from a template with a
/// genuine type error in an expression, hand it to `swiftc`, and require the
/// error to name the `.html` file and line — not the generated file.
///
/// `CumulusView` is a stub module here on purpose: the property under test is
/// swiftc's line remap, which does not depend on the real runtime's
/// definitions. That generated code compiles against the real module is
/// already proved by `Tests/CumulusViewTests/CompiledGoldens/`. It is also
/// where generated code is handed to `swiftc`, so positive "this shape
/// compiles" pins for compiler decisions live here too.
///
/// Every test runs three compilers (two stub modules and the check), each
/// awaited without blocking a pool thread (#379). The suite stays parallel,
/// unlike `CompileFailTests`: serialized, its 35 cases took 17 to 23 seconds
/// against about 4 (#379). Freeing the pool also removed the accidental cap on
/// parallel compilers: a peak of about 68 `swiftc`/`swift-frontend` processes
/// was sampled on 10 cores. On Linux every test target runs in one process,
/// beside the wall-clock-sensitive queue and data tests; if a flake appears
/// there, the first fix is building the stub modules once.
@Suite("Source location")
struct SourceLocationTests {
    /// Whether a `swiftc` on `PATH` runs at all; the suite skips without one,
    /// the same courtesy the Mongo suites extend.
    private static let swiftcProbe = Task {
        (try? await SourceLocationTests.swiftc(["-version"], in: FileManager.default.temporaryDirectory))?
            .status == 0
    }

    static var swiftcRuns: Bool { get async { await swiftcProbe.value } }

    @Test(
        "a Swift type error in a template expression is reported at the template's file and line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func typeErrorReportsTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<h1>{ post.titel }</h1>",
            reportedAt: "posts/show.html:2:",
            naming: "titel"
        )
    }

    /// The `{` is on line 2 and the expression on line 3: the lexer keeps the
    /// newline, so the generated statement spans lines and swiftc counts on
    /// from the pragma to the expression's own line.
    @Test(
        "a type error in an expression on the line after its brace is reported at that line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func typeErrorOnALaterLineReportsThatLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<h1>{\n  post.titel }</h1>",
            reportedAt: "posts/show.html:3:",
            naming: "titel"
        )
    }

    /// The same shape written with CRLF line endings: the lexer keeps the CRLF
    /// verbatim, so this proves swiftc counts a kept CRLF as one line.
    @Test(
        "a CRLF template reports a type error at the expression's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aCarriageReturnLineFeedTemplateReportsTheExpressionLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\r\n<h1>{\r\n  post.titel }</h1>",
            reportedAt: "posts/show.html:3:",
            naming: "titel"
        )
    }

    // MARK: Control flow (#35)

    /// `@else if { … }` with no condition is left for swiftc (#35, ADR 0002).
    /// The arm sits on line 5, three lines below its `@if`, so this proves the
    /// arm's own pragma: swiftc reports `posts/show.html:5:16: error: missing
    /// condition in 'if' statement`. The line is the template's; the column
    /// (16) is the `if` inside the generated `} else if  {`, not the template's
    /// column 7 — the limitation every expression error carries
    /// (`TemplateCodegen`, "What `#sourceLocation` can and cannot do").
    @Test(
        "an empty @else if condition is reported at the arm's template line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func emptyElseIfConditionIsReportedAtTheArmsLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n@if post.title.isEmpty {\n  x\n}\n@else if {\n  y\n}",
            reportedAt: "posts/show.html:5:",
            naming: "missing condition in 'if' statement"
        )
    }

    // MARK: Components (#7)
    //
    // Codegen checks no component names, labels or types: each of these
    // templates compiles, and the Swift it emits fails at the template line.

    @Test(
        "children passed to a component that declares no slot is an extra argument at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func childrenToASlotlessComponentIsAnExtraArgument() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Divider limit={ 3 } title=\"x\">\n  x\n</Divider>",
            reportedAt: "posts/show.html:2:",
            naming: "extra argument 'children'"
        )
    }

    @Test(
        "a wrong prop type is reported at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func wrongPropTypeIsReportedAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Divider limit=\"three\" title=\"x\" />",
            reportedAt: "posts/show.html:2:",
            naming: "cannot convert value of type 'String'"
        )
    }

    @Test(
        "a missing required prop is reported at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func missingRequiredPropIsReportedAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Divider limit={ 3 } />",
            reportedAt: "posts/show.html:2:",
            naming: "missing argument for parameter 'title'"
        )
    }

    @Test(
        "an unknown component is reported at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func unknownComponentIsReportedAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Nope title=\"x\" />",
            reportedAt: "posts/show.html:2:",
            naming: "cannot find 'Nope' in scope"
        )
    }

    /// The constraint the conventions skill documents: a memberwise init takes
    /// its labels in declaration order, and codegen cannot reorder them.
    @Test(
        "attributes out of the header's order are reported at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func attributesOutOfHeaderOrderAreReportedAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Divider title=\"x\" limit={ 3 } />",
            reportedAt: "posts/show.html:2:",
            naming: "must precede"
        )
    }

    /// A pragma cannot sit inside an argument list, so a tag spanning lines is
    /// one statement under the open tag's line.
    @Test(
        "a multi-line tag reports its attributes at the open tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func multiLineTagReportsTheOpenTagLine() async throws {
        try await Self.expectTypeError(
            in: "@template(post: Post)\n<Divider\n  limit=\"three\"\n  title=\"x\"\n/>",
            reportedAt: "posts/show.html:2:",
            naming: "cannot convert value of type 'String'"
        )
    }

    // MARK: Reserved prop names (#43)
    //
    // #90 pins the refusals ADR 0008 leaves to swiftc.

    /// `render` is deliberately not reserved (`TemplatePropTests
    /// .splitsTheIssueExample`): the generated method's full name is
    /// `render(into:context:)`, which does not collide with a stored
    /// property named `render`. This is the compile-level half of that
    /// decision — a stored `render`, used in an interpolation, alongside
    /// `Layout` conformance (so the `render(into:context:)` witness must
    /// still resolve).
    @Test(
        "a render prop compiles beside the generated render(into:context:) method",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aRenderPropCompilesAgainstTheGeneratedMethod() async throws {
        let result = try await Self.typecheck(
            "@template(render: String, children: Slot)\n<p>{ render }</p>@children"
        )
        #expect(result.status == 0, "\(result.stderr)")
    }

    /// ADR 0008, "Deliberately not reserved": a keyword label such as `self`
    /// is refused by `swiftc` itself, on the template's header line. The
    /// secondary "property declaration does not bind any variables" error on
    /// the same line is Swift's, not asserted.
    @Test(
        "a prop named after a keyword is refused by swiftc at the header line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aKeywordPropIsRefusedBySwiftcOnTheHeaderLine() async throws {
        try await Self.expectTypeError(
            in: "@template(self: String)\n<p>hi</p>",
            reportedAt: "posts/show.html:1:",
            naming: "keyword 'self' cannot be used as an identifier"
        )
    }

    /// ADR 0008, "Deliberately not reserved": `Type` is not a keyword, so it
    /// is a different diagnostic from the case above and is asserted
    /// separately, still on the template's header line.
    @Test(
        "a prop named Type is refused by swiftc at the header line with the metatype message",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aTypePropIsRefusedBySwiftcOnTheHeaderLine() async throws {
        try await Self.expectTypeError(
            in: "@template(Type: String)\n<p>hi</p>",
            reportedAt: "posts/show.html:1:",
            naming: "type member must not be named 'Type'"
        )
    }

    /// ADR 0008, "Deliberately not reserved": `Slot` collides with the
    /// layout's own `Slot` closure. `layout.children = Slot {` is emitted
    /// after `#sourceLocation()`, so this is the one refusal in the suite
    /// that lands in the generated file; the line is deliberately not
    /// pinned (it is codegen layout, not the claim), and "instance method"
    /// is swiftc's wording for a stored `let` — quote it, do not correct
    /// it. `generated.swift` is the name `typecheck` writes the output under;
    /// rename both together.
    @Test(
        "a Slot prop collides with the layout's Slot closure, reported in the generated file",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aSlotPropCollidesWithTheLayoutSlotInTheGeneratedFile() async throws {
        try await Self.expectTypeError(
            in: "@template(Slot: String)\n@layout(Card(title: \"x\"))\n<p>hi</p>",
            reportedAt: "generated.swift:",
            naming: "use of 'Slot' refers to instance method rather than struct 'Slot'"
        )
    }

    /// ADR 0008, "Deliberately not reserved": the same `Slot` collision, but
    /// a component body sits inside the tag's pragma, so the message lands
    /// on the template's tag line rather than the generated file.
    @Test(
        "a Slot prop collides with a component body's Slot closure at the tag's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aSlotPropCollidesWithAComponentBodyAtTheTagsLine() async throws {
        try await Self.expectTypeError(
            in: "@template(Slot: String)\n<Card title=\"x\">\n  y\n</Card>",
            reportedAt: "posts/show.html:2:",
            naming: "use of 'Slot' refers to instance method rather than struct 'Slot'"
        )
    }

    /// The honest half of the two cases above: the collision is
    /// shape-dependent, as ADR 0008 says, not a blanket refusal — a `Slot`
    /// prop compiles in a template that emits no `Slot` closure.
    @Test(
        "a Slot prop compiles in a template that emits no Slot closure",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aSlotPropCompilesInABareTemplate() async throws {
        let result = try await Self.typecheck("@template(Slot: String)\n<p>hi</p>")
        #expect(result.status == 0, "\(result.stderr)")
    }

    // MARK: Imported names (#166, ADR 0051)

    /// Generated code imports Foundation and CumulusData, so a template names
    /// their types in a prop and in an expression.
    @Test(
        "a template names ObjectID in a prop and Date in an expression",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aTemplateNamesFoundationAndCumulusDataTypes() async throws {
        let result = try await Self.typecheck(
            "@template(names: [ObjectID: String], at: Date)\n<p>{ Date(timeIntervalSince1970: 0) < at ? \"after\" : \"before\" }</p>"
        )
        #expect(result.status == 0, "\(result.stderr)")
    }

    // MARK: Interpolation inside <style> (#165, ADR 0021)
    //
    // Codegen emits `buffer.css(…)` inside `<style>` and has no type
    // information; the overload set decides legality. These pin that swiftc
    // reports a refused value on the template's line — the line only, never
    // the column, which is the generated statement's. That the real module's
    // overloads refuse and accept the same shapes is `CompileFailTests`' job
    // (the `view-css-` fixtures).

    @Test(
        "a String inside style is unavailable, reported at the template's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aStringInsideStyleIsUnavailableAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(font: String)\n<p>x</p>\n<style>:root \\{ --font-display: { font }; \\}</style>",
            reportedAt: "posts/show.html:3:",
            naming: "'css' is unavailable"
        )
    }

    @Test(
        "a SafeCSS inside style typechecks",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aSafeCSSInsideStyleTypechecks() async throws {
        let result = try await Self.typecheck(
            "@template(font: SafeCSS)\n<p>x</p>\n<style>:root \\{ --font-display: { font }; \\}</style>"
        )
        #expect(result.status == 0, "\(result.stderr)")
    }

    // MARK: Text-only positions (ADR 0038)
    //
    // `<title>`/`<textarea>` content and attribute values compile to
    // `buffer.escaped`, whose `SafeHTML` overloads are unavailable. These pin
    // that swiftc reports the refusal on the template's line — the line only,
    // never the column. The real module's overloads are pinned by
    // `CompileFailTests` (the `view-escaped-` fixtures).

    @Test(
        "a SafeHTML in a text-only position is unavailable, reported at the template's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns },
        arguments: [
            "<textarea name=\"b\">{ body }</textarea>",
            "<title>{ body }</title>",
            "<input value={ body }>",
            "<p title=\"{ body }\">x</p>",
        ]
    )
    func aSafeHTMLInATextOnlyPositionIsUnavailableAtTheTemplateLine(markup: String) async throws {
        try await Self.expectTypeError(
            in: "@template(body: SafeHTML)\n<p>x</p>\n\(markup)",
            reportedAt: "posts/show.html:3:",
            naming: "'escaped' is unavailable"
        )
    }

    @Test(
        "an optional SafeHTML in a textarea is unavailable, reported at the template's line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func anOptionalSafeHTMLInATextareaIsUnavailableAtTheTemplateLine() async throws {
        try await Self.expectTypeError(
            in: "@template(body: SafeHTML?)\n<p>x</p>\n<textarea name=\"b\">{ body }</textarea>",
            reportedAt: "posts/show.html:3:",
            naming: "'escaped' is unavailable"
        )
    }

    @Test(
        "the refusal of a SafeHTML in a textarea names the fix",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func theRefusalOfASafeHTMLNamesTheFix() async throws {
        try await Self.expectTypeError(
            in: "@template(body: SafeHTML)\n<p>x</p>\n<textarea name=\"b\">{ body }</textarea>",
            reportedAt: "posts/show.html:3:",
            naming: "write `.value`"
        )
    }

    @Test(
        "a SafeHTML's value in a textarea, and a SafeHTML in element text or noscript, typecheck",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns },
        arguments: [
            "<textarea name=\"b\">{ body.value }</textarea>",
            "<div>{ body }</div>",
            "<noscript>{ body }</noscript>",
        ]
    )
    func aSafeHTMLOutsideATextOnlyPositionTypechecks(markup: String) async throws {
        let result = try await Self.typecheck("@template(body: SafeHTML)\n<p>x</p>\n\(markup)")
        #expect(result.status == 0, "\(result.stderr)")
        #expect(!result.stderr.contains("warning:"), "\(result.stderr)")
    }

    // MARK: Named slots (#29, ADR 0009, ADR 0014)
    //
    // The template compiler cannot see a layout's header, so filling a slot
    // the layout does not declare — or filling a prop that is not a slot —
    // is Swift's error, reported at the `@fill` line through the pragma the
    // assignment sits under.

    @Test(
        "filling a slot the layout does not declare is a Swift error at the @fill line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func fillingAnUndeclaredSlotIsASwiftErrorAtTheFillLine() async throws {
        try await Self.expectTypeError(
            in:
                "@template(post: Post)\n@layout(Card(title: post.title))\n@fill(sidebar) {\n<p>x</p>\n}\n<p>y</p>",
            reportedAt: "posts/show.html:3:",
            naming: "has no member 'sidebar'"
        )
    }

    @Test(
        "filling a prop that is not a slot is a Swift error at the @fill line",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func fillingANonSlotPropIsASwiftErrorAtTheFillLine() async throws {
        try await Self.expectTypeError(
            in:
                "@template(post: Post)\n@layout(Card(title: post.title))\n@fill(title) {\n<p>x</p>\n}\n<p>y</p>",
            reportedAt: "posts/show.html:3:",
            naming: "is a 'let' constant"
        )
    }

    @Test(
        "a fill of a declared Slot? type-checks",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aDeclaredFillTypechecks() async throws {
        let result = try await Self.typecheck(
            "@template(post: Post)\n@layout(Page(title: post.title))\n"
                + "@fill(head) { <meta name=\"a\" content={ post.title }> }\n<p>y</p>"
        )
        #expect(result.status == 0, "\(result.stderr)")
        #expect(!result.stderr.contains("warning:"), "\(result.stderr)")
    }

    /// The pin for ADR 0014's emission spelling: `self.sidebar?.render(…)`
    /// inside `@if let sidebar` would leave the binding unused, which Swift
    /// warns about. The warning's label differs between toolchains, so only
    /// its absence is pinned.
    @Test(
        "a named slot renders bare and inside @if let without a warning",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func aNamedSlotRendersBareAndInsideIfLetWithoutAWarning() async throws {
        let result = try await Self.typecheck(
            "@template(head: Slot?, sidebar: Slot?)\n<head>@slot(head)</head>\n"
                + "@if let sidebar { <aside>@slot(sidebar)</aside> }"
        )
        #expect(result.status == 0, "\(result.stderr)")
        #expect(!result.stderr.contains("warning:"), "\(result.stderr)")
    }

    // MARK: Pragma file names (#10)
    //
    // swiftc warns once per pragma when two `#sourceLocation(file:)` names in
    // one module share a last path component, and only under `-c` —
    // `-typecheck` is silent — so these compile to objects.

    @Test(
        "two views with one basename produce no #fileID warning",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func twoViewsWithOneBasenameProduceNoFileIDWarning() async throws {
        let compile = try await Self.compileToObjects(
            views: ["posts/show.html", "users/show.html"],
            pragmaFile: PragmaFileName.derive(fromViewPath:)
        )
        #expect(compile.status == 0, "\(compile.stderr)")
        #expect(!compile.stderr.contains("conflicts with '#fileID'"), "\(compile.stderr)")
    }

    /// The inverse, so the pin is honest: raw view paths as pragma names do
    /// warn, which proves the case above would catch a regression.
    @Test(
        "two views with one basename warn when the pragma carries the raw view path",
        .enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }
    )
    func rawViewPathsProduceTheFileIDWarning() async throws {
        let compile = try await Self.compileToObjects(
            views: ["posts/show.html", "users/show.html"],
            pragmaFile: { $0 }
        )
        #expect(compile.status == 0, "\(compile.stderr)")
        #expect(compile.stderr.contains("conflicts with '#fileID'"), "\(compile.stderr)")
    }

    /// Compiles one valid view per path — named the way the build tool names
    /// it, with `pragmaFile` deciding the pragma — and runs
    /// `swiftc -c` over all of them against the stub runtime.
    private static func compileToObjects(
        views: [String],
        pragmaFile: (String) -> String
    ) async throws -> (status: Int32, stderr: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-fileid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var files: [String] = []
        for (index, view) in views.enumerated() {
            let result = TemplateCompiler(
                source: "@template(title: String)\n<h1>{ title }</h1>\n<p>{ title }</p>",
                path: view,
                pragmaFile: pragmaFile(view)
            ).compile()
            let swift = try #require(result.swift, "\(result.diagnostics)")
            let file = "view\(index).swift"
            try swift.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
            files.append(file)
        }
        try await buildStubModules(in: directory)

        return try await swiftc(
            ["-c", "-parse-as-library", "-module-name", "App", "-I", directory.path] + files,
            in: directory
        )
    }

    /// Compiles `template` as `posts/show.html` and type-checks the generated
    /// Swift against the stub runtime, returning `swiftc -typecheck`'s exit
    /// status and standard error. Shared by `expectTypeError`, which requires
    /// a failure, and the positive pins (`aRenderPropCompilesAgainstTheGeneratedMethod`,
    /// `aSlotPropCompilesInABareTemplate`), which require success.
    private static func typecheck(
        _ template: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (status: Int32, stderr: String) {
        let result = TemplateCompiler(source: template, path: "posts/show.html").compile()
        let swift = try #require(
            result.swift,
            "the template itself must compile: \(result.diagnostics)",
            sourceLocation: sourceLocation
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-sourcelocation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try swift.write(
            to: directory.appendingPathComponent("generated.swift"), atomically: true, encoding: .utf8)
        try models.write(
            to: directory.appendingPathComponent("models.swift"), atomically: true, encoding: .utf8)
        try await buildStubModules(in: directory, sourceLocation: sourceLocation)

        return try await swiftc(
            ["-typecheck", "-I", directory.path, "generated.swift", "models.swift"],
            in: directory
        )
    }

    /// Type-checks `template`, requires a diagnostic line starting at
    /// `prefix` that is an error containing `expected`.
    private static func expectTypeError(
        in template: String,
        reportedAt prefix: String,
        naming expected: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let result = try await typecheck(template, sourceLocation: sourceLocation)
        #expect(result.status != 0, sourceLocation: sourceLocation)

        // Only the diagnostic line itself: the snippet swiftc prints below it
        // shows generated source, and its layout varies between toolchains.
        let reported = result.stderr.split(separator: "\n").contains { line in
            guard let file = line.range(of: prefix) else { return false }
            let rest = line[file.upperBound...]
            guard let error = rest.range(of: "error:") else { return false }
            return rest[error.upperBound...].contains(expected)
        }
        #expect(
            reported,
            "expected a \(prefix) error naming '\(expected)' in:\n\(result.stderr)",
            sourceLocation: sourceLocation
        )
    }

    /// `Card` declares a slot and `Divider` does not; `Divider` declares
    /// `limit` before `title`, so its memberwise init takes them in that order.
    /// `Page` declares a named slot, `head: Slot?` (ADR 0009).
    private static let models = """
        import CumulusView

        struct Post: Sendable {
            let title: String
        }

        struct Card: Layout {
            let title: String
            var children: Slot = .empty
            func render(into buffer: inout HTMLBuffer, context: RenderContext) {}
        }

        struct Page: Layout {
            let title: String
            var head: Slot? = nil
            var children: Slot = .empty
            func render(into buffer: inout HTMLBuffer, context: RenderContext) {}
        }

        struct Divider: Template {
            let limit: Int
            let title: String
            func render(into buffer: inout HTMLBuffer, context: RenderContext) {}
        }
        """

    /// Builds the stub `CumulusView` and `CumulusData` modules into
    /// `directory`, where `-I` finds them: generated code imports both
    /// (ADR 0051). Foundation is the toolchain's own.
    private static func buildStubModules(
        in directory: URL,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        for (name, source) in [("CumulusView", stubRuntime), ("CumulusData", stubData)] {
            try source.write(
                to: directory.appendingPathComponent("\(name).swift"), atomically: true, encoding: .utf8)
            let module = try await swiftc(
                [
                    "-emit-module", "-module-name", name, "-parse-as-library",
                    "-emit-module-path", "\(name).swiftmodule", "\(name).swift",
                ],
                in: directory
            )
            try #require(
                module.status == 0,
                "the stub \(name) module must build: \(module.stderr)",
                sourceLocation: sourceLocation
            )
        }
    }

    /// The one CumulusData name the positive import pin names.
    private static let stubData = """
        public struct ObjectID: Hashable, Sendable {
            public init() {}
        }
        """

    private static let stubRuntime = """
        public struct HTMLBuffer {
            public init() {}
            public mutating func raw(_ literal: StaticString) {}
            public mutating func text(_ value: String) {}
            public mutating func text(_ value: SafeHTML) {}
            public mutating func escaped(_ value: String) {}
            @available(*, unavailable, message: "SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `.value` to show the markup as text")
            public mutating func escaped(_ value: SafeHTML) {}
            @available(*, unavailable, message: "SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `?.value` to show the markup as text")
            public mutating func escaped(_ value: SafeHTML?) {}
            public mutating func css(_ value: SafeCSS) {}
            public mutating func css(_ value: SafeCSS?) {}
            public mutating func css(_ value: some BinaryInteger) {}
            public mutating func css(_ value: some BinaryFloatingPoint) {}
            @available(*, unavailable, message: "a String inside <style> is written without HTML decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to a style=\\\"…\\\" attribute")
            public mutating func css(_ value: String) {}
            @available(*, unavailable, message: "a Substring inside <style> is written without HTML decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to a style=\\\"…\\\" attribute")
            public mutating func css(_ value: Substring) {}
            @available(*, unavailable, message: "only SafeCSS and numbers are written inside <style> — validate the value and wrap it in SafeCSS(trusted:), or move it to a style=\\\"…\\\" attribute")
            public mutating func css(_ value: some CustomStringConvertible) {}
        }

        public struct SafeHTML: Sendable, Hashable {
            public let value: String
            public init(trusted value: String) { self.value = value }
        }

        public struct SafeCSS: Sendable, Hashable, CustomStringConvertible {
            let value: String
            public init(trusted value: String) { self.value = value }
            public var description: String { value }
        }

        public struct RenderContext {
            public init() {}
        }

        public protocol Template: Sendable {
            func render(into buffer: inout HTMLBuffer, context: RenderContext)
        }

        public struct Slot: Sendable {
            private let body: @Sendable (inout HTMLBuffer, RenderContext) -> Void
            public init(_ body: @escaping @Sendable (inout HTMLBuffer, RenderContext) -> Void) {
                self.body = body
            }
            public static let empty = Slot { _, _ in }
            public func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                body(&buffer, context)
            }
        }

        public protocol Layout: Template {
            var children: Slot { get set }
        }
        """

    /// Runs `swiftc` in `directory` and returns its exit status and standard
    /// error, suspending rather than blocking until it exits (#379):
    /// `TestSubprocess.run` says why. `directory` matters: callers pass file
    /// names relative to it.
    private static func swiftc(_ arguments: [String], in directory: URL) async throws -> (
        status: Int32, stderr: String
    ) {
        let run = try await TestSubprocess.run(
            ["swiftc"] + arguments, in: directory, capturing: .standardError)
        return (run.status, run.output)
    }
}
