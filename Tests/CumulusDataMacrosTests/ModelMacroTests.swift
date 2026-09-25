import SwiftSyntaxMacrosGenericTestSupport
import Testing

/// `@Model`'s expansion, pinned from the tool's formatted output. The
/// `Category` pin is ADR 0013's listing ("What `@Model` expands to") —
/// same declarations, laid out by `BasicFormat` rather than on one line.
@Suite("@Model expansion")
struct ModelMacroExpansionTests {
    @Test func categoryExpandsAsInADR0013() {
        expandsTo(
            """
            @Model("categories")
            struct Category {
                var id: ObjectID
                var name: String
                var slug: String
                var description: String?
                var position: Int = 0
            }
            """,
            """
            struct Category {
                var id: ObjectID
                var name: String
                var slug: String
                var description: String?
                var position: Int = 0
            }

            extension Category: CumulusData.Model {
                static var collection: String {
                    "categories"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", name, slug, description, position
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    id = try c.decode(ObjectID.self, forKey: .id)
                    name = try c.decode(String.self, forKey: .name)
                    slug = try c.decode(String.self, forKey: .slug)
                    description = try c.decodeIfPresent(String.self, forKey: .description)
                    position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(id, forKey: .id)
                    try c.encode(name, forKey: .name)
                    try c.encode(slug, forKey: .slug)
                    try c.encodeIfPresent(description, forKey: .description)
                    try c.encode(position, forKey: .position)
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Category>) -> CumulusData.FieldPath? {
                    if keyPath == \\Category.id {
                        return "_id"
                    }
                    if keyPath == \\Category.name {
                        return "name"
                    }
                    if keyPath == \\Category.slug {
                        return "slug"
                    }
                    if keyPath == \\Category.description {
                        return "description"
                    }
                    if keyPath == \\Category.position {
                        return "position"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Category.name, prefix: "name") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Category.slug, prefix: "slug") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Category.position, prefix: "position") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }

    /// A public struct's conformance is public, so every generated member
    /// must be too.
    @Test func publicStructGetsPublicMembers() {
        expandsTo(
            """
            @Model("tags")
            public struct Tag {
                public var id: ObjectID
            }
            """,
            """
            public struct Tag {
                public var id: ObjectID
            }

            extension Tag: CumulusData.Model {
                public static var collection: String {
                    "tags"
                }

                public enum CodingKeys: String, CodingKey {
                    case id = "_id"
                }

                public init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    id = try c.decode(ObjectID.self, forKey: .id)
                }

                public func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(id, forKey: .id)
                }

                public static func fieldPath(_ keyPath: PartialKeyPath<Tag>) -> CumulusData.FieldPath? {
                    if keyPath == \\Tag.id {
                        return "_id"
                    }
                    return nil
                }
            }
            """)
    }

    @Test func letPropertiesAreStored() {
        expandsTo(
            """
            @Model("keys")
            struct Key {
                let id: ObjectID
                let value: String
            }
            """,
            """
            struct Key {
                let id: ObjectID
                let value: String
            }

            extension Key: CumulusData.Model {
                static var collection: String {
                    "keys"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", value
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    id = try c.decode(ObjectID.self, forKey: .id)
                    value = try c.decode(String.self, forKey: .value)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(id, forKey: .id)
                    try c.encode(value, forKey: .value)
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Key>) -> CumulusData.FieldPath? {
                    if keyPath == \\Key.id {
                        return "_id"
                    }
                    if keyPath == \\Key.value {
                        return "value"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Key.value, prefix: "value") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }

