import SwiftSyntaxMacrosGenericTestSupport
import Testing

/// `@Model`'s expansion, pinned from the tool's formatted output. The
/// `Category` pin is ADR 0013's listing ("What `@Model` expands to") —
/// same declarations, laid out by `BasicFormat` rather than on one line —
/// and the pin adds the `_cumulusEmbeddedFieldPath` lines, the empty
/// `readonlyFields` and its unavailable instance twin (ADR 0062) on top of
/// the listing, plus the `self.` the generated assignments and `encode` arguments
/// carry so a property named `c` cannot shadow the container. `init(from:)`
/// differs from the listing: local generic `required`/`optional` functions
/// take the type from the assignment target, and a defaulted property keeps
/// its own initial value (`?? self.x`), so no type or default is spelled.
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
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.name = try required(.name)
                    self.slug = try required(.slug)
                    self.description = try optional(.description)
                    self.position = try optional(.position) ?? self.position
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.name, forKey: .name)
                    try c.encode(self.slug, forKey: .slug)
                    try c.encodeIfPresent(self.description, forKey: .description)
                    try c.encode(self.position, forKey: .position)
                }

                static var fieldKeyPaths: [PartialKeyPath<Category>] {
                    var paths: [PartialKeyPath<Category>] = [\\Category.id, \\Category.name, \\Category.slug, \\Category.description, \\Category.position]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Category.name)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Category.slug)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Category.position)
                    return paths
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

                static var fieldDefaults: [CumulusData.FieldDefault<Category>] {
                    var defaults: [CumulusData.FieldDefault<Category>] = []
                    _ = try? Category(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Category.name, prefix: "name")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Category.slug, prefix: "slug")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Category.position, prefix: "position")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Category>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.position, at: \\Category.position, path: "position"))
                    throw CumulusData._CumulusDefaultsRead()
                }

                static var readonlyFields: [PartialKeyPath<Category>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Category>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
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
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                }

                public func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                }

                public static var fieldKeyPaths: [PartialKeyPath<Tag>] {
                    return [\\Tag.id]
                }

                public static func fieldPath(_ keyPath: PartialKeyPath<Tag>) -> CumulusData.FieldPath? {
                    if keyPath == \\Tag.id {
                        return "_id"
                    }
                    return nil
                }

                public static var fieldDefaults: [CumulusData.FieldDefault<Tag>] {
                    return []
                }

                public static var readonlyFields: [PartialKeyPath<Tag>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Tag>]' in the struct body")
                public var readonlyFields: Never {
                    fatalError()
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
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.value = try required(.value)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.value, forKey: .value)
                }

                static var fieldKeyPaths: [PartialKeyPath<Key>] {
                    var paths: [PartialKeyPath<Key>] = [\\Key.id, \\Key.value]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Key.value)
                    return paths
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

                static var fieldDefaults: [CumulusData.FieldDefault<Key>] {
                    var defaults: [CumulusData.FieldDefault<Key>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Key.value, prefix: "value")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Key>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Key>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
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
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.subtitle = try optional(.subtitle) ?? self.subtitle
                    self.summary = try optional(.summary)
                    self.tagIDs = try optional(.tagIDs) ?? self.tagIDs
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encodeIfPresent(self.subtitle, forKey: .subtitle)
                    try c.encodeIfPresent(self.summary, forKey: .summary)
                    try c.encode(self.tagIDs, forKey: .tagIDs)
                }

                static var fieldKeyPaths: [PartialKeyPath<Page>] {
                    return [\\Page.id, \\Page.subtitle, \\Page.summary, \\Page.tagIDs]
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

                static var fieldDefaults: [CumulusData.FieldDefault<Page>] {
                    var defaults: [CumulusData.FieldDefault<Page>] = []
                    _ = try? Page(_cumulusDefaults: &defaults)
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Page>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.subtitle, at: \\Page.subtitle, path: "subtitle"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.tagIDs, at: \\Page.tagIDs, path: "tagIDs"))
                    throw CumulusData._CumulusDefaultsRead()
                }

                static var readonlyFields: [PartialKeyPath<Page>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Page>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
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
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.title = try required(.title)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.title, forKey: .title)
                }

                static var fieldKeyPaths: [PartialKeyPath<Post>] {
                    var paths: [PartialKeyPath<Post>] = [\\Post.id, \\Post.title]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Post.title)
                    return paths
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

                static var fieldDefaults: [CumulusData.FieldDefault<Post>] {
                    var defaults: [CumulusData.FieldDefault<Post>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Post.title, prefix: "title")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Post>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Post>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    /// A struct that already writes `: Model` gets no second conformance (the
    /// compiler passes no `protocols`). Also pins two rules at once: a
    /// defaulted, qualified `id` still decodes with plain `decode` — the
    /// default is for new values, never for a stored document — and `self.`
    /// keeps a property named `c` apart from the generated container.
    @Test func handWrittenConformanceEmitsNoClause() {
        expandsTo(
            """
            @Model("things")
            struct Thing: Model {
                var id: CumulusData.ObjectID = ObjectID()
                var c: String
            }
            """,
            """
            struct Thing: Model {
                var id: CumulusData.ObjectID = ObjectID()
                var c: String
            }

            extension Thing {
                static var collection: String {
                    "things"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", c
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.c = try required(.c)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.c, forKey: .c)
                }

                static var fieldKeyPaths: [PartialKeyPath<Thing>] {
                    var paths: [PartialKeyPath<Thing>] = [\\Thing.id, \\Thing.c]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Thing.c)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Thing>) -> CumulusData.FieldPath? {
                    if keyPath == \\Thing.id {
                        return "_id"
                    }
                    if keyPath == \\Thing.c {
                        return "c"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Thing.c, prefix: "c") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Thing>] {
                    var defaults: [CumulusData.FieldDefault<Thing>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Thing.c, prefix: "c")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Thing>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Thing>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """, compilerAddsConformance: false)
    }

    /// A default is never copied: whether it names a static of the struct
    /// (`d`, `` `default` ``, `f`) or something else (`e`), a missing key
    /// keeps the value the property's own initializer already set.
    @Test func staticMemberDefaultIsNotCopied() {
        expandsTo(
            """
            @Model("settings")
            struct Settings {
            static let d = 3, f = 4
            static var `default`: Int { 9 }
            var id: ObjectID
            var x: Int = d
            var y: Int = `default`
            var z: Int = e
            var w: Int? = f
            }
            """,
            """
            struct Settings {
            static let d = 3, f = 4
            static var `default`: Int { 9 }
            var id: ObjectID
            var x: Int = d
            var y: Int = `default`
            var z: Int = e
            var w: Int? = f
            }

            extension Settings: CumulusData.Model {
                static var collection: String {
                    "settings"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", x, y, z, w
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.x = try optional(.x) ?? self.x
                    self.y = try optional(.y) ?? self.y
                    self.z = try optional(.z) ?? self.z
                    self.w = try optional(.w) ?? self.w
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.x, forKey: .x)
                    try c.encode(self.y, forKey: .y)
                    try c.encode(self.z, forKey: .z)
                    try c.encodeIfPresent(self.w, forKey: .w)
                }

                static var fieldKeyPaths: [PartialKeyPath<Settings>] {
                    var paths: [PartialKeyPath<Settings>] = [\\Settings.id, \\Settings.x, \\Settings.y, \\Settings.z, \\Settings.w]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Settings.x)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Settings.y)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Settings.z)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Settings>) -> CumulusData.FieldPath? {
                    if keyPath == \\Settings.id {
                        return "_id"
                    }
                    if keyPath == \\Settings.x {
                        return "x"
                    }
                    if keyPath == \\Settings.y {
                        return "y"
                    }
                    if keyPath == \\Settings.z {
                        return "z"
                    }
                    if keyPath == \\Settings.w {
                        return "w"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Settings.x, prefix: "x") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Settings.y, prefix: "y") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Settings.z, prefix: "z") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Settings>] {
                    var defaults: [CumulusData.FieldDefault<Settings>] = []
                    _ = try? Settings(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Settings.x, prefix: "x")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Settings.y, prefix: "y")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Settings.z, prefix: "z")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Settings>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.x, at: \\Settings.x, path: "x"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.y, at: \\Settings.y, path: "y"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.z, at: \\Settings.z, path: "z"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.w, at: \\Settings.w, path: "w"))
                    throw CumulusData._CumulusDefaultsRead()
                }

                static var readonlyFields: [PartialKeyPath<Settings>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Settings>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    /// A default naming `c` or `decoder` is not copied into `init(from:)`, so
    /// it cannot resolve to the generated locals and nothing is renamed.
    @Test func defaultNamingAGeneratedLocalIsNotCopied() {
        expandsTo(
            """
            @Model("shadowed")
            struct Shadowed {
            var id: ObjectID
            var x: Int = c
            var y: Int = decoder + 1
            }
            """,
            """
            struct Shadowed {
            var id: ObjectID
            var x: Int = c
            var y: Int = decoder + 1
            }

            extension Shadowed: CumulusData.Model {
                static var collection: String {
                    "shadowed"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", x, y
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.x = try optional(.x) ?? self.x
                    self.y = try optional(.y) ?? self.y
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.x, forKey: .x)
                    try c.encode(self.y, forKey: .y)
                }

                static var fieldKeyPaths: [PartialKeyPath<Shadowed>] {
                    var paths: [PartialKeyPath<Shadowed>] = [\\Shadowed.id, \\Shadowed.x, \\Shadowed.y]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Shadowed.x)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Shadowed.y)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Shadowed>) -> CumulusData.FieldPath? {
                    if keyPath == \\Shadowed.id {
                        return "_id"
                    }
                    if keyPath == \\Shadowed.x {
                        return "x"
                    }
                    if keyPath == \\Shadowed.y {
                        return "y"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Shadowed.x, prefix: "x") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Shadowed.y, prefix: "y") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Shadowed>] {
                    var defaults: [CumulusData.FieldDefault<Shadowed>] = []
                    _ = try? Shadowed(_cumulusDefaults: &defaults)
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Shadowed.x, prefix: "x")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Shadowed.y, prefix: "y")
                    return defaults
                }

                private init(_cumulusDefaults defaults: inout [CumulusData.FieldDefault<Shadowed>]) throws {
                    defaults.append(CumulusData._cumulusFieldDefault(self.x, at: \\Shadowed.x, path: "x"))
                    defaults.append(CumulusData._cumulusFieldDefault(self.y, at: \\Shadowed.y, path: "y"))
                    throw CumulusData._CumulusDefaultsRead()
                }

                static var readonlyFields: [PartialKeyPath<Shadowed>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Shadowed>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    /// #191: a struct nested in another type may name the enclosing type's
    /// members bare. The extension is `Outer.M`, which cannot see `Kind`, so
    /// the expansion must not spell it: `Kind` appears nowhere below the
    /// struct.
    @Test func nestedModelNamesNoTypeOrDefault() {
        expandsTo(
            """
            struct Outer {
                enum Kind: String, Codable {
                    case a
                    case b
                }
                static let o = 3

                @Model("ms")
                struct M {
                    var id: ObjectID = ObjectID()
                    var k: Kind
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
                struct M {
                    var id: ObjectID = ObjectID()
                    var k: Kind
                }
            }

            extension Outer.M: CumulusData.Model {
                static var collection: String {
                    "ms"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", k
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.k = try required(.k)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.k, forKey: .k)
                }

                static var fieldKeyPaths: [PartialKeyPath<Outer.M>] {
                    var paths: [PartialKeyPath<Outer.M>] = [\\Outer.M.id, \\Outer.M.k]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Outer.M.k)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Outer.M>) -> CumulusData.FieldPath? {
                    if keyPath == \\Outer.M.id {
                        return "_id"
                    }
                    if keyPath == \\Outer.M.k {
                        return "k"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Outer.M.k, prefix: "k") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Outer.M>] {
                    var defaults: [CumulusData.FieldDefault<Outer.M>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Outer.M.k, prefix: "k")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Outer.M>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Outer.M>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    // MARK: stampTimestamps (ADR 0026 §8)

    /// Both conventional fields: `createdAt` only when creating, `updatedAt`
    /// on every stamped write.
    @Test func stampsBothTimestamps() {
        expandsTo(
            """
            @Model("posts")
            struct Post {
                var id: ObjectID
                var createdAt: Date
                var updatedAt: Date
            }
            """,
            """
            struct Post {
                var id: ObjectID
                var createdAt: Date
                var updatedAt: Date
            }

            extension Post: CumulusData.Model {
                static var collection: String {
                    "posts"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", createdAt, updatedAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.createdAt = try required(.createdAt)
                    self.updatedAt = try required(.updatedAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.createdAt, forKey: .createdAt)
                    try c.encode(self.updatedAt, forKey: .updatedAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Post>] {
                    var paths: [PartialKeyPath<Post>] = [\\Post.id, \\Post.createdAt, \\Post.updatedAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Post.createdAt)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Post.updatedAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> CumulusData.FieldPath? {
                    if keyPath == \\Post.id {
                        return "_id"
                    }
                    if keyPath == \\Post.createdAt {
                        return "createdAt"
                    }
                    if keyPath == \\Post.updatedAt {
                        return "updatedAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Post.createdAt, prefix: "createdAt") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Post.updatedAt, prefix: "updatedAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Post>] {
                    var defaults: [CumulusData.FieldDefault<Post>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Post.createdAt, prefix: "createdAt")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Post.updatedAt, prefix: "updatedAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Post>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Post>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }

                mutating func stampTimestamps(at now: Date, creating: Bool) {
                    func stamp(_ property: inout Date) {
                        property = now
                    }
                    func stamp(_ property: inout some Any) {
                    }
                    if creating {
                        stamp(&self.createdAt)
                    }
                    stamp(&self.updatedAt)
                }
            }
            """)
    }

    @Test func stampsCreatedAtAlone() {
        expandsTo(
            """
            @Model("notes")
            struct Note {
                var id: ObjectID
                var createdAt: Date
            }
            """,
            """
            struct Note {
                var id: ObjectID
                var createdAt: Date
            }

            extension Note: CumulusData.Model {
                static var collection: String {
                    "notes"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", createdAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.createdAt = try required(.createdAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.createdAt, forKey: .createdAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Note>] {
                    var paths: [PartialKeyPath<Note>] = [\\Note.id, \\Note.createdAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Note.createdAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Note>) -> CumulusData.FieldPath? {
                    if keyPath == \\Note.id {
                        return "_id"
                    }
                    if keyPath == \\Note.createdAt {
                        return "createdAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Note.createdAt, prefix: "createdAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Note>] {
                    var defaults: [CumulusData.FieldDefault<Note>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Note.createdAt, prefix: "createdAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Note>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Note>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }

                mutating func stampTimestamps(at now: Date, creating: Bool) {
                    func stamp(_ property: inout Date) {
                        property = now
                    }
                    func stamp(_ property: inout some Any) {
                    }
                    if creating {
                        stamp(&self.createdAt)
                    }
                }
            }
            """)
    }

    @Test func stampsUpdatedAtAlone() {
        expandsTo(
            """
            @Model("notes")
            struct Note {
                var id: ObjectID
                var updatedAt: Date
            }
            """,
            """
            struct Note {
                var id: ObjectID
                var updatedAt: Date
            }

            extension Note: CumulusData.Model {
                static var collection: String {
                    "notes"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", updatedAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.updatedAt = try required(.updatedAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.updatedAt, forKey: .updatedAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Note>] {
                    var paths: [PartialKeyPath<Note>] = [\\Note.id, \\Note.updatedAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Note.updatedAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Note>) -> CumulusData.FieldPath? {
                    if keyPath == \\Note.id {
                        return "_id"
                    }
                    if keyPath == \\Note.updatedAt {
                        return "updatedAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Note.updatedAt, prefix: "updatedAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Note>] {
                    var defaults: [CumulusData.FieldDefault<Note>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Note.updatedAt, prefix: "updatedAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Note>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Note>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }

                mutating func stampTimestamps(at now: Date, creating: Bool) {
                    func stamp(_ property: inout Date) {
                        property = now
                    }
                    func stamp(_ property: inout some Any) {
                    }
                    stamp(&self.updatedAt)
                }
            }
            """)
    }

    /// A public struct's stamper is public, like every other member; the
    /// parameter's type is spelled as the property's is.
    @Test func publicStructWithQualifiedDateGetsPublicStamper() {
        expandsTo(
            """
            @Model("posts")
            public struct Post {
                public var id: ObjectID
                public var updatedAt: Foundation.Date
            }
            """,
            """
            public struct Post {
                public var id: ObjectID
                public var updatedAt: Foundation.Date
            }

            extension Post: CumulusData.Model {
                public static var collection: String {
                    "posts"
                }

                public enum CodingKeys: String, CodingKey {
                    case id = "_id", updatedAt
                }

                public init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.updatedAt = try required(.updatedAt)
                }

                public func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.updatedAt, forKey: .updatedAt)
                }

                public static var fieldKeyPaths: [PartialKeyPath<Post>] {
                    var paths: [PartialKeyPath<Post>] = [\\Post.id, \\Post.updatedAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Post.updatedAt)
                    return paths
                }

                public static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> CumulusData.FieldPath? {
                    if keyPath == \\Post.id {
                        return "_id"
                    }
                    if keyPath == \\Post.updatedAt {
                        return "updatedAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Post.updatedAt, prefix: "updatedAt") {
                        return path
                    }
                    return nil
                }

                public static var fieldDefaults: [CumulusData.FieldDefault<Post>] {
                    var defaults: [CumulusData.FieldDefault<Post>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Post.updatedAt, prefix: "updatedAt")
                    return defaults
                }

                public static var readonlyFields: [PartialKeyPath<Post>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Post>]' in the struct body")
                public var readonlyFields: Never {
                    fatalError()
                }

                public mutating func stampTimestamps(at now: Foundation.Date, creating: Bool) {
                    func stamp(_ property: inout Foundation.Date) {
                        property = now
                    }
                    func stamp(_ property: inout some Any) {
                    }
                    stamp(&self.updatedAt)
                }
            }
            """)
    }

    /// `Date?`, a `let`, and a non-`Date` type are not stamped, and with
    /// nothing to stamp no method is emitted (the protocol's no-op default
    /// stands).
    @Test func unstampableTimestampsEmitNoStamper() {
        expandsTo(
            """
            @Model("notes")
            struct Note {
                var id: ObjectID
                var createdAt: Date?
                let updatedAt: Date
            }
            """,
            """
            struct Note {
                var id: ObjectID
                var createdAt: Date?
                let updatedAt: Date
            }

            extension Note: CumulusData.Model {
                static var collection: String {
                    "notes"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", createdAt, updatedAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    func optional<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_? {
                        try c.decodeIfPresent(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.createdAt = try optional(.createdAt)
                    self.updatedAt = try required(.updatedAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encodeIfPresent(self.createdAt, forKey: .createdAt)
                    try c.encode(self.updatedAt, forKey: .updatedAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Note>] {
                    var paths: [PartialKeyPath<Note>] = [\\Note.id, \\Note.createdAt, \\Note.updatedAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Note.updatedAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Note>) -> CumulusData.FieldPath? {
                    if keyPath == \\Note.id {
                        return "_id"
                    }
                    if keyPath == \\Note.createdAt {
                        return "createdAt"
                    }
                    if keyPath == \\Note.updatedAt {
                        return "updatedAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Note.updatedAt, prefix: "updatedAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Note>] {
                    var defaults: [CumulusData.FieldDefault<Note>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Note.updatedAt, prefix: "updatedAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Note>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Note>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    @Test func nonDateTimestampEmitsNoStamper() {
        expandsTo(
            """
            @Model("notes")
            struct Note {
                var id: ObjectID
                var createdAt: String
            }
            """,
            """
            struct Note {
                var id: ObjectID
                var createdAt: String
            }

            extension Note: CumulusData.Model {
                static var collection: String {
                    "notes"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", createdAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.createdAt = try required(.createdAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.createdAt, forKey: .createdAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Note>] {
                    var paths: [PartialKeyPath<Note>] = [\\Note.id, \\Note.createdAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Note.createdAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Note>) -> CumulusData.FieldPath? {
                    if keyPath == \\Note.id {
                        return "_id"
                    }
                    if keyPath == \\Note.createdAt {
                        return "createdAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Note.createdAt, prefix: "createdAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Note>] {
                    var defaults: [CumulusData.FieldDefault<Note>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Note.createdAt, prefix: "createdAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Note>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Note>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    /// #191 review: when the enclosing type declares its own `Date`, the
    /// nested struct's `createdAt: Date` is that type, not Foundation's. The
    /// stamper spells `Date` in an extension, where it means Foundation's, so
    /// it assigns through two local `stamp` overloads: the `inout Date` one
    /// for a Foundation `Date`, the no-op `inout some Any` one for anything
    /// else, which is left unstamped (ADR 0026 §8).
    @Test func enclosingTypeDateGoesThroughTheStampOverloads() {
        expandsTo(
            """
            struct Outer {
                struct Date: Codable, Sendable, Equatable {
                    var raw: String
                }

                @Model("nested_dates")
                struct M {
                    var id: ObjectID
                    var createdAt: Date
                    var updatedAt: Foundation.Date
                }
            }
            """,
            """
            struct Outer {
                struct Date: Codable, Sendable, Equatable {
                    var raw: String
                }
                struct M {
                    var id: ObjectID
                    var createdAt: Date
                    var updatedAt: Foundation.Date
                }
            }

            extension Outer.M: CumulusData.Model {
                static var collection: String {
                    "nested_dates"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id", createdAt, updatedAt
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                    self.createdAt = try required(.createdAt)
                    self.updatedAt = try required(.updatedAt)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                    try c.encode(self.createdAt, forKey: .createdAt)
                    try c.encode(self.updatedAt, forKey: .updatedAt)
                }

                static var fieldKeyPaths: [PartialKeyPath<Outer.M>] {
                    var paths: [PartialKeyPath<Outer.M>] = [\\Outer.M.id, \\Outer.M.createdAt, \\Outer.M.updatedAt]
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Outer.M.createdAt)
                    paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\Outer.M.updatedAt)
                    return paths
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Outer.M>) -> CumulusData.FieldPath? {
                    if keyPath == \\Outer.M.id {
                        return "_id"
                    }
                    if keyPath == \\Outer.M.createdAt {
                        return "createdAt"
                    }
                    if keyPath == \\Outer.M.updatedAt {
                        return "updatedAt"
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Outer.M.createdAt, prefix: "createdAt") {
                        return path
                    }
                    if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \\Outer.M.updatedAt, prefix: "updatedAt") {
                        return path
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Outer.M>] {
                    var defaults: [CumulusData.FieldDefault<Outer.M>] = []
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Outer.M.createdAt, prefix: "createdAt")
                    defaults += CumulusData._cumulusEmbeddedDefaults(through: \\Outer.M.updatedAt, prefix: "updatedAt")
                    return defaults
                }

                static var readonlyFields: [PartialKeyPath<Outer.M>] {
                    []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Outer.M>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }

                mutating func stampTimestamps(at now: Date, creating: Bool) {
                    func stamp(_ property: inout Date) {
                        property = now
                    }
                    func stamp(_ property: inout some Any) {
                    }
                    if creating {
                        stamp(&self.createdAt)
                    }
                    stamp(&self.updatedAt)
                }
            }
            """)
    }

    // MARK: readonlyFields (ADR 0062)

    /// A `readonlyFields` the struct body declares with the requirement's
    /// type is left alone: the extension emits no static member of its own,
    /// only the unavailable instance twin that makes an instance
    /// `readonlyFields` in an extension a redeclaration error.
    @Test(arguments: [
        "static var readonlyFields: [PartialKeyPath<Post>] {\n        []\n    }",
        "static var readonlyFields: [PartialKeyPath<Self>] {\n        []\n    }",
        "static var readonlyFields: Array<PartialKeyPath<Post>> {\n        []\n    }",
        "static var readonlyFields: Swift.Array<Swift.PartialKeyPath<Post>> {\n        []\n    }",
        "static let readonlyFields: [PartialKeyPath<Post>] = []",
    ])
    func declaredReadonlyFieldsEmitsOnlyTheTwin(_ declaration: String) {
        expandsTo(
            """
            @Model("posts")
            struct Post {
                var id: ObjectID

                \(declaration)
            }
            """,
            """
            struct Post {
                var id: ObjectID

                \(declaration)
            }

            extension Post: CumulusData.Model {
                static var collection: String {
                    "posts"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id"
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                }

                static var fieldKeyPaths: [PartialKeyPath<Post>] {
                    return [\\Post.id]
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> CumulusData.FieldPath? {
                    if keyPath == \\Post.id {
                        return "_id"
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Post>] {
                    return []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Post>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
                }
            }
            """)
    }

    /// A nested struct may name itself by its qualified name.
    @Test func nestedModelDeclaresReadonlyFieldsByItsQualifiedName() {
        expandsTo(
            """
            struct Outer {
                @Model("ms")
                struct M {
                    var id: ObjectID

                    static var readonlyFields: [PartialKeyPath<Outer.M>] {
                        []
                    }
                }
            }
            """,
            """
            struct Outer {
                struct M {
                    var id: ObjectID

                    static var readonlyFields: [PartialKeyPath<Outer.M>] {
                        []
                    }
                }
            }

            extension Outer.M: CumulusData.Model {
                static var collection: String {
                    "ms"
                }

                enum CodingKeys: String, CodingKey {
                    case id = "_id"
                }

                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    func required<__macro_local_1TfMu_: Decodable>(_ key: CodingKeys) throws -> __macro_local_1TfMu_ {
                        try c.decode(__macro_local_1TfMu_.self, forKey: key)
                    }
                    self.id = try required(.id)
                }

                func encode(to encoder: any Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(self.id, forKey: .id)
                }

                static var fieldKeyPaths: [PartialKeyPath<Outer.M>] {
                    return [\\Outer.M.id]
                }

                static func fieldPath(_ keyPath: PartialKeyPath<Outer.M>) -> CumulusData.FieldPath? {
                    if keyPath == \\Outer.M.id {
                        return "_id"
                    }
                    return nil
                }

                static var fieldDefaults: [CumulusData.FieldDefault<Outer.M>] {
                    return []
                }

                @available(*, unavailable, message: "declare 'static var readonlyFields: [PartialKeyPath<Outer.M>]' in the struct body")
                var readonlyFields: Never {
                    fatalError()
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

    @Test func refusesMultipleBindings() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id: ObjectID
                private var a, b: Int
                var p = 1, q = 2
            }
            """,
            """
            struct Thing {
                var id: ObjectID
                private var a, b: Int
                var p = 1, q = 2
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "'@Model' reads one stored property per declaration; declare 'a', 'b' separately",
                    line: 4, column: 17),
                DiagnosticSpec(
                    message:
                        "'@Model' reads one stored property per declaration; declare 'p', 'q' separately",
                    line: 5, column: 9),
            ])
    }

    /// A `let` with an initializer cannot be decoded into; `y` is also
    /// unreadable, and both must be fixed.
    @Test func refusesALetWithADefault() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id: ObjectID
                let x: Int = 5
                let y = Status.draft
            }
            """,
            """
            struct Thing {
                var id: ObjectID
                let x: Int = 5
                let y = Status.draft
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'x' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'",
                    line: 4, column: 9),
                DiagnosticSpec(
                    message:
                        "stored property 'y' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'",
                    line: 5, column: 9),
                DiagnosticSpec(
                    message:
                        "stored property 'y' needs a type annotation or a literal initializer '@Model' can read",
                    line: 5, column: 9),
            ])
    }

    @Test func multiBindingIDIsNotAlsoReportedMissing() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id, other: ObjectID
            }
            """,
            """
            struct Thing {
                var id, other: ObjectID
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "'@Model' reads one stored property per declaration; declare 'id', 'other' separately",
                    line: 3, column: 9)
            ])
    }

    @Test func unreadableIDIsNotAlsoReportedMissing() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id = ObjectID()
            }
            """,
            """
            struct Thing {
                var id = ObjectID()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'id' needs a type annotation or a literal initializer '@Model' can read",
                    line: 3, column: 9)
            ])
    }

    @Test func letIDWithADefaultIsReportedOnce() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                let id: ObjectID = ObjectID()
            }
            """,
            """
            struct Thing {
                let id: ObjectID = ObjectID()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property 'id' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'",
                    line: 3, column: 9)
            ])
    }

    @Test func backtickedLetIDWithADefaultIsReportedOnce() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                let `id`: ObjectID = ObjectID()
            }
            """,
            """
            struct Thing {
                let `id`: ObjectID = ObjectID()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property '`id`' is a 'let' with a default value, which '@Model' cannot decode; declare it with 'var'",
                    line: 3, column: 9)
            ])
    }

    @Test func backtickedMultiBindingIDIsNotAlsoReportedMissing() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var `id`, other: ObjectID
            }
            """,
            """
            struct Thing {
                var `id`, other: ObjectID
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "'@Model' reads one stored property per declaration; declare '`id`', 'other' separately",
                    line: 3, column: 9)
            ])
    }

    @Test func backtickedUnreadableIDIsNotAlsoReportedMissing() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var `id` = ObjectID()
            }
            """,
            """
            struct Thing {
                var `id` = ObjectID()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "stored property '`id`' needs a type annotation or a literal initializer '@Model' can read",
                    line: 3, column: 9)
            ])
    }

    /// Accepting a default did not widen the accepted types.
    @Test func refusesTheDriverSpellingOfTheIDType() {
        expandsTo(
            """
            @Model("things")
            struct Thing {
                var id: ObjectId = ObjectId()
            }
            """,
            """
            struct Thing {
                var id: ObjectId = ObjectId()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'@Model' struct 'Thing' needs a stored property 'id: ObjectID'", line: 2,
                    column: 8)
            ])
    }

    // MARK: readonlyFields (ADR 0062)

    /// Each spelling that would miss the `Model` requirement, or that the
    /// macro cannot prove meets it, is refused at its name.
    @Test(arguments: [
        ("static let readonlyFields = [\\Post.at]", 16),
        ("static var readonlyFields: [KeyPath<Post, Date?>] {\n        [\\.at]\n    }", 16),
        ("static var readonlyFields: [WritableKeyPath<Post, Date?>] {\n        [\\.at]\n    }", 16),
        ("static var readonlyFields: [PartialKeyPath<Other>] {\n        []\n    }", 16),
        ("var readonlyFields: [PartialKeyPath<Post>] {\n        [\\.at]\n    }", 9),
        ("static func readonlyFields() -> [PartialKeyPath<Post>] {\n        [\\.at]\n    }", 17),
        ("static var readonlyFields: Paths {\n        [\\.at]\n    }", 16),
    ])
    func refusesAReadonlyFieldsSpelling(_ declaration: String, column: Int) {
        expandsTo(
            """
            @Model("posts")
            struct Post {
                var id: ObjectID
                var at: Date?
                \(declaration)
            }
            """,
            """
            struct Post {
                var id: ObjectID
                var at: Date?
                \(declaration)
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "'readonlyFields' must be declared as 'static var readonlyFields: [PartialKeyPath<Post>]'; '@Model' cannot check any other spelling against the 'Model' requirement",
                    line: 5, column: column)
            ])
    }
}
