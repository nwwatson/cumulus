import Foundation
import Testing

/// ADR 0023 Decision 4, pinned (ADR 0024): no public top-level type in
/// CumulusData, CumulusCore or CumulusView reuses the name of a top-level
/// type in Foundation or Vapor. CumulusMail is scanned with them since it
/// gained public types (#297). The test scans the source trees and
/// generates probe files from the names it finds. There is no list to keep in
/// sync: a new public type is probed the next time this runs.
///
/// CumulusTesting is checked the same way since it became a product apps
/// link in tests (ADR 0028 decision 2): its public names, beside Foundation
/// and Vapor and beside the three modules; and `TestDatabase`, which is
/// `package`, is out of an app's reach. The MongoKitten tests keep to the
/// three modules ADR 0024 names.
///
/// Two directions, because they catch different things. The "cannot find
/// type" probe (Foundation and Vapor only) enforces Decision 4: it fails for
/// a name Foundation, Vapor or anything Vapor re-exports declares, including
/// names brought in by a scoped `@_exported import` (`URL`, `ByteBuffer`,
/// `HTTPMethod`, ...) that silently shadow a Cumulus type with no ambiguity
/// diagnostic. The positive probe (everything imported, every name spelled)
/// catches whole-module clashes and clashes between two Cumulus modules.
///
/// No MongoDB. The typecheck tests need `swiftc` and a built `.build`, like
/// `CompileFailTests`, whose harness they reuse.
///
/// The suite is `.serialized` so at most one compiler per suite runs at a
/// time and the scanner tests do not hold several pool threads together (#365).
@Suite("Public type names", .serialized)
struct PublicTypeNameTests {
    static let sourceDirectories = [
        "Sources/CumulusCore", "Sources/CumulusData", "Sources/CumulusView", "Sources/CumulusMail",
    ]

    /// The test-support library apps link (ADR 0028 decision 2).
    static let testingDirectories = ["Sources/CumulusTesting"]

    /// A `public`/`open` type declaration at column 0 (optionally behind
    /// attributes on the same line); capture 1 is the name.
    static let declarationPattern =
        #"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:final|indirect|nonisolated)\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*(?:struct|class|enum|protocol|actor|typealias)\s+(?!(?:func|var|let|subscript)\b)(\w+)"#

    /// Name captured by `declarationPattern` on one line, if any.
    static func declaredTypeName(in line: String) -> String? {
        declaredTypeName(in: line, matching: DriverBoundaryTests.regex(declarationPattern))
    }

    /// As `declaredTypeName(in:)`, with the pattern compiled by the caller:
    /// compiling it per line made a scan take seconds (#365).
    static func declaredTypeName(in line: String, matching regex: Regex<AnyRegexOutput>) -> String? {
        guard let match = try? regex.firstMatch(in: line),
            let range = match.output[1].range
        else { return nil }
        return String(line[range])
    }

    /// Sorted, unique public top-level type names in `directories`, the
    /// three modules by default.
    /// Uses `strippedSource`, not `strippedLines`: column 0 is the
    /// top-level test, and trimming would promote nested types.
    static func publicTopLevelTypeNames(in directories: [String] = sourceDirectories) throws -> [String] {
        var names = Set<String>()
        let regex = DriverBoundaryTests.regex(declarationPattern)
        for directory in directories {
            for path in DriverBoundaryTests.swiftFiles(under: directory) {
                let source = try DriverBoundaryTests.strippedSource(path)
                for line in source.split(separator: "\n", omittingEmptySubsequences: true) {
                    if let name = declaredTypeName(in: String(line), matching: regex) { names.insert(name) }
                }
            }
        }
        return names.sorted()
    }

    static func probeSource(imports: [String], names: [String]) -> String {
        imports.map { "import \($0)" }.joined(separator: "\n")
            + "\n\n"
            + names.map { "private typealias _Probe\($0) = \($0)" }.joined(separator: "\n")
            + "\n"
    }