    /// An optional with a default decodes the default when the key is
    /// missing, and — being optional — is neither encoded when `nil` nor
    /// composed through; `Optional<T>` reads like `T?`, arrays are stored
    /// but not composed.
    @Test func optionalWithDefaultDecodesIfPresentThenDefaults() {
        expandsTo(
            """
            @Model("pages")
            struct Page {
                var id: ObjectID
                var subtitle: String? = "Untitled"
                var summary: Optional<String>
                var tagIDs: [ObjectID] = []
            }
            """,
            """
            struct Page {
                var id: ObjectID
                var subtitle: String? = "Untitled"
                var summary: Optional<String>
                var tagIDs: [ObjectID] = []
            }

            extension Page: CumulusData.Model {
                static var collection: String {
                    "pages"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", subtitle, summary, tagIDs
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    id = try c.decode(ObjectID.self, forKey: .id)
                    subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? "Untitled"
                    summary = try c.decodeIfPresent(String.self, forKey: .summary)
                    tagIDs = try c.decodeIfPresent([ObjectID].self, forKey: .tagIDs) ?? []
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(id, forKey: .id)
                    try c.encodeIfPresent(subtitle, forKey: .subtitle)
                    try c.encodeIfPresent(summary, forKey: .summary)
                    try c.encode(tagIDs, forKey: .tagIDs)
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Page>) -> CumulusData.FieldPath? {
                    if keyPath == \\Page.id {
                        return "_id"
                    }
                    if keyPath == \\Page.subtitle {
                        return "subtitle"
                    }
                    if keyPath == \\Page.summary {
                        return "summary"
                    }
                    if keyPath == \\Page.tagIDs {
                        return "tagIDs"
                    }
                    return nil
                }
            }
            """)
    }

    /// Only stored instance properties are fields; observers alone keep a
    /// property stored.
    @Test func computedAndStaticAreSkipped() {
        expandsTo(
            """
            @Model("posts")
            struct Post {
                var id: ObjectID
                var title: String {
                    didSet { print(title) }
                }
                var slug: String { title.lowercased() }
                var upper: String {
                    get { title.uppercased() }
                }
                static var live: Int { 0 }
                static let limit = 10
            }
            """,
            """
            struct Post {
                var id: ObjectID
                var title: String {
                    didSet { print(title) }
                }
                var slug: String { title.lowercased() }
                var upper: String {
                    get { title.uppercased() }
                }
                static var live: Int { 0 }
                static let limit = 10
            }

            extension Post: CumulusData.Model {
                static var collection: String {
                    "posts"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", title
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    id = try c.decode(ObjectID.self, forKey: .id)
                    title = try c.decode(String.self, forKey: .title)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(id, forKey: .id)
                    try c.encode(title, forKey: .title)
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> CumulusData.FieldPath? {
                    if keyPath == \\Post.id {
                        return "_id"
                    }
                    if keyPath == \\Post.title {
                        return "title"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Post.title, prefix: "title") {
                        return path
                    }
                    return nil
                }
            }
            """)
    }
}

/// Every refusal reports at the offending line and emits no extension, so
/// the expansion is the source minus the attribute.
@Suite("@Model diagnostics")
struct ModelMacroDiagnosticTests {
    @Test func refusesAMissingID() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var name: String
            }
            """,
            """
            struct Thing {
                var name: String
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'@Model' struct 'Thing' needs a stored property 'id: ObjectID'", line: 2,
                    column: 8)
            ])
    }

    @Test func refusesAnOptionalID() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id: ObjectID?
            }
            """,
            """
            struct Thing {
                var id: ObjectID?
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'@Model' struct 'Thing' needs a stored property 'id: ObjectID'", line: 2,
                    column: 8)
            ])
    }

    @Test func refusesAClass() {
        expandsTo(
            """
            @Model("things")
            class Thing {
                var id: ObjectID
            }
            """,
            """
            class Thing {
                var id: ObjectID
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "'@Model' can only be applied to a struct", line: 1, column: 1)
            ])
    }

    @Test func refusesANonLiteralCollectionName() {
        expandsTo(
            """
            @Model(name)
            struct Thing {
                var id: ObjectID
            }
            """,
            """
            struct Thing {
                var id: ObjectID
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'@Model' needs its collection name as a string literal", line: 1, column: 1)
            ])
    }

    /// Types are inferred from string, integer, float and Boolean literals
    /// only; every unreadable property is reported, not just the first.
    @Test func refusesAnUnreadableProperty() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id: ObjectID
                var x = Status.draft
                var y = -1
            }
            """,
            """
            struct Thing {
                var id: ObjectID
                var x = Status.draft
                var y = -1
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'x' needs a type annotation or a literal initializer '@Model' can read",
                    line: 4, column: 9),
                DiagnosticSpec(
                    message:
                        "stored property 'y' needs a type annotation or a literal initializer '@Model' can read",
                    line: 5, column: 9),
            ])
    }
}
