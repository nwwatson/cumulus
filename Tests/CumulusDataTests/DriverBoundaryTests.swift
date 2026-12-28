import Foundation
import Testing

/// ADR 0013 §12's driver boundary, kept true by scanning the source tree
/// (ADR 0015). Pure file walks: no MongoDB, no compilation. Every scan runs
/// on text with comments and string-literal contents blanked, delimiters
/// kept (`strip(_:)`).
///
/// Every regex here that uses `\b` sets `.wordBoundaryKind(.simple)`: the
/// default `\b` is a Unicode (UAX #29) word boundary, under which
/// `MongoKitten.Document` and `x:MongoDatabase` are single words, so a
/// module-qualified or colon-adjacent driver type would go unseen.
@Suite("Driver boundary")
struct DriverBoundaryTests {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func regex(_ pattern: String) -> Regex<AnyRegexOutput> {
        try! Regex(pattern).wordBoundaryKind(.simple)
    }

    /// The driver modules the `MongoKitten` and `MongoCore` products close
    /// over. `Meow` is a separate product Cumulus does not link, and
    /// `_MongoKittenCrypto` is not exported.
    static let driverSourceDirectories = [
        ".build/checkouts/MongoKitten/Sources/MongoKitten",
        ".build/checkouts/MongoKitten/Sources/MongoClient",
        ".build/checkouts/MongoKitten/Sources/MongoKittenCore",
        ".build/checkouts/MongoKitten/Sources/MongoCore",
        ".build/checkouts/BSON/Sources/BSON",
    ]

    // MARK: File access

    /// Package-relative paths of every `.swift` file under `directory`, recursively.
    static func swiftFiles(under directory: String) -> [String] {
        let base = packageRoot.appending(path: directory).path
        guard let walker = FileManager.default.enumerator(atPath: base) else { return [] }
        return walker.compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") }
            .map { "\(directory)/\($0)" }
            .sorted()
    }

    /// A package-relative file's source after `strip(_:)`.
    static func strippedSource(_ path: String) throws -> String {
        strip(try String(contentsOf: packageRoot.appending(path: path), encoding: .utf8))
    }

