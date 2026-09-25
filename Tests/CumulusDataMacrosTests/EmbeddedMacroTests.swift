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
                    headingFont = try c.decodeIfPresent(String.self, forKey: .headingFont) ?? "Playfair Display"
                    headingFontSize = try c.decodeIfPresent(Double.self, forKey: .headingFontSize) ?? 2.25
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(headingFont, forKey: .headingFont)
                    try c.encode(headingFontSize, forKey: .headingFontSize)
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
                    id = try c.decodeIfPresent(String.self, forKey: .id)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encodeIfPresent(id, forKey: .id)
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
}
