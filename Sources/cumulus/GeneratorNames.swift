/// Every name a generator derives from a model or controller name and an
/// optional namespace (ADR 0033 decision 6): from `Post` and `admin`, the
/// collection `posts`, `Admin.PostsController`, `Routes.adminPosts` in
/// `admin_posts_routes.swift`, the pages `AdminPostsIndex` …, the
/// components `AdminPostItem` and `AdminPostFields`, the form ids and the
/// test suites.
///
/// Rails analogue: `Rails::Generators::NamedBase` (`plural_name`,
/// `class_path`, `controller_class_name`, …). The divergences: the plural
/// is English's regular rules only, with no inflection table; and only a
/// single-segment namespace is accepted; and a name the generated code
/// cannot carry is refused (ADR 0034 decision 4).
///
/// The CLI links neither CumulusCore nor CumulusTemplates, so the plural,
/// underscore and humanize rules here are copies of `Inflector.pluralize`,
/// `String.underscored` and `ValidationErrors.humanized`.
/// `GeneratorNamesTests` checks the plural and underscore copies against the
/// framework; the humanize copy is pinned only by string literals there and
/// by the nested build's 422 test, which reads the framework's message.
struct GeneratorNames: Equatable {
    /// The singular type, `Post`; for a controller with no model, the
    /// controller's own name, `Reports`.
    let singular: String
    /// The plural type, `Posts`, which names the controller and the views.
    let plural: String
    /// The namespace's type name, `Admin`, or `nil`.
    let namespace: String?

    /// The names for a model `name` (`Post`, `post`, `blog_post`), under
    /// `namespace` (`admin`) when given.
    /// Refuses a name whose variable form, singular (`post`) or plural
    /// (`posts`, which the index page binds), is a Swift keyword or one of
    /// `reservedVariables`, and a name in `reservedTypes` or equal to the
    /// namespace's type. A name that looks plural is refused too, with the
    /// singular suggested, unless `forcePlural` says it is meant.
    static func model(
        _ name: String, namespace: String? = nil, forcePlural: Bool = false
    ) throws(GeneratorNameError) -> GeneratorNames {
        let singular = try typeName(name)
        var space: String?
        if let namespace { space = try namespaceName(namespace) }
        let plural = pluralize(singular)
        for variable in [lowerFirst(singular), lowerFirst(plural)] {
            if FieldSpec.keywords.contains(variable) { throw .keyword(name: singular, variable: variable) }
            if reservedVariables.contains(variable) {
                throw .reservedVariable(name: singular, variable: variable)
            }
        }
        try checkType(singular, namespace: space)
        if !forcePlural, let suggestion = singularSuggestion(for: singular) {
            throw .pluralModel(name: singular, suggestion: suggestion)
        }
        return GeneratorNames(singular: singular, plural: plural, namespace: space)
    }

    /// The names for a controller `name`, which is already plural and may
    /// carry one namespace: `Admin::Posts`, `admin/posts`, `Reports`.
    static func controller(_ name: String) throws(GeneratorNameError) -> GeneratorNames {
        let separator = name.contains("::") ? "::" : "/"
        let parts = name.components(separatedBy: separator)
        guard parts.count <= 2 else { throw .nestedNamespace(name) }
        let plural = try typeName(parts[parts.count - 1])
        let space = parts.count == 2 ? try namespaceName(parts[0]) : nil
        try checkType(plural, namespace: space)
        return GeneratorNames(singular: plural, plural: plural, namespace: space)
    }

    /// The locals the generated controller and the compiled pages already
    /// bind, which a model's variable (`post`) cannot also be: the
    /// controller's `req`, `id` and `failed`; the pages' `errors`, `notice`
    /// and the template compiler's `context`, `buffer`, `children` and
    /// `layout`.
    static let reservedVariables: Set<String> = [
        "req", "id", "failed", "errors", "notice", "context", "buffer", "children", "layout",
    ]

