import Foundation
import Testing

/// ADR 0023 Decision 4, pinned (ADR 0024): no public top-level type in
/// CumulusData, CumulusCore or CumulusView reuses the name of a top-level
/// type in Foundation or Vapor. The test scans the three source trees and
/// generates probe files from the names it finds. There is no list to keep in
/// sync: a new public type is probed the next time this runs.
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
@Suite("Public type names")
struct PublicTypeNameTests {
    static let sourceDirectories = [
        "Sources/CumulusCore", "Sources/CumulusData", "Sources/CumulusView",
    ]

    /// A `public`/`open` type declaration at column 0 (optionally behind
    /// attributes on the same line); capture 1 is the name.
    static let declarationPattern =
        #"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:final|indirect|nonisolated)\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*(?:struct|class|enum|protocol|actor|typealias)\s+(?!(?:func|var|let|subscript)\b)(\w+)"#

    /// Name captured by `declarationPattern` on one line, if any.
    static func declaredTypeName(in line: String) -> String? {
        let regex = DriverBoundaryTests.regex(declarationPattern)
        guard let match = try? regex.firstMatch(in: line),
            let range = match.output[1].range
        else { return nil }
        return String(line[range])
    }

    /// Sorted, unique public top-level type names in the three modules.
    /// Uses `strippedSource`, not `strippedLines`: column 0 is the
    /// top-level test, and trimming would promote nested types.
    static func publicTopLevelTypeNames() throws -> [String] {
        var names = Set<String>()
        for directory in sourceDirectories {
            for path in DriverBoundaryTests.swiftFiles(under: directory) {
                let source = try DriverBoundaryTests.strippedSource(path)
                for line in source.split(separator: "\n", omittingEmptySubsequences: true) {
                    if let name = declaredTypeName(in: String(line)) { names.insert(name) }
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
    ) throws -> (status: Int32, stderr: String) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-public-type-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "public-type-names.swift")
        try probeSource(imports: imports, names: names)
            .write(to: file, atomically: true, encoding: .utf8)
        return try CompileFailTests.swiftc(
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

    static let cumulusImports = ["CumulusCore", "CumulusData", "CumulusView", "Foundation", "Vapor"]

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
        .enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available"))
    func everyPublicTypeNameIsSpellableBesideFoundationAndVapor() throws {
        let result = try Self.typecheckProbe(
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
        .enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available"))
    func noPublicTypeNameResolvesInFoundationOrVapor() throws {
        let scanned = Set(try Self.publicTopLevelTypeNames())
        let result = try Self.typecheckProbe(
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
        .enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available"))
    func besideMongoKittenOnlyTheAcceptedNamesClash() throws {
        let result = try Self.typecheckProbe(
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
        .enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available"))
    func besideMongoKittenOnlyTheAcceptedNamesResolve() throws {
        let scanned = Set(try Self.publicTopLevelTypeNames())
        let result = try Self.typecheckProbe(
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
}
