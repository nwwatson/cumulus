import SwiftSyntaxMacrosGenericTestSupport
import Testing

/// `@Embedded`'s expansion: `@Model`'s minus the collection and the `_id`
/// rename, plus the `fieldKeyPaths` a parent composes paths with.
@Suite("@Embedded expansion")
struct EmbeddedMacroExpansionTests {
    @Test func typographyExpandsWithFieldKeyPaths() {
        expandsTo(
            """
            @Embedded
            struct Typography: Equatable {
                var headingFont = "Playfair Display"
                var headingFontSize = 2.25
            }
            """,
            """
            struct Typography: Equatable {
                var headingFont = "Playfair Display"
                var headingFontSize = 2.25
            }

            extension Typography: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case headingFont, headingFontSize
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.headingFont = try c.decodeIfPresent(String.self, forKey: .headingFont) ?? "Playfair Display"
                    self.headingFontSize = try c.decodeIfPresent(Double.self, forKey: .headingFontSize) ?? 2.25
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.headingFont, forKey: .headingFont)
                    try c.encode(self.headingFontSize, forKey: .headingFontSize)
                }

                static var fieldKeyPaths: [PartialKeyPath<Typography>] {
                    var paths: [PartialKeyPath<Typography>] = [\\Typography.headingFont, \\Typography.headingFontSize]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Typography.headingFont)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Typography.headingFontSize)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Typography>) -> CumulusData.FieldPath? {
                    if keyPath == \\Typography.headingFont {
                        return "headingFont"
                    }
                    if keyPath == \\Typography.headingFontSize {
                        return "headingFontSize"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Typography.headingFont, prefix: "headingFont") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Typography.headingFontSize, prefix: "headingFontSize") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }

    /// `id` is `@Model`'s convention; inside a sub-document it is an ordinary
    /// field.
    @Test func idIsNotRenamed() {
        expandsTo(
            """
            @Embedded
            struct Link {
                var id: String?
            }
            """,
            """
            struct Link {
                var id: String?
            }

            extension Link: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case id
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.id = try c.decodeIfPresent(String.self, forKey: .id)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encodeIfPresent(self.id, forKey: .id)
                }

                static var fieldKeyPaths: [PartialKeyPath<Link>] {
                    return [\\Link.id]
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Link>) -> CumulusData.FieldPath? {
                    if keyPath == \\Link.id {
                        return "id"
                    }
                    return nil
                }
            }
            """)
    }

    @Test func handWrittenConformanceEmitsNoClause() {
        expandsTo(
            """
            @Embedded
            struct E: Embedded, Equatable {
                var x = 1
            }
            """,
            """
            struct E: Embedded, Equatable {
                var x = 1
            }

            extension E {
                enum CodingKeys: String, CodingKey {
                    case x
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.x = try c.decodeIfPresent(Int.self, forKey: .x) ?? 1
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.x, forKey: .x)
                }

                static var fieldKeyPaths: [PartialKeyPath<E>] {
                    var paths: [PartialKeyPath<E>] = [\\E.x]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\E.x)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<E>) -> CumulusData.FieldPath? {
                    if keyPath == \\E.x {
                        return "x"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\E.x, prefix: "x") {
                        return path
                    }
                    return nil
                }
            }
            """, compilerAddsConformance: false)
    }

    /// The required-`id` rule is `@Model`'s alone: here a default applies as
    /// for any other field.
    @Test func defaultedIDIsAnOrdinaryField() {
        expandsTo(
            """
            @Embedded
            struct Link {
                var id: String = ""
            }
            """,
            """
            struct Link {
                var id: String = ""
            }

            extension Link: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case id
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                }

                static var fieldKeyPaths: [PartialKeyPath<Link>] {
                    var paths: [PartialKeyPath<Link>] = [\\Link.id]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Link.id)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Link>) -> CumulusData.FieldPath? {
                    if keyPath == \\Link.id {
                        return "id"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Link.id, prefix: "id") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }

    @Test func staticNamedLikeTheContainerIsQualifiedNotRenamed() {
        expandsTo(
            """
            @Embedded
            struct Box {
                static let c = 1
                var x: Int = c
            }
            """,
            """
            struct Box {
                static let c = 1
                var x: Int = c
            }

            extension Box: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case x
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.x = try c.decodeIfPresent(Int.self, forKey: .x) ?? Self.c
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.x, forKey: .x)
                }

                static var fieldKeyPaths: [PartialKeyPath<Box>] {
                    var paths: [PartialKeyPath<Box>] = [\\Box.x]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Box.x)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Box>) -> CumulusData.FieldPath? {
                    if keyPath == \\Box.x {
                        return "x"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Box.x, prefix: "x") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }

    @Test func onlyTheNamedLocalIsRenamed() {
        expandsTo(
            """
            @Embedded
            struct Pair {
                var x: Int = decoder
                var y: Int = 1
            }
            """,
            """
            struct Pair {
                var x: Int = decoder
                var y: Int = 1
            }

            extension Pair: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case x, y
                }

                init(from __macro_local_7decoderfMu_: any Decoder) throws {
                    let c = try __macro_local_7decoderfMu_.container(keyedBy: CodingKeys.self)
                    self.x = try c.decodeIfPresent(Int.self, forKey: .x) ?? decoder
                    self.y = try c.decodeIfPresent(Int.self, forKey: .y) ?? 1
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.x, forKey: .x)
                    try c.encode(self.y, forKey: .y)
                }

                static var fieldKeyPaths: [PartialKeyPath<Pair>] {
                    var paths: [PartialKeyPath<Pair>] = [\\Pair.x, \\Pair.y]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Pair.x)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Pair.y)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Pair>) -> CumulusData.FieldPath? {
                    if keyPath == \\Pair.x {
                        return "x"
                    }
                    if keyPath == \\Pair.y {
                        return "y"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Pair.x, prefix: "x") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Pair.y, prefix: "y") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }
}

@Suite("@Embedded diagnostics")
struct EmbeddedMacroDiagnosticTests {
    @Test func refusesAnEnum() {
        expandsTo(
            """
            @Embedded
            enum Theme {
                case light
            }
            """,
            """
            enum Theme {
                case light
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "'@Embedded' can only be applied to a struct", line: 1, column: 1)
            ])
    }

    @Test func refusesAnUnreadableProperty() {
        expandsTo(
            """
            @Embedded
            struct Theme {
                var accent = Color.blue
            }
            """,
            """
            struct Theme {
                var accent = Color.blue
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'accent' needs a type annotation or a literal initializer '@Embedded' can read",
                    line: 3, column: 9)
            ])
    }

    @Test func refusesMultipleBindings() {
        expandsTo(
            """
            @Embedded
            struct Theme {
                var a, b: Int
            }
            """,
            """
            struct Theme {
                var a, b: Int
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "'@Embedded' reads one stored property per declaration; declare 'a', 'b' separately",
                    line: 3, column: 9)
            ])
    }

    @Test func refusesALetWithADefault() {
        expandsTo(
            """
            @Embedded
            struct Theme {
                let x: Int = 5
            }
            """,
            """
            struct Theme {
                let x: Int = 5
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'x' is a 'let' with a default value, which '@Embedded' cannot decode; declare it with 'var'",
                    line: 3, column: 9)
            ])
    }
}