    /// The types the generated code spells unqualified, which a model or
    /// controller of the same name would shadow inside the app module, or
    /// make ambiguous in the generated tests: what the emitters write in app
    /// code (`@Model`, `Request`, `Routes`, `Draft`, …), what the compiled
    /// templates write (`Template`, `HTMLBuffer`, …), what the printed
    /// routes line writes (`Group`, `StartFormToken`), and the framework
    /// types the generated tests write (`TestBrowser`, `HTTPStatus`, …);
    /// and what the files `cumulus new` and `g auth` write in `app/` spell
    /// (`Response`, `Environment`, `Abort`, …), since a model shadows a
    /// type for every file in the app module. The templates' own types
    /// (`Note`, `User`, `Session`, …) are not listed: a model of the same
    /// name meets the existing file. `GeneratorNamesTests` checks the
    /// emitters' app files (`everyEmittedTypeIsReserved`) and the two
    /// templates' `app/` trees (`everyTemplateTypeIsReserved`) against it.
    static let reservedTypes: Set<String> = [
        // The model, Draft and the controller.
        "Model", "Equatable", "Decodable", "Sendable", "ObjectID", "Date", "String", "Int", "Double", "Bool",
        "Index", "ValidationRule", "Draft", "Controller", "Request", "AsyncResponseEncodable", "FormOutcome",
        "ValidationFailed",
        // The routes file and the printed routes line.
        "Routes", "Resources", "Namespace", "Get", "Group", "StartFormToken", "RateLimit",
        // The pages, the components and the compiled templates.
        "Layouts", "Layout", "FormErrors", "Template", "HTMLBuffer", "RenderContext", "Slot",
        // The app and the generated tests.
        "App", "Application", "Database", "TestBrowser", "RenderedForm", "HTTPStatus", "HTTPHeaders",
        "HTTPMethod", "ByteBuffer", "CharacterSet", "Type",
        // What `cumulus new` and `g auth` write.
        "Response", "Environment", "Root", "FileMiddleware", "RouteDefinition", "RouteContent", "Importmap",
        "LoggingSystem", "Embedded", "Resource", "Abort", "BeforeFilter", "SecureToken", "WriteContext",
        "AsyncPasswordHasher", "Regex", "Substring", "ClosedRange", "TimeInterval", "Unicode", "BaseURL",
        "Error",
        // The same, in places the test's regex does not look: `= RequestLocal<…>()`,
        // `inout ValidationErrors<…>`, `: String, Codable, Sendable` and
        // `: Error, CustomStringConvertible`.
        "RequestLocal", "ValidationErrors", "Codable", "CustomStringConvertible",
        // What `g job` and `g mailer` write.
        "Job", "JobContext", "Mail", "EmailAddress",
        // What `g migration` writes.
        "Migration",
    ]

    /// Refuses `type` when it is reserved or is the namespace's own type.
    private static func checkType(_ type: String, namespace: String?) throws(GeneratorNameError) {
        if reservedTypes.contains(type) || type == namespace { throw .reservedType(type) }
    }

    // MARK: Snake-case names

    /// `post`, `stock_item`.
    var singularSnake: String { Self.underscore(singular) }
    /// `posts`, `stock_items`: the collection, and `Resources`' path segment.
    var pluralSnake: String { Self.underscore(plural) }
    /// `admin`, or `nil`.
    var namespaceSnake: String? { namespace.map(Self.underscore) }
    /// `admin`, `super admin`: the namespace inside a sentence, or `nil`.
    var namespaceWords: String? { namespace.map { Self.humanize($0).lowercased() } }
    /// The collection name `@Model` takes.
    var collection: String { pluralSnake }

    // MARK: Controller and routes