    /// Writes the probe to a temp directory and typechecks it.
    static func typecheckProbe(
        imports: [String], names: [String], extraArguments: [String] = []
    ) async throws -> (status: Int32, stderr: String) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-public-type-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "public-type-names.swift")
        try probeSource(imports: imports, names: names)
            .write(to: file, atomically: true, encoding: .utf8)
        return try await CompileFailTests.swiftc(
            CompileFailTests.typecheckArguments(for: file) + extraArguments)
    }

    /// Every capture-1 match of `pattern` over the whole of `stderr`.
    static func names(in stderr: String, matching pattern: String) -> Set<String> {
        var found = Set<String>()
        for match in stderr.matches(of: DriverBoundaryTests.regex(pattern)) {
            if let range = match.output[1].range { found.insert(String(stderr[range])) }
        }
        return found
    }

    static let cannotFindPattern = #"cannot find type '(\w+)' in scope"#

    /// Names that resolve in Foundation or Vapor, so the "cannot find" probes
    /// must not report them. If one is reported, a module did not load as
    /// expected (Data: Foundation; Request: Vapor's own module; ByteBuffer: a
    /// scoped re-export).
    static let controls = ["Data", "Request", "ByteBuffer"]

    /// Accepted MongoKitten clashes (ADR 0024).
    static let acceptedMongoKittenClashes: Set<String> = ["FieldPath", "Group"]

    static let cumulusImports = [
        "CumulusCore", "CumulusData", "CumulusView", "CumulusMail", "Foundation", "Vapor",
    ]

    @Test("the scanner finds the known public surface and no nested types")
    func scannerFindsTheKnownSurface() throws {
        let names = try Self.publicTopLevelTypeNames()
        for expected in [
            "Condition", "SortDirection", "Model", "ObjectID", "RequestLocal", "RouteBuilder",
            "Rendered", "Template",
        ] {
            #expect(names.contains(expected), "scanner missed \(expected)")
        }
        #expect(names.count >= 40, "scanner found only \(names.count) names")
        #expect(!names.contains("Assets"), "nested type promoted to top level")
        #expect(!names.contains("Failure"), "nested type promoted to top level")
    }

    @Test("the declaration pattern matches the shapes it should and no others")
    func scannerMatchesDeclarationShapes() {
        let matches: [(String, String)] = [
            ("public struct A: S {", "A"),
            ("public final class A<T>: S {", "A"),
            ("@resultBuilder public enum B {", "B"),
            ("@available(*, deprecated) public typealias C = D", "C"),
            ("open class E {", "E"),
            ("public indirect enum F {", "F"),
            ("public actor I {", "I"),
            ("public protocol P {}", "P"),
            ("final public class B {", "B"),
            ("nonisolated public struct C {", "C"),
            ("indirect public enum D {", "D"),
            ("@MainActor final public class H {", "H"),
            ("public class functional {}", "functional"),
        ]
        for (line, name) in matches {
            #expect(Self.declaredTypeName(in: line) == name, "\(line)")
        }
        for line in [
            "    public struct Nested {", "public func f() {}", "public var x: Int",
            "public macro G() = 1", "package struct H {}",
            "public class func a() {", "public class var b: Int {", "final class L {}",
        ] {
            #expect(Self.declaredTypeName(in: line) == nil, "\(line)")
        }
    }

    @Test(
        "every public top-level type name is spellable beside Foundation and Vapor",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func everyPublicTypeNameIsSpellableBesideFoundationAndVapor() async throws {
        let result = try await Self.typecheckProbe(
            imports: Self.cumulusImports, names: try Self.publicTopLevelTypeNames(),
            extraArguments: ["-warnings-as-errors"])
        #expect(
            result.status == 0,
            """
            A public type in CumulusData, CumulusCore or CumulusView reuses a Foundation or Vapor \
            name (ADR 0023 Decision 4): rename it before merging — or has the .build layout moved?
            \(result.stderr)
            """)
    }

    @Test(
        "no public top-level type name is declared by Foundation or Vapor",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func noPublicTypeNameResolvesInFoundationOrVapor() async throws {
        let scanned = Set(try Self.publicTopLevelTypeNames())
        let result = try await Self.typecheckProbe(
            imports: ["Foundation", "Vapor"], names: scanned.sorted() + Self.controls)
        let found = Self.names(in: result.stderr, matching: Self.cannotFindPattern)
        #expect(
            found == scanned,
            """
            Declared or re-exported by Foundation or Vapor: \
            \(scanned.subtracting(found).sorted()). Rename before merging (ADR 0023 Decision 4). \
            Controls reported as missing (has the .build layout moved?): \
            \(found.intersection(Self.controls).sorted()).
            \(result.stderr)
            """)
    }

    @Test(
        "beside MongoKitten only the accepted names clash",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func besideMongoKittenOnlyTheAcceptedNamesClash() async throws {
        let result = try await Self.typecheckProbe(
            imports: Self.cumulusImports + ["MongoKitten"],
            names: try Self.publicTopLevelTypeNames())
        let ambiguous = Self.names(
            in: result.stderr, matching: #"'(\w+)' is ambiguous for type lookup in this context"#)
        #expect(
            ambiguous == Self.acceptedMongoKittenClashes,
            """
            ADR 0024 accepts exactly FieldPath and Group as clashing with MongoKitten. A new name \
            needs a record extending ADR 0024 or a rename; a missing one means the ADR's list is stale.
            \(result.stderr)
            """)
    }

    @Test(
        "beside MongoKitten only the accepted names resolve",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func besideMongoKittenOnlyTheAcceptedNamesResolve() async throws {
        let scanned = Set(try Self.publicTopLevelTypeNames())
        let result = try await Self.typecheckProbe(
            imports: ["Foundation", "Vapor", "MongoKitten"],
            names: scanned.sorted() + Self.controls)
        let found = Self.names(in: result.stderr, matching: Self.cannotFindPattern)
        #expect(
            found == scanned.subtracting(Self.acceptedMongoKittenClashes),
            """
            Only \(Self.acceptedMongoKittenClashes.sorted()) may resolve beside MongoKitten (ADR 0024). \
            Resolving now: \(scanned.subtracting(found).sorted()). A new name means MongoKitten or \
            its re-exports declare it: rename, or write a record extending ADR 0024. Controls reported \
            as missing (has the .build layout moved?): \(found.intersection(Self.controls).sorted()).
            \(result.stderr)
            """)
    }

    // MARK: CumulusTesting (ADR 0028 decision 2)

    @Test("the scanner finds exactly CumulusTesting's nine public types")
    func scannerFindsCumulusTestingsSurface() throws {
        // `TestDatabase` is `package`: making it public again fails here.
        #expect(
            try Self.publicTopLevelTypeNames(in: Self.testingDirectories)
                == [
                    "JobNotPerformed", "Outbox", "RateLimits", "RenderedForm", "RenderedTurboStreams",
                    "SentMail", "StreamRecording", "TestBrowser", "WebhookTestSignature",
                ])
    }

    @Test(
        "no CumulusTesting type name is declared by Foundation or Vapor",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func noTestingTypeNameResolvesInFoundationOrVapor() async throws {
        let scanned = Set(try Self.publicTopLevelTypeNames(in: Self.testingDirectories))
        let result = try await Self.typecheckProbe(
            imports: ["Foundation", "Vapor"], names: scanned.sorted() + Self.controls)
        let found = Self.names(in: result.stderr, matching: Self.cannotFindPattern)
        #expect(
            found == scanned,
            """
            Declared or re-exported by Foundation or Vapor: \
            \(scanned.subtracting(found).sorted()). Rename before merging (ADR 0023 Decision 4). \
            Controls reported as missing (has the .build layout moved?): \
            \(found.intersection(Self.controls).sorted()).
            \(result.stderr)
            """)
    }

    @Test(
        "every CumulusTesting type name is spellable beside the three modules, Foundation and Vapor",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func everyTestingTypeNameIsSpellable() async throws {
        let names =
            try Self.publicTopLevelTypeNames() + Self.publicTopLevelTypeNames(in: Self.testingDirectories)
        let result = try await Self.typecheckProbe(
            imports: Self.cumulusImports + ["CumulusTesting"], names: names,
            extraArguments: ["-warnings-as-errors"])
        #expect(
            result.status == 0,
            """
            A public type in CumulusTesting clashes with Foundation, Vapor or another Cumulus module \
            (ADR 0023 Decision 4, ADR 0028 decision 2) — or has the .build layout moved?
            \(result.stderr)
            """)
    }

    /// The probe has no `-package-name`, so it is where an app's test target
    /// is: outside the package.
    @Test(
        "TestDatabase is out of reach outside the package",
        .enabled("swiftc is not available") { await CompileFailTests.swiftcRuns })
    func testDatabaseIsOutOfReach() async throws {
        let reachable = try await Self.typecheckProbe(
            imports: ["CumulusTesting"],
            names: [
                "Outbox", "RenderedForm", "RenderedTurboStreams", "SentMail", "StreamRecording",
                "TestBrowser",
            ])
        #expect(reachable.status == 0, "has the .build layout moved?\n\(reachable.stderr)")
        let result = try await Self.typecheckProbe(imports: ["CumulusTesting"], names: ["TestDatabase"])
        #expect(result.status != 0, "TestDatabase is visible to an app (ADR 0028 decision 2)")
        #expect(result.stderr.contains("'TestDatabase'"), "\(result.stderr)")
    }

    // MARK: Prose's model names (ADR 0048)

    /// The class names of `prose-rails/app/models/*.rb` and the module names
    /// of its `app/models/concerns/*.rb` on 2026-12-09: Prose's real models
    /// and concerns, the names an app built on Cumulus actually declares
    /// (a concern ports as a protocol). A route value or other public type with one of these names
    /// is shadowed by the app's model in its own target and is ambiguous in
    /// its tests (#331).
    static let proseModelNames: Set<String> = [
        "AnalyticsRange", "ApiToken", "ApplicationRecord", "Category", "Chat", "Comment", "Currency",
        "Current", "Export", "FediverseActor", "FediverseLike", "Identity", "Love", "MailingList",
        "MailingListPost", "MailingListSubscription", "Membership", "MembershipTier", "Message", "Model",
        "NavigationItem", "Newsletter", "NewsletterDelivery", "Page", "Passkey", "Post", "PostTag",
        "PostVersion", "PostView", "ReadingListItem", "Segment", "Session", "SiteSetting", "Subscriber",
        "SubscriberLabel", "SubscriberLabeling", "Tag", "ToolCall", "User", "Webhook", "WebhookDelivery",
        "XPost", "YouTubeVideo",
        // Concerns
        "IdentityBacked", "OembedAttachable", "Publishable", "Sluggable",
    ]

    /// Clashes written down and accepted. `Model`: CumulusData's protocol
    /// against Prose's RubyLLM model registry, which M5 ports (ADR 0048
    /// decision 5).
    static let acceptedProseModelClashes: Set<String> = ["Model"]

    /// Every module an app imports, the scanned three plus the queue, mail,
    /// assets and test support.
    static let appFacingDirectories =
        sourceDirectories + testingDirectories + ["Sources/CumulusQueue", "Sources/CumulusAssets"]

    @Test("no public type takes a Prose model's name, except the accepted ones")
    func noPublicTypeTakesAProseModelName() throws {
        let names = Set(try Self.publicTopLevelTypeNames(in: Self.appFacingDirectories))
        let clashes = names.intersection(Self.proseModelNames).subtracting(Self.acceptedProseModelClashes)
        #expect(
            clashes.isEmpty,
            """
            Public Cumulus types named like a Prose model: \(clashes.sorted()). An app's model of that \
            name shadows the type in its own target and makes it ambiguous in its tests. Rename it \
            (/design-api) or record the clash and add it to acceptedProseModelClashes (ADR 0048).
            """)
        // The accepted set is not stale: each one still clashes.
        #expect(Self.acceptedProseModelClashes.isSubset(of: names))
    }

    @Test("the scanner sees PostRoute and the old Post is gone")
    func postRouteIsScanned() throws {
        let names = try Self.publicTopLevelTypeNames(in: Self.appFacingDirectories)
        #expect(names.contains("PostRoute"))
        #expect(!names.contains("Post"))
    }

    /// One public type each app-facing directory declares. A renamed or
    /// moved directory scans as empty, so without these pins the guard
    /// above would stop covering it and stay green.
    static let presencePins = [
        "Sources/CumulusCore": "PostRoute", "Sources/CumulusData": "Query", "Sources/CumulusView": "Layout",
        "Sources/CumulusMail": "MailDelivery", "Sources/CumulusTesting": "TestBrowser",
        "Sources/CumulusQueue": "JobQueue", "Sources/CumulusAssets": "AssetLoadPath",
    ]

    @Test("every app-facing directory is scanned and still declares its pinned type")
    func everyAppFacingDirectoryIsScanned() throws {
        #expect(Set(Self.presencePins.keys) == Set(Self.appFacingDirectories))
        for (directory, name) in Self.presencePins {
            let names = try Self.publicTopLevelTypeNames(in: [directory])
            #expect(
                names.contains(name), "\(directory) no longer declares public \(name); is it still scanned?")
        }
    }
}