    /// Lines of a package-relative file after `strip(_:)`, trimmed, with 1-based numbers.
    static func strippedLines(_ path: String) throws -> [(number: Int, text: String)] {
        try strippedSource(path).split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated().map { ($0.offset + 1, $0.element.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: Stripper

    /// `source` with every `//` comment and `/* … */` comment (nested)
    /// replaced by spaces, and every string literal's contents (`"…"`,
    /// `"""…"""`, raw `#"…"#`, interpolations included) replaced by spaces
    /// with its delimiters kept, so `= "x"` still ends a statement rather than
    /// leaving a trailing `=` joiner. Newlines are kept so line numbers survive.
    static func strip(_ source: String) -> String {
        let scalars = Array(source.unicodeScalars)
        var out = scalars
        func blank(_ range: Range<Int>) {
            for index in range where out[index] != "\n" { out[index] = " " }
        }
        var index = 0
        while index < scalars.count {
            let next = index + 1 < scalars.count ? scalars[index + 1] : " "
            if scalars[index] == "/", next == "/" {
                var end = index
                while end < scalars.count, scalars[end] != "\n" { end += 1 }
                blank(index..<end)
                index = end
            } else if scalars[index] == "/", next == "*" {
                let end = blockCommentEnd(scalars, from: index)
                blank(index..<end)
                index = end
            } else if let end = stringLiteralEnd(scalars, from: index) {
                let (open, close) = stringDelimiters(scalars, from: index, to: end)
                blank((index + open)..<(end - close))
                index = end
            } else {
                index += 1
            }
        }
        var result = String.UnicodeScalarView()
        result.append(contentsOf: out)
        return String(result)
    }

    /// The index just past the (possibly nested) block comment opening at `start`.
    static func blockCommentEnd(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var depth = 0
        var index = start
        while index < s.count {
            let next = index + 1 < s.count ? s[index + 1] : " "
            if s[index] == "/", next == "*" {
                depth += 1
                index += 2
            } else if s[index] == "*", next == "/" {
                depth -= 1
                index += 2
                if depth == 0 { return index }
            } else {
                index += 1
            }
        }
        return s.count
    }

    /// The index just past the string literal opening at `start`, or nil if
    /// none opens there.
    static func stringLiteralEnd(_ s: [Unicode.Scalar], from start: Int) -> Int? {
        func matches(_ text: String, at index: Int) -> Bool {
            let pattern = Array(text.unicodeScalars)
            guard index + pattern.count <= s.count else { return false }
            return Array(s[index..<(index + pattern.count)]) == pattern
        }
        var hashes = 0
        while start + hashes < s.count, s[start + hashes] == "#" { hashes += 1 }
        guard start + hashes < s.count, s[start + hashes] == "\"" else { return nil }
        let pounds = String(repeating: "#", count: hashes)
        let multiline = matches("\"\"\"", at: start + hashes)
        let closing = (multiline ? "\"\"\"" : "\"") + pounds
        var index = start + hashes + (multiline ? 3 : 1)
        while index < s.count {
            if s[index] == "\\", matches(pounds, at: index + 1) {
                let escaped = index + 1 + hashes
                if escaped < s.count, s[escaped] == "(" {
                    index = interpolationEnd(s, from: escaped + 1)
                } else {
                    index = escaped + 1
                }
            } else if matches(closing, at: index) {
                return index + closing.unicodeScalars.count
            } else if !multiline, s[index] == "\n" {
                return index
            } else {
                index += 1
            }
        }
        return s.count
    }

    /// Lengths of the opening and closing delimiters of the literal that
    /// spans `start..<end` — `#`s plus `"` or `"""`. `close` is 0 when the
    /// literal ran to a newline or end of input without closing.
    static func stringDelimiters(
        _ s: [Unicode.Scalar], from start: Int, to end: Int
    ) -> (open: Int, close: Int) {
        var hashes = 0
        while start + hashes < s.count, s[start + hashes] == "#" { hashes += 1 }
        let tripleQuote: [Unicode.Scalar] = ["\"", "\"", "\""]
        let quoteStart = start + hashes
        let isMultiline =
            quoteStart + 3 <= s.count && Array(s[quoteStart..<(quoteStart + 3)]) == tripleQuote
        let quotes = isMultiline ? 3 : 1
        let open = hashes + quotes
        let closing =
            [Unicode.Scalar](repeating: "\"", count: quotes)
            + [Unicode.Scalar](repeating: "#", count: hashes)
        let closeStart = end - closing.count
        guard closeStart >= start + open, Array(s[closeStart..<end]) == closing else {
            return (open, 0)
        }
        return (open, closing.count)
    }

    /// The index just past the `)` closing an interpolation whose body starts at `start`.
    static func interpolationEnd(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var depth = 1
        var index = start
        while index < s.count {
            if let end = stringLiteralEnd(s, from: index) {
                index = end
                continue
            }
            if s[index] == "(" { depth += 1 }
            if s[index] == ")" {
                depth -= 1
                if depth == 0 { return index + 1 }
            }
            index += 1
        }
        return s.count
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The compiled patterns and the scans that use them. `Regex` is not
    /// `Sendable`, so the patterns live in a value each test builds once
    /// rather than in static storage. (Not `Scanner`, which would shadow
    /// Foundation's.)
    struct DriverScanner {
        let driverImport = DriverBoundaryTests.regex(
            #"^(?:(?:@\w+(?:\([^)]*\))?|public|package|internal|fileprivate|private)\s+)*import\s+"#
                + #"((struct|class|enum|protocol|typealias|func|var|let|actor|macro)\s+)?"#
                + #"(MongoKitten|MongoKittenCore|MongoCore|MongoClient|BSON|Meow)\b"#)

        /// A driver connect entry point reached directly — `MongoDatabase` /
        /// `MongoCluster` / `MongoConnection` / `MongoSingleConnectionPool`
        /// followed by `.connect`/`.lazyConnect` (the dot may sit on the next
        /// line, as swift-format wraps it) or by a same-line `(` (a `(` on the
        /// next line is not a call in Swift). Run over whole-file text.
        let directConnect = DriverBoundaryTests.regex(
            #"\b(MongoDatabase|MongoCluster|MongoConnection|MongoSingleConnectionPool)\b"#
                + #"(\s*\.\s*(lazyC|c)onnect\b|[ \t]*\()"#)

        /// Where a `public`/`open` declaration starts, wherever it sits on a line.
        /// The lookahead keeps `func open()`, `.open`, `case open` and
        /// `f(open: x)` from starting one.
        let declarationStart: Regex<AnyRegexOutput> = {
            let followers = [
                #"@\w+"#, "class", "struct", "enum", "actor", "protocol", "extension", "func", "var", "let",
                "subscript", "init", "typealias", "associatedtype", "static", "final", "override",
                "convenience", "required", "dynamic", "lazy", "weak", "unowned", "indirect", "nonisolated",
                "mutating", "nonmutating", "prefix", "postfix", "infix", "operator", "macro", "private",
                "fileprivate", "internal", "package", "distributed", "consuming", "borrowing",
            ]
            return DriverBoundaryTests.regex(
                #"\b(public|open)\b(?=\s+(?:"# + followers.joined(separator: "|") + #")\b)"#)
        }()

        /// A line ending with one of these continues onto the next line.
        let trailingJoiner = DriverBoundaryTests.regex(
            #"(,|:|=|->|\(|\[|<|&|\bwhere|\bthrows|\brethrows|\basync|\bsome|\bany)$"#)

        /// A line starting with one of these continues the previous line.
        let leadingJoiner = DriverBoundaryTests.regex(
            #"^(->|where\b|throws\b|rethrows\b|async\b|,|:|\)|\]|>|<|&|=|\.|\{)"#)

        /// A top-level (column-0) public nominal type declaration; group 1 is its name.
        let driverTypeDeclaration = DriverBoundaryTests.regex(
            #"^(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:final\s+|indirect\s+)?"#
                + #"(?:struct|class|enum|protocol|typealias|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#)

        /// A public nominal CumulusData declares, at any nesting; group 1 is its name.
        let ownTypeDeclaration = DriverBoundaryTests.regex(
            #"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:final\s+|indirect\s+)?"#
                + #"(?:struct|class|enum|protocol|typealias|actor|macro)\s+([A-Za-z_][A-Za-z0-9_]*)"#)

        /// The access keyword and any attributes that open a declaration's header.
        let accessPrefix = DriverBoundaryTests.regex(#"^(public|open)\s+(?:@\w+(?:\([^)]*\))?\s+)*"#)
        let protocolHeader = DriverBoundaryTests.regex(#"^protocol\b"#)
        let enumHeader = DriverBoundaryTests.regex(#"^(indirect\s+)?enum\b"#)
        let enumCase = DriverBoundaryTests.regex(#"^(indirect\s+)?case\b"#)
        let extensionHeader = DriverBoundaryTests.regex(#"^extension\b"#)
        /// A `public extension` member that opts out of being public.
        let restrictedMember = DriverBoundaryTests.regex(
            #"^(?:@\w+(?:\([^)]*\))?\s+)*(private|fileprivate|internal|package)\b"#)

        // MARK: Declaration bounder

        /// One statement of stripped `text` starting at `start`: it ends at a
        /// `{`, `}` or `;` outside parentheses/brackets, or at a newline outside
        /// them that no joiner continues. `brace` is the `{` it stopped at, if any.
        func boundStatement(
            in text: String, from start: String.Index
        ) -> (text: String, end: String.Index, brace: String.Index?) {
            var depth = 0
            var index = start
            while index < text.endIndex {
                let character = text[index]
                switch character {
                case "(", "[": depth += 1
                case ")", "]": depth = max(0, depth - 1)
                case "{" where depth == 0: return (String(text[start..<index]), index, index)
                case "}" where depth == 0, ";" where depth == 0:
                    return (String(text[start..<index]), index, nil)
                case "\n" where depth == 0:
                    let soFar = text[start..<index].trimmingCharacters(in: .whitespaces)
                    if soFar.firstMatch(of: trailingJoiner) == nil,
                        nextNonEmptyLine(in: text, after: index)?.firstMatch(of: leadingJoiner) == nil
                    {
                        return (String(text[start..<index]), index, nil)
                    }
                default: break
                }
                index = text.index(after: index)
            }
            return (String(text[start...]), text.endIndex, nil)
        }

        /// The first non-blank line after the newline at `newline`, trimmed.
        func nextNonEmptyLine(in text: String, after newline: String.Index) -> String? {
            var lineStart = text.index(after: newline)
            while lineStart < text.endIndex {
                let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
                let line = text[lineStart..<lineEnd].trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { return line }
                lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
            }
            return nil
        }

        /// Whitespace-collapsed declarations of stripped `text`: every
        /// `public`/`open` declaration (through its first `{`), plus every
        /// requirement of a `public protocol`, every case of a `public enum`, and
        /// every non-restricted member of a `public extension`.
        func publicDeclarations(in text: String) -> [String] {
            var result: [String] = []
            for start in text.matches(of: declarationStart) {
                let statement = boundStatement(in: text, from: start.range.lowerBound)
                result.append(DriverBoundaryTests.collapse(statement.text))
                guard let brace = statement.brace else { continue }
                let header = DriverBoundaryTests.collapse(statement.text).replacing(
                    accessPrefix, with: "", maxReplacements: 1)
                let keep: (String) -> Bool
                if header.firstMatch(of: protocolHeader) != nil {
                    keep = { _ in true }
                } else if header.firstMatch(of: enumHeader) != nil {
                    keep = { $0.firstMatch(of: enumCase) != nil }
                } else if header.firstMatch(of: extensionHeader) != nil {
                    keep = { $0.firstMatch(of: restrictedMember) == nil }
                } else {
                    continue
                }
                result += bodyStatements(in: text, openingAt: brace).filter(keep)
            }
            return result
        }

        /// Statements directly inside the `{ … }` opening at `brace`, with every
        /// nested brace region (braces included) blanked.
        func bodyStatements(in text: String, openingAt brace: String.Index) -> [String] {
            var body = ""
            var depth = 0
            for character in text[text.index(after: brace)...] {
                if character == "{" { depth += 1 }
                if character == "}" {
                    if depth == 0 { break }
                    depth -= 1
                    body.append(" ")
                    continue
                }
                body.append(depth > 0 && character != "\n" ? " " : character)
            }
            var statements: [String] = []
            var index = body.startIndex
            while index < body.endIndex {
                if body[index].isWhitespace || body[index] == ";" {
                    index = body.index(after: index)
                    continue
                }
                let statement = boundStatement(in: body, from: index)
                let collapsed = DriverBoundaryTests.collapse(statement.text)
                if !collapsed.isEmpty { statements.append(collapsed) }
                index = statement.end < body.endIndex ? body.index(after: statement.end) : body.endIndex
            }
            return statements
        }

        // MARK: Driver identifiers

        /// Top-level public type names the driver modules declare, minus the
        /// public nominals CumulusData declares itself (inside CumulusData an
        /// unqualified `Model` or `FieldPath` is Cumulus's own).
        func driverTypeNames() throws -> Set<String> {
            var names: Set<String> = []
            for directory in DriverBoundaryTests.driverSourceDirectories {
                for file in DriverBoundaryTests.swiftFiles(under: directory) {
                    for line in try DriverBoundaryTests.strippedSource(file).split(separator: "\n") {
                        if let match = line.firstMatch(of: driverTypeDeclaration),
                            let name = match[1].substring
                        {
                            names.insert(String(name))
                        }
                    }
                }
            }
            for file in DriverBoundaryTests.swiftFiles(under: "Sources/CumulusData") {
                for line in try DriverBoundaryTests.strippedSource(file).split(separator: "\n") {
                    if let match = line.firstMatch(of: ownTypeDeclaration), let name = match[1].substring {
                        names.remove(String(name))
                    }
                }
            }
            return names
        }
    }

    // MARK: Tests

    @Test("driver imports stay inside CumulusData and CumulusQueue")
    func driverImportsStayInsideCumulusDataAndQueue() throws {
        let files = Self.swiftFiles(under: "Sources")
        #expect(files.contains("Sources/CumulusData/Database.swift"))
        #expect(files.contains("Sources/cumulus/AppTemplate/app/models/Note.swift"))

        let driverImport = DriverScanner().driverImport
        var violations: [String] = []
        for file in files
        where !file.hasPrefix("Sources/CumulusData/") && !file.hasPrefix("Sources/CumulusQueue/") {
            for line in try Self.strippedLines(file) where line.text.firstMatch(of: driverImport) != nil {
                violations.append("\(file):\(line.number)")
            }
        }
        #expect(violations.isEmpty, "driver import outside CumulusData/CumulusQueue: \(violations)")
    }

    /// ADR 0114 decision 6: `db.mongo` is always the first connection, so an
    /// operation run through it would wait behind a slow query. Inside
    /// Cumulus they go through `Database.run(_:)`.
    @Test("nothing in Cumulus runs an operation through db.mongo")
    func nothingRunsThroughTheEscapeHatch() throws {
        let files = Self.swiftFiles(under: "Sources")
        let pool = "Sources/CumulusData/ConnectionPool.swift"
        #expect(files.contains(pool))
        #expect(files.contains("Sources/CumulusQueue/JobStore.swift"))

        let escapeHatch = Self.regex(#"\.mongo\b"#)
        var violations: [String] = []
        for file in files where file != pool {
            for line in try Self.strippedLines(file) where line.text.firstMatch(of: escapeHatch) != nil {
                violations.append("\(file):\(line.number)")
            }
        }
        #expect(violations.isEmpty, "use db.run { mongo in … } instead of db.mongo: \(violations)")
    }

    @Test("the only re-exports are the scoped ObjectId and Attachment imports")
    func nothingReExportsTheDriver() throws {
        let files = Self.swiftFiles(under: "Sources")
        #expect(files.contains("Sources/CumulusData/Database.swift"))

        // ADR 0060 authorises the first line and ADR 0086 the second; a third
        // `@_exported`, or a widened one, fails.
        var found: [String] = []
        for file in files {
            for line in try Self.strippedLines(file) where line.text.contains("@_exported") {
                let collapsed = line.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                found.append("\(file): \(collapsed)")
            }
        }
        #expect(
            found == [
                "Sources/CumulusData/Macros.swift: @_exported import struct CumulusCore.Attachment",
                "Sources/CumulusData/Macros.swift: @_exported import struct MongoKitten.ObjectId",
            ])
    }

    struct Hit: Hashable {
        let file: String
        let declaration: String
    }

    @Test("public surface mentions only the allowed driver types")
    func publicSurfaceMentionsOnlyTheAllowedDriverTypes() throws {
        let layoutMoved =
            "driver sources not found under .build/checkouts — has the .build layout moved, or is this running outside `swift test`?"
        for directory in Self.driverSourceDirectories {
            try #require(
                FileManager.default.fileExists(atPath: Self.packageRoot.appending(path: directory).path),
                "\(directory): \(layoutMoved)")
        }
        let scanner = DriverScanner()
        let names = try scanner.driverTypeNames()
        try #require(
            names.isSuperset(of: ["Document", "ObjectId", "MongoDatabase", "FindQueryBuilder"])
                && names.count >= 100,
            "\(names.count) driver type names derived: \(layoutMoved)")
        // Built after the `#require` above: an empty name set would make an
        // empty alternative that matches everywhere.
        let driverIdentifier = Self.regex(
            #"\b(Mongo\w*|BSON\w*|"# + names.sorted().joined(separator: "|") + #")\b"#)

        // CumulusQueue imports the driver too (ADR 0015) and must keep it
        // out of its public API as well (ADR 0040 §4). CumulusTesting wraps
        // the queue's test calls and must not leak it either (ADR 0040 §9).
        let files = ["Sources/CumulusData", "Sources/CumulusQueue", "Sources/CumulusTesting"]
            .flatMap(Self.swiftFiles(under:))
        #expect(files.contains("Sources/CumulusData/Database.swift"))
        #expect(files.contains("Sources/CumulusQueue/JobQueue.swift"))
        #expect(files.contains("Sources/CumulusTesting/JobQueue+PerformEnqueued.swift"))

        var hits: Set<Hit> = []
        for file in files {
            let basename = (file as NSString).lastPathComponent
            for declaration in scanner.publicDeclarations(in: try Self.strippedSource(file))
            where declaration.firstMatch(of: driverIdentifier) != nil {
                hits.insert(Hit(file: basename, declaration: declaration))
            }
        }
        let allowed: Set<Hit> = [
            Hit(file: "Macros.swift", declaration: "public typealias ObjectID = ObjectId"),
            Hit(file: "Database.swift", declaration: "public var mongo: MongoDatabase"),
        ]
        #expect(
            hits == allowed,
            "a public declaration mentions a driver type outside ADR 0013 §12's list — amend the ADR (new extends record) before widening this allowlist. Found: \(hits.subtracting(allowed).sorted { $0.declaration < $1.declaration })"
        )
    }

    @Test("tests connect through the framework path")
    func testsConnectThroughTheFrameworkPath() throws {
        let files = ["Tests", "Sources/CumulusTesting", "Sources/CumulusFixtures"].flatMap(
            Self.swiftFiles(under:))
        #expect(files.contains("Tests/CumulusDataTests/DatabaseTests.swift"))

        let directConnect = DriverScanner().directConnect
        var violations: [String] = []
        for file in files where file != "Tests/CumulusDataTests/DriverBoundaryTests.swift" {
            let source = try Self.strippedSource(file)
            for match in source.matches(of: directConnect) {
                // Whole-text scan so a receiver wrapped above `.connect` is seen;
                // the reported line is the type name's.
                let line = source[..<match.range.lowerBound].count(where: { $0 == "\n" }) + 1
                violations.append("\(file):\(line)")
            }
        }
        #expect(violations.isEmpty, "direct driver connect: \(violations)")
    }
}