    /// `PostsController`.
    var controllerType: String { plural + "Controller" }
    /// `Admin.PostsController`.
    var qualifiedController: String { namespace.map { "\($0).\(controllerType)" } ?? controllerType }
    /// `app/controllers/admin`, or `app/controllers`.
    var controllerDirectory: String {
        "app/controllers" + (namespaceSnake.map { "/\($0)" } ?? "")
    }
    /// `app/controllers/admin/AdminPostsController.swift`, or
    /// `app/controllers/PostsController.swift`: a namespaced controller's
    /// file carries the namespace, since Swift refuses two files with one
    /// basename in a module (ADR 0034 decision 1).
    var controllerPath: String { "\(controllerDirectory)/\(namespace ?? "")\(controllerType).swift" }
    /// `app/controllers/admin/Admin.swift`, the namespace enum, or `nil`.
    var namespaceEnumPath: String? { namespace.map { "\(controllerDirectory)/\($0).swift" } }
    /// `adminPosts`, `posts`.
    var routeStatic: String {
        guard let namespace else { return Self.lowerFirst(plural) }
        return Self.lowerFirst(namespace) + plural
    }
    /// `adminPostsAbout`, the `Get` route for a non-REST controller action.
    func routeStatic(action: String) -> String {
        routeStatic + Self.upperFirst(action)
    }
    /// `app/config/admin_posts_routes.swift`.
    var routesPath: String {
        "app/config/" + (namespaceSnake.map { "\($0)_" } ?? "") + pluralSnake + "_routes.swift"
    }
    /// `admin/posts`, the URL path without its leading `/`.
    var urlPath: String { (namespaceSnake.map { "\($0)/" } ?? "") + pluralSnake }

    // MARK: Views

    /// `admin/posts`, relative to the views root.
    var viewDirectory: String { urlPath }
    /// `admin/posts/index.html`, relative to the views root.
    func pageViewPath(_ action: String) -> String { "\(viewDirectory)/\(action).html" }
    /// `app/views/admin/posts/index.html`.
    func pagePath(_ action: String) -> String { "app/views/" + pageViewPath(action) }
    /// `AdminPostsIndex`.
    func pageType(_ action: String) -> String {
        (namespace ?? "") + plural + Self.upperFirst(action)
    }
    /// `components/admin/post_item.html`, relative to the views root.
    var itemComponentViewPath: String { componentViewPath("item") }
    /// `AdminPostItem`: one record's fields (Rails' `_post.html.erb`).
    var itemComponentType: String { (namespace ?? "") + singular + "Item" }
    /// `components/admin/post_fields.html`, relative to the views root.
    var fieldsComponentViewPath: String { componentViewPath("fields") }
    /// `AdminPostFields`: the form fields new and edit share.
    var fieldsComponentType: String { (namespace ?? "") + singular + "Fields" }

    private func componentViewPath(_ suffix: String) -> String {
        "components/" + (namespaceSnake.map { "\($0)/" } ?? "") + "\(singularSnake)_\(suffix).html"
    }

    /// `post_form`, the new and edit forms' id.
    var formID: String { "\(singularSnake)_form" }
    /// `delete_post_form`, the show page's delete form id.
    var deleteFormID: String { "delete_\(singularSnake)_form" }

    // MARK: Models and tests

    /// `app/models/Post.swift`.
    var modelPath: String { "app/models/\(singular).swift" }
    /// `app/models/Post+Draft.swift`.
    var draftPath: String { "app/models/\(singular)+Draft.swift" }
    /// `post`, the local a controller or template names one record.
    var singularVariable: String { Self.lowerFirst(singular) }
    /// `AdminPostsTests`.
    var testsType: String { (namespace ?? "") + plural + "Tests" }
    /// `AdminPostsFormTests`.
    var formTestsType: String { (namespace ?? "") + plural + "FormTests" }
    /// `AdminPostsControllerTests`.
    var controllerTestsType: String { (namespace ?? "") + plural + "ControllerTests" }
    /// `Tests/AppTests/<type>.swift`.
    func testPath(_ type: String) -> String { "Tests/AppTests/\(type).swift" }

    // MARK: Words

    /// `Post`, `Stock item`: the start of a notice.
    var humanSingular: String { Self.humanize(singular) }
    /// `post`, `stock item`: inside a sentence.
    var lowerSingular: String { humanSingular.lowercased() }
    /// `Posts`, `Stock items`: a page title.
    var humanPlural: String { Self.humanize(plural) }
    /// `posts`, `stock items`: inside a sentence.
    var lowerPlural: String { humanPlural.lowercased() }

    // MARK: Rules

