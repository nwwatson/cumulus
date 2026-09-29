import Foundation
import Testing

/// ADR 0013 §12's driver boundary, kept true by scanning the source tree
/// (ADR 0015). Pure file walks: no MongoDB, no compilation.
@Suite("Driver boundary")
struct DriverBoundaryTests {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static var driverImport: Regex<(Substring, Substring?, Substring)> {
        #/^(@testable\s+)?import\s+(MongoKitten|MongoCore|MongoClient|BSON|Meow)\b/#
    }

    static var driverIdentifier: Regex<(Substring, Substring)> {
        #/\b(MongoDatabase|MongoCluster|MongoCollection|Document|ObjectId|ConnectionSettings|Primitive|BSON[A-Za-z]*)\b/#
    }

    /// Package-relative paths of every `.swift` file under `directory`.
    static func swiftFiles(under directory: String) -> [String] {
        let base = packageRoot.appending(path: directory).path
        guard let walker = FileManager.default.enumerator(atPath: base) else { return [] }
        return walker.compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") }
            .map { "\(directory)/\($0)" }
            .sorted()
    }

    /// Non-comment lines of a package-relative file, trimmed, with 1-based numbers.
    static func codeLines(_ path: String) throws -> [(number: Int, text: String)] {
        let source = try String(contentsOf: packageRoot.appending(path: path), encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap {
            let text = $0.element.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("//") ? nil : ($0.offset + 1, text)
        }
    }

    @Test("driver imports stay inside CumulusData and CumulusQueue")
    func driverImportsStayInsideCumulusDataAndQueue() throws {
        let files = Self.swiftFiles(under: "Sources")
        #expect(files.contains("Sources/CumulusData/Database.swift"))
        #expect(files.contains("Sources/cumulus/AppTemplate/app/models/Note.swift"))

        var violations: [String] = []
        for file in files
        where !file.hasPrefix("Sources/CumulusData/") && !file.hasPrefix("Sources/CumulusQueue/") {
            for line in try Self.codeLines(file) where line.text.firstMatch(of: Self.driverImport) != nil {
                violations.append("\(file):\(line.number)")
            }
        }
        #expect(violations.isEmpty, "driver import outside CumulusData/CumulusQueue: \(violations)")
    }

    @Test("nothing re-exports the driver")
    func nothingReExportsTheDriver() throws {
        var violations: [String] = []
        for file in Self.swiftFiles(under: "Sources") {
            for line in try Self.codeLines(file) where line.text.contains("@_exported") {
                violations.append("\(file):\(line.number)")
            }
        }
        #expect(violations.isEmpty, "@_exported found: \(violations)")
    }

    struct Hit: Hashable {
        let file: String
        let declaration: String
    }

    @Test("public surface mentions only the allowed driver types")
    func publicSurfaceMentionsOnlyTheAllowedDriverTypes() throws {
        let files = Self.swiftFiles(under: "Sources/CumulusData").filter {
            !$0.dropFirst("Sources/CumulusData/".count).contains("/")
        }
        #expect(files.contains("Sources/CumulusData/Database.swift"))

        var hits: Set<Hit> = []
        for file in files {
            let basename = (file as NSString).lastPathComponent
            for declaration in try Self.publicDeclarations(in: file)
            where declaration.firstMatch(of: Self.driverIdentifier) != nil {
                hits.insert(Hit(file: basename, declaration: declaration))
            }
        }
        let allowed: Set<Hit> = [
            Hit(file: "Macros.swift", declaration: "public typealias ObjectID = ObjectId"),
            Hit(file: "Database.swift", declaration: "public let mongo: MongoDatabase"),
        ]
        #expect(
            hits == allowed,
            "a public declaration mentions a driver type outside ADR 0013 §12's list — amend the ADR (new extends record) before widening this allowlist. Found: \(hits.subtracting(allowed).sorted { $0.declaration < $1.declaration })"
        )
    }

    /// Whitespace-collapsed public declarations (through the first `{`), plus
    /// every requirement line inside a `public protocol` body.
    static func publicDeclarations(in file: String) throws -> [String] {
        let lines = try codeLines(file).map(\.text)
        var result: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard line.hasPrefix("public") else {
                index += 1
                continue
            }
            var declaration = line
            var next = index + 1
            func unbalanced(_ s: String) -> Bool {
                s.filter { $0 == "(" }.count > s.filter { $0 == ")" }.count
                    || s.filter { $0 == "<" }.count > s.filter { $0 == ">" }.count
            }
            while !declaration.contains("{"), next < lines.count,
                unbalanced(declaration) || lines[next].hasPrefix("->") || lines[next].hasPrefix("where")
            {
                declaration += " " + lines[next]
                next += 1
            }
            if let brace = declaration.firstIndex(of: "{") {
                declaration = String(declaration[..<brace])
            }
            result.append(collapse(declaration))

            if line.hasPrefix("public protocol") || line.contains(" protocol ") {
                var depth = line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count
                var body = index + 1
                while depth > 0, body < lines.count {
                    let inner = lines[body]
                    if depth == 1, !inner.isEmpty, inner != "}" { result.append(collapse(inner)) }
                    depth += inner.filter { $0 == "{" }.count - inner.filter { $0 == "}" }.count
                    body += 1
                }
                next = body
            }
            index = max(next, index + 1)
        }
        return result
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test("tests connect through the framework path")
    func testsConnectThroughTheFrameworkPath() throws {
        let files = ["Tests", "Sources/CumulusTesting", "Sources/CumulusFixtures"].flatMap(
            Self.swiftFiles(under:))
        #expect(files.contains("Tests/CumulusDataTests/DatabaseTests.swift"))

        var violations: [String] = []
        for file in files where file != "Tests/CumulusDataTests/DriverBoundaryTests.swift" {
            for line in try Self.codeLines(file)
            where line.text.contains("MongoDatabase.connect(")
                || line.text.contains("MongoCluster(connectingTo")
            {
                violations.append("\(file):\(line.number)")
            }
        }
        #expect(violations.isEmpty, "direct driver connect: \(violations)")
    }
}
