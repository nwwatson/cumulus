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
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.headingFont = try optional(.headingFont) ?? self.headingFont
                    self.headingFontSize = try optional(.headingFontSize) ?? self.headingFontSize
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

                static var fieldDefaults: [CumulusData.FieldDefault<Typography>] {
                    var defaults: [CumulusData.FieldDefault<Typography>] = []
                    _ = try? Typography(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Typography.headingFont, prefix: "headingFont")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Typography.headingFontSize, prefix: "headingFontSize")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Typography>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.headingFont, at: \\Typography.headingFont, path: "headingFont"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.headingFontSize, at: \\Typography.headingFontSize, path: "headingFontSize"))
                    throw CumulusData._CumulusDefaultsRead()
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
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try optional(.id)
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

                static var fieldDefaults: [CumulusData.FieldDefault<Link>] {
                    return []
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
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.x = try optional(.x) ?? self.x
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

                static var fieldDefaults: [CumulusData.FieldDefault<E>] {
                    var defaults: [CumulusData.FieldDefault<E>] = []
                    _ = try? E(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\E.x, prefix: "x")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<E>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.x, at: \\E.x, path: "x"))
                    throw CumulusData._CumulusDefaultsRead()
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
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try optional(.id) ?? self.id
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

                static var fieldDefaults: [CumulusData.FieldDefault<Link>] {
                    var defaults: [CumulusData.FieldDefault<Link>] = []
                    _ = try? Link(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Link.id, prefix: "id")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Link>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.id, at: \\Link.id, path: "id"))
                    throw CumulusData._CumulusDefaultsRead()
                }
            }
            """)
    }

    /// A static spelled like the container `c` needs neither `Self.` nor a
    /// rename: the default is not copied into `init(from:)`.
    @Test func staticNamedLikeTheContainerIsNotCopied() {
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
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.x = try optional(.x) ?? self.x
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

                static var fieldDefaults: [CumulusData.FieldDefault<Box>] {
                    var defaults: [CumulusData.FieldDefault<Box>] = []
                    _ = try? Box(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Box.x, prefix: "x")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Box>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.x, at: \\Box.x, path: "x"))
                    throw CumulusData._CumulusDefaultsRead()
                }
            }
            """)
    }

    /// #191: a struct nested in another type may name the enclosing type's
    /// members bare. The extension is `Outer.Inner`, which cannot see `Kind`
    /// or `o`, so the expansion must spell neither: no type is named in
    /// `init(from:)` and no default is copied into it.
    @Test func nestedStructNamesNoTypeOrDefault() {
        expandsTo(
            """
            struct Outer {
                enum Kind: String, Codable {
                    case a
                    case b
                }
                static let o = 3

                @Embedded
                struct Inner {
                    var k: Kind = .a
                    var x: Int = o
                    var maybe: Kind?
                    let fixed: [Kind]
                }
            }
            """,
            """
            struct Outer {
                enum Kind: String, Codable {
                    case a
                    case b
                }
                static let o = 3
                struct Inner {
                    var k: Kind = .a
                    var x: Int = o
                    var maybe: Kind?
                    let fixed: [Kind]
                }
            }

            extension Outer.Inner: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case k, x, maybe, fixed
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.k = try optional(.k) ?? self.k
                    self.x = try optional(.x) ?? self.x
                    self.maybe = try optional(.maybe)
                    self.fixed = try required(.fixed)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.k, forKey: .k)
                    try c.encode(self.x, forKey: .x)
                    try c.encodeIfPresent(self.maybe, forKey: .maybe)
                    try c.encode(self.fixed, forKey: .fixed)
                }

                static var fieldKeyPaths: [PartialKeyPath<Outer.Inner>] {
                    var paths: [PartialKeyPath<Outer.Inner>] = [\\Outer.Inner.k, \\Outer.Inner.x, \\Outer.Inner.maybe, \\Outer.Inner.fixed]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Outer.Inner.k)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Outer.Inner.x)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Outer.Inner>) -> CumulusData.FieldPath? {
                    if keyPath == \\Outer.Inner.k {
                        return "k"
                    }
                    if keyPath == \\Outer.Inner.x {
                        return "x"
                    }
                    if keyPath == \\Outer.Inner.maybe {
                        return "maybe"
                    }
                    if keyPath == \\Outer.Inner.fixed {
                        return "fixed"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Outer.Inner.k, prefix: "k") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Outer.Inner.x, prefix: "x") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Outer.Inner>] {
                    var defaults: [CumulusData.FieldDefault<Outer.Inner>] = []
                    _ = try? Outer.Inner(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Outer.Inner.k, prefix: "k")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Outer.Inner.x, prefix: "x")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Outer.Inner>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.k, at: \\Outer.Inner.k, path: "k"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.x, at: \\Outer.Inner.x, path: "x"))
                    throw CumulusData._CumulusDefaultsRead()
                }
            }
            """)
    }

    /// #191 review: on a generic struct whose parameter is `T`, the helpers'
    /// generic parameter must not be `T` too, or it shadows the struct's own
    /// and the expansion does not compile. It is a `makeUniqueName` name.
    @Test func genericParameterNamedTIsNotShadowed() {
        expandsTo(
            """
            @Embedded
            struct Box<T: Codable & Sendable> {
                var value: T
                var n: Int = 1
            }
            """,
            """

            struct Box<T: Codable & Sendable> {
                var value: T
                var n: Int = 1
            }

            extension Box: CumulusData.Embedded {
                enum CodingKeys: String, CodingKey {
                    case value, n
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.value = try required(.value)
                    self.n = try optional(.n) ?? self.n
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.value, forKey: .value)
                    try c.encode(self.n, forKey: .n)
                }

                static var fieldKeyPaths: [PartialKeyPath<Box>] {
                    var paths: [PartialKeyPath<Box>] = [\\Box.value, \\Box.n]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Box.value)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Box.n)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Box>) -> CumulusData.FieldPath? {
                    if keyPath == \\Box.value {
                        return "value"
                    }
                    if keyPath == \\Box.n {
                        return "n"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Box.value, prefix: "value") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Box.n, prefix: "n") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Box>] {
                    var defaults: [CumulusData.FieldDefault<Box>] = []
                    _ = try? Box(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Box.value, prefix: "value")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Box.n, prefix: "n")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Box>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.n, at: \\Box.n, path: "n"))
                    throw CumulusData._CumulusDefaultsRead()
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