    /// Turns `post`, `blog_post` or `BlogPost` into `Post` / `BlogPost`;
    /// refuses anything that is not an ASCII identifier starting with a
    /// letter.
    static func typeName(_ name: String) throws(GeneratorNameError) -> String {
        guard let first = name.first, first.isASCII, first.isLetter, name.allSatisfy(isIdentifierCharacter)
        else { throw .invalidName(name) }
        return name.split(separator: "_").map { upperFirst(String($0)) }.joined()
    }

    /// The type for a migration `name`: `AddSlugs`, from itself or from
    /// `add_slugs`. A type the generated code spells is refused.
    static func migrationType(_ name: String) throws(GeneratorNameError) -> String {
        let type = try typeName(name)
        try checkType(type, namespace: nil)
        return type
    }

    /// The type for a job or mailer `name` with `suffix` (`Job`, `Mailer`):
    /// `SendNewsletter`, `send_newsletter`, `SendNewsletterJob` and
    /// `send_newsletter_job` all give `SendNewsletterJob`. The match is on
    /// the type-cased name, so `subscribermailer` gives
    /// `SubscribermailerMailer`. A name that is only the suffix is refused.
    static func suffixedType(_ name: String, suffix: String) throws(GeneratorNameError) -> String {
        let type = try typeName(name)
        if type == suffix { throw .suffixOnly(name: name, suffix: suffix) }
        return type.hasSuffix(suffix) ? type : type + suffix
    }

    /// A single-segment namespace (`admin`, `Admin`) as its type name.
    static func namespaceName(_ name: String) throws(GeneratorNameError) -> String {
        guard !name.contains("/"), !name.contains("::"), !name.contains(".") else {
            throw .nestedNamespace(name)
        }
        do {
            return try typeName(name)
        } catch {
            throw .invalidNamespace(name)
        }
    }

    /// `[A-Za-z0-9_]`.
    static func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }

    /// English's regular plural: `s`; `y` after a consonant → `ies`; `s`,
    /// `x`, `z`, `ch`, `sh` → `es`. A copy of CumulusCore's
    /// `Inflector.pluralize`.
    static func pluralize(_ word: String) -> String {
        if word.hasSuffix("y"), let previous = word.dropLast().last, !"aeiou".contains(previous) {
            return String(word.dropLast()) + "ies"
        }
        for suffix in ["s", "x", "z", "ch", "sh"] where word.hasSuffix(suffix) {
            return word + "es"
        }
        return word + "s"
    }

    /// The singular of a type name that looks plural (`BlogPosts` →
    /// `BlogPost`), or `nil` when it looks singular (`Status`, `Address`,
    /// `DNS`). A guess from the last word's ending, good enough to refuse
    /// with and never used as a name: English has no rule that is always
    /// right, and a wrong silent answer would name every file.
    static func singularSuggestion(for type: String) -> String? {
        let start = type.lastIndex(where: \.isUppercase) ?? type.startIndex
        let word = String(type[start...])
        guard let singular = singularWord(word.lowercased()) else { return nil }
        return String(type[..<start]) + upperFirst(singular)
    }

    /// The singular of one lowercase word, or `nil`.
    private static func singularWord(_ word: String) -> String? {
        if let singular = irregularSingulars[word] { return singular }
        guard word.count > 3, word.hasSuffix("s"), !singularWordsInS.contains(word),
            !["ss", "us", "is"].contains(where: word.hasSuffix)
        else { return nil }
        if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        for ending in ["ches", "shes", "sses", "xes", "zzes", "tuses", "ruses", "nuses", "puses"]
        where word.hasSuffix(ending) {
            return String(word.dropLast(2))
        }
        return String(word.dropLast())
    }

    /// Plurals the endings would get wrong.
    private static let irregularSingulars = [
        "movies": "movie", "cookies": "cookie", "caches": "cache", "quizzes": "quiz", "buses": "bus",
        "people": "person", "children": "child",
    ]

    /// Singular words that end like a plural.
    private static let singularWordsInS: Set<String> = [
        "alias", "atlas", "bias", "canvas", "chaos", "lens", "news", "series", "species",
    ]

    /// `StockItems` → `stock_items`; every capital starts a word. A copy of
    /// CumulusCore's `String.underscored`, which names `Resources`' path
    /// segment.
    static func underscore(_ word: String) -> String {
        var output = ""
        for character in word {
            if character.isASCII, character.isUppercase {
                if !output.isEmpty { output.append("_") }
                output.append(contentsOf: character.lowercased())
            } else {
                output.append(character)
            }
        }
        return output
    }

    /// `publishedAt` → `Published at`, `HTMLBody` → `Html body`. A copy of
    /// CumulusData's `ValidationErrors.humanized`, so a label matches the
    /// error message the framework writes for the field.
    static func humanize(_ name: String) -> String {
        let characters = Array(name)
        var words: [String] = []
        var word = ""
        for (index, character) in characters.enumerated() {
            let previous = index > 0 ? characters[index - 1] : nil
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let startsWord =
                character.isUppercase
                && (previous?.isLowercase == true || previous?.isNumber == true
                    || (previous?.isUppercase == true && next?.isLowercase == true))
            if character == "_" || startsWord {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            if character != "_" { word += character.lowercased() }
        }
        if !word.isEmpty { words.append(word) }
        let text = words.joined(separator: " ")
        return upperFirst(text)
    }

    /// `AdminPosts` → `adminPosts`.
    static func lowerFirst(_ name: String) -> String {
        String(name.prefix(1)).lowercased() + String(name.dropFirst())
    }

    /// `about` → `About`. Both halves are `String`s: Swift 6.2.4 refuses
    /// some `String + Substring` chains that later compilers accept.
    static func upperFirst(_ name: String) -> String {
        String(name.prefix(1)).uppercased() + String(name.dropFirst())
    }
}

