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
/// single-segment namespace is accepted.
///
/// The CLI links neither CumulusCore nor CumulusTemplates, so the plural,
/// underscore and humanize rules here are copies of `Inflector.pluralize`,
/// `String.underscored` and `ValidationErrors.humanized`;
/// `GeneratorNamesTests` pins that they agree.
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
    static func model(_ name: String, namespace: String? = nil) throws(GeneratorNameError) -> GeneratorNames {
        let singular = try typeName(name)
        var space: String?
        if let namespace { space = try namespaceName(namespace) }
        return GeneratorNames(singular: singular, plural: pluralize(singular), namespace: space)
    }

    /// The names for a controller `name`, which is already plural and may
    /// carry one namespace: `Admin::Posts`, `admin/posts`, `Reports`.
    static func controller(_ name: String) throws(GeneratorNameError) -> GeneratorNames {
        let separator = name.contains("::") ? "::" : "/"
        let parts = name.components(separatedBy: separator)
        guard parts.count <= 2 else { throw .nestedNamespace(name) }
        let plural = try typeName(parts[parts.count - 1])
        let space = parts.count == 2 ? try namespaceName(parts[0]) : nil
        return GeneratorNames(singular: plural, plural: plural, namespace: space)
    }

    // MARK: Snake-case names

    /// `post`, `stock_item`.
    var singularSnake: String { Self.underscore(singular) }
    /// `posts`, `stock_items`: the collection, and `Resources`' path segment.
    var pluralSnake: String { Self.underscore(plural) }
    /// `admin`, or `nil`.
    var namespaceSnake: String? { namespace.map(Self.underscore) }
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
    /// `app/controllers/admin/PostsController.swift`.
    var controllerPath: String { "\(controllerDirectory)/\(controllerType).swift" }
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

    var description: String {
        switch self {
        case .invalidName(let name):
            return "'\(name)' is not a valid name: use letters, digits and '_', starting with a letter"
        case .invalidNamespace(let name):
            return "'\(name)' is not a valid namespace: use letters, digits and '_', starting with a letter"
        case .nestedNamespace(let name):
            return "'\(name)' is a nested namespace; only one segment, such as admin, is accepted"
        }
    }
}