/// Why a model, controller or namespace name was refused; reported as a
/// usage error.
enum GeneratorNameError: Error, Equatable, CustomStringConvertible {
    /// Not an ASCII identifier starting with a letter.
    case invalidName(String)
    /// A namespace that is not a single identifier.
    case invalidNamespace(String)
    /// `admin/blog`, `Admin::Blog::Posts`: only one namespace segment.
    case nestedNamespace(String)
    /// A model whose variable form (`case`, or the plural `is`) is a Swift
    /// keyword.
    case keyword(name: String, variable: String)
    /// A model whose variable form (`req`, or the plural `errors`) the
    /// generated controller or pages already bind.
    case reservedVariable(name: String, variable: String)
    /// A model or controller named for a type the generated code spells,
    /// which it would shadow.
    case reservedType(String)
    /// A model name that looks plural: `Comments`.
    case pluralModel(name: String, suggestion: String)
    /// A job or mailer name that is only its suffix: `job`, `Mailer`.
    case suffixOnly(name: String, suffix: String)

    var description: String {
        switch self {
        case .invalidName(let name):
            return "'\(name)' is not a valid name: use letters, digits and '_', starting with a letter"
        case .invalidNamespace(let name):
            return "'\(name)' is not a valid namespace: use letters, digits and '_', starting with a letter"
        case .nestedNamespace(let name):
            return "'\(name)' is a nested namespace; only one segment, such as admin, is accepted"
        case .keyword(let name, let variable):
            return "'\(name)' cannot name a model: the generated code would name a variable '\(variable)', "
                + "which is a Swift keyword"
        case .reservedVariable(let name, let variable):
            return "'\(name)' cannot name a model: the generated code would name a variable '\(variable)', "
                + "a name the generated controller and pages already use"
        case .reservedType(let name):
            return "'\(name)' cannot be used: the generated code spells the type \(name), which this "
                + "name would shadow"
        case .pluralModel(let name, let suggestion):
            return "'\(name)' looks plural, and a model's name is singular: use \(suggestion), or add "
                + "--force-plural to keep \(name)"
        case .suffixOnly(let name, let suffix):
            let kind = suffix.lowercased()
            let example = suffix == "Job" ? "SendNewsletter" : "Subscriber"
            return "'\(name)' names no \(kind): give its name, such as \(example)"
        }
    }
}
