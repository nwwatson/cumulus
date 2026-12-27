import ArgumentParser
import CumulusCore
import CumulusTemplates
import Foundation
import Testing

@testable import cumulus_cli

/// ADR 0033 decision 6, and the CLI's copies of the framework's naming
/// rules.
@Suite("Generator names")
struct GeneratorNamesTests {
    @Test("Post under admin: the ADR's table")
    func postUnderAdmin() throws {
        let names = try GeneratorNames.model("Post", namespace: "admin")
        #expect(names.collection == "posts")
        #expect(names.qualifiedController == "Admin.PostsController")
        #expect(names.controllerPath == "app/controllers/admin/AdminPostsController.swift")
        #expect(names.namespaceEnumPath == "app/controllers/admin/Admin.swift")
        #expect(names.routeStatic == "adminPosts")
        #expect(names.routesPath == "app/config/admin_posts_routes.swift")
        #expect(
            ["index", "show", "new", "edit"].map(names.pageType) == [
                "AdminPostsIndex", "AdminPostsShow", "AdminPostsNew", "AdminPostsEdit",
            ])
        #expect(names.pagePath("index") == "app/views/admin/posts/index.html")
        #expect(names.itemComponentViewPath == "components/admin/post_item.html")
        #expect(names.itemComponentType == "AdminPostItem")
        #expect(names.fieldsComponentViewPath == "components/admin/post_fields.html")
        #expect(names.fieldsComponentType == "AdminPostFields")
        #expect(names.testsType == "AdminPostsTests")
        #expect(names.formTestsType == "AdminPostsFormTests")
        #expect(names.formID == "post_form")
        #expect(names.deleteFormID == "delete_post_form")
        #expect(names.urlPath == "admin/posts")
    }

    @Test("Post without a namespace: the admin segments drop out")
    func postWithoutANamespace() throws {
        let names = try GeneratorNames.model("Post")
        #expect(names.qualifiedController == "PostsController")
        #expect(names.controllerPath == "app/controllers/PostsController.swift")
        #expect(names.namespaceEnumPath == nil)
        #expect(names.routeStatic == "posts")
        #expect(names.routesPath == "app/config/posts_routes.swift")
        #expect(names.pagePath("show") == "app/views/posts/show.html")
        #expect(names.pageType("index") == "PostsIndex")
        #expect(names.itemComponentViewPath == "components/post_item.html")
        #expect(names.itemComponentType == "PostItem")
        #expect(names.fieldsComponentType == "PostFields")
        #expect(names.testsType == "PostsTests")
    }

    @Test("Category and StockItem")
    func pluralsAndCompoundNames() throws {
        #expect(try GeneratorNames.model("Category").collection == "categories")
        let names = try GeneratorNames.model("StockItem", namespace: "admin")
        #expect(names.collection == "stock_items")
        #expect(names.qualifiedController == "Admin.StockItemsController")
        #expect(names.routeStatic == "adminStockItems")
        #expect(names.routesPath == "app/config/admin_stock_items_routes.swift")
        #expect(names.pageType("index") == "AdminStockItemsIndex")
        #expect(names.itemComponentType == "AdminStockItemItem")
        #expect(names.formID == "stock_item_form")
        #expect(names.humanSingular == "Stock item")
        #expect(names.lowerPlural == "stock items")
    }

    @Test(
        "model names normalize",
        arguments: [("post", "Post"), ("blog_post", "BlogPost"), ("BlogPost", "BlogPost")])
    func modelNamesNormalize(typed: String, type: String) throws {
        #expect(try GeneratorNames.model(typed).singular == type)
    }

    @Test("Admin::Posts and admin/posts give the same names; a nested namespace is refused")
    func controllerNames() throws {
        let colons = try GeneratorNames.controller("Admin::Posts")
        #expect(colons == (try GeneratorNames.controller("admin/posts")))
        #expect(colons.qualifiedController == "Admin.PostsController")
        #expect(colons.routeStatic(action: "about") == "adminPostsAbout")
        #expect(throws: GeneratorNameError.nestedNamespace("admin/blog/posts")) {
            try GeneratorNames.controller("admin/blog/posts")
        }
        #expect(throws: GeneratorNameError.nestedNamespace("Admin::Blog::Posts")) {
            try GeneratorNames.controller("Admin::Blog::Posts")
        }
        #expect(throws: GeneratorNameError.nestedNamespace("admin/blog")) {
            try GeneratorNames.model("Post", namespace: "admin/blog")
        }
        #expect(throws: GeneratorNameError.invalidName("Post-1")) { try GeneratorNames.model("Post-1") }
    }

    private static let words = [
        "Post", "Category", "Box", "Status", "StockItem", "HTMLPage", "Church", "Wish", "Day", "Quiz",
    ]

    @Test("the CLI's plural and underscore agree with the framework's", arguments: words)
    func agreesWithTheFramework(word: String) {
        #expect(GeneratorNames.pluralize(word) == Inflector.pluralize(word))
        #expect(GeneratorNames.underscore(word) == word.underscored)
        #expect(
            GeneratorNames.underscore(GeneratorNames.pluralize(word)) == Inflector.pluralize(word).underscored
        )
    }

    @Test("each page and component type name is what the template compiler derives", arguments: words)
    func typeNamesAgreeWithTheCompiler(word: String) throws {
        for namespace in [nil, "admin"] {
            let names = try GeneratorNames.model(word, namespace: namespace)
            for action in ["index", "show", "new", "edit", "about"] {
                #expect(
                    try TemplateTypeName.derive(fromViewPath: names.pageViewPath(action)).qualified
                        == names.pageType(action))
            }
            #expect(
                try TemplateTypeName.derive(fromViewPath: names.itemComponentViewPath).qualified
                    == names.itemComponentType)
            #expect(
                try TemplateTypeName.derive(fromViewPath: names.fieldsComponentViewPath).qualified
                    == names.fieldsComponentType)
        }
    }

    @Test("a namespaced controller's file carries the namespace; one without keeps its name")
    func controllerPaths() throws {
        #expect(
            try GeneratorNames.model("Post", namespace: "admin").controllerPath
                == "app/controllers/admin/AdminPostsController.swift")
        #expect(try GeneratorNames.model("Post").controllerPath == "app/controllers/PostsController.swift")
        #expect(
            try GeneratorNames.model("Post", namespace: "back_office").controllerPath
                == "app/controllers/back_office/BackOfficePostsController.swift")
        #expect(
            try GeneratorNames.controller("Admin::Pages").controllerPath
                == "app/controllers/admin/AdminPagesController.swift")
    }

    @Test("the namespace in words")
    func namespaceWords() throws {
        #expect(try GeneratorNames.model("Post", namespace: "admin").namespaceWords == "admin")
        #expect(try GeneratorNames.model("Post", namespace: "superadmin").namespaceWords == "superadmin")
        #expect(try GeneratorNames.model("Post", namespace: "super_admin").namespaceWords == "super admin")
        #expect(try GeneratorNames.model("Post").namespaceWords == nil)
    }

    /// Model names the generated code cannot carry, each with the namespace
    /// it is tried under.
    private static let refusedModels: [(String, String?)] = [
        ("Case", nil), ("Class", nil), ("Import", nil), ("Return", nil), ("Default", nil), ("Protocol", nil),
        ("Extension", nil), ("Req", nil), ("Id", nil), ("Errors", nil), ("Context", nil), ("Request", nil),
        ("Draft", nil), ("Date", nil), ("Routes", nil), ("Admin", "admin"),
        // Spelled by the files `cumulus new` and `g auth` write.
        ("Response", nil), ("Environment", nil), ("Root", nil), ("FileMiddleware", nil), ("Resource", nil),
        ("Abort", nil),
        // Refused for the plural variable: `is`, `as`, `errors`.
        ("I", nil), ("A", nil), ("Error", nil),
    ]

    @Test("a model name the generated code cannot carry is a usage error naming it", arguments: refusedModels)
    func refusedModelNames(name: String, namespace: String?) {
        let arguments = ["g", "scaffold", name, "title"] + (namespace.map { ["--namespace", $0] } ?? [])
        do {
            _ = try CumulusCLI.parseAsRoot(arguments)
            Issue.record("\(name) was accepted")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("'\(name)'"), "\(CumulusCLI.message(for: error))")
        }
    }

    @Test("each refusal says why")
    func refusalReasons() {
        #expect(throws: GeneratorNameError.keyword(name: "Case", variable: "case")) {
            try GeneratorNames.model("Case")
        }
        #expect(throws: GeneratorNameError.reservedVariable(name: "Req", variable: "req")) {
            try GeneratorNames.model("Req")
        }
        #expect(throws: GeneratorNameError.reservedType("Request")) { try GeneratorNames.model("Request") }
        #expect(throws: GeneratorNameError.reservedType("Admin")) {
            try GeneratorNames.model("Admin", namespace: "admin")
        }
        #expect(throws: GeneratorNameError.reservedType("Routes")) { try GeneratorNames.controller("Routes") }
        #expect(throws: GeneratorNameError.reservedType("Admin")) {
            try GeneratorNames.controller("Admin::Admin")
        }
        #expect(GeneratorNameError.keyword(name: "Case", variable: "case").description.contains("keyword"))
        #expect(
            GeneratorNameError.reservedVariable(name: "Req", variable: "req").description.contains(
                "already"))
        #expect(GeneratorNameError.reservedType("Request").description.contains("shadow"))
    }

    @Test("a controller named for a type the app template spells is a usage error naming it")
    func refusedControllerName() {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "controller", "Response", "index"])
            Issue.record("Response was accepted")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(
                CumulusCLI.message(for: error).contains("'Response'"), "\(CumulusCLI.message(for: error))")
        }
    }

    @Test("a model whose plural variable cannot be carried is refused, naming the variable")
    func refusedPluralVariables() {
        #expect(throws: GeneratorNameError.keyword(name: "I", variable: "is")) {
            try GeneratorNames.model("I")
        }
        #expect(throws: GeneratorNameError.keyword(name: "A", variable: "as")) {
            try GeneratorNames.model("A")
        }
        #expect(throws: GeneratorNameError.reservedVariable(name: "Error", variable: "errors")) {
            try GeneratorNames.model("Error")
        }
        for (name, variable, reason) in [
            ("I", "is", "keyword"), ("A", "as", "keyword"), ("Error", "errors", "already"),
        ] {
            do {
                _ = try CumulusCLI.parseAsRoot(["g", "scaffold", name, "title"])
                Issue.record("\(name) was accepted")
            } catch {
                let message = CumulusCLI.message(for: error)
                #expect(message.contains("'\(variable)'"), "\(message)")
                #expect(message.contains(reason), "\(message)")
                #expect(!message.contains("one record"), "\(message)")
            }
        }
    }

    @Test(
        "a plural model name is refused with the singular suggested",
        arguments: [
            ("comments", "Comment"), ("BlogPosts", "BlogPost"), ("blog_categories", "BlogCategory"),
            ("Boxes", "Box"), ("Addresses", "Address"), ("Statuses", "Status"), ("Movies", "Movie"),
            ("Houses", "House"), ("People", "Person"), ("Settings", "Setting"),
        ])
    func refusesPluralModels(typed: String, singular: String) throws {
        for arguments in [["g", "model", typed, "title"], ["g", "scaffold", typed, "title"]] {
            do {
                _ = try CumulusCLI.parseAsRoot(arguments)
                Issue.record("\(typed) was accepted")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
                let message = CumulusCLI.message(for: error)
                #expect(message.contains("use \(singular), or add --force-plural"), "\(message)")
            }
        }
        let type = try GeneratorNames.typeName(typed)
        #expect(try GeneratorNames.model(typed, forcePlural: true).singular == type)
        let forced = try #require(
            CumulusCLI.parseAsRoot(["g", "scaffold", typed, "title", "--force-plural"]) as? GenerateScaffold)
        #expect(try forced.parsed().0.singular == type)
        #expect(try CumulusCLI.parseAsRoot(["g", "model", typed, "--force-plural"]) is GenerateModel)
    }

    @Test(
        "a singular name that ends in s is not taken for a plural",
        arguments: [
            "Status", "Address", "Bus", "Gas", "Analysis", "Canvas", "Lens", "News", "TimeSeries", "DNS",
            "Process",
        ])
    func singularNamesInS(name: String) throws {
        #expect(GeneratorNames.singularSuggestion(for: try GeneratorNames.typeName(name)) == nil)
    }

    /// The fence the PR #248 round-2 review walked: each of these was
    /// generated into a fresh app and built, or (`Note`, `User`, `Author`) meets the
    /// existing file instead.
    @Test(
        "ordinary model names stay accepted",
        arguments: [
            "Item", "Entry", "Event", "Task", "Tag", "Record", "Field", "Order", "Config", "Category",
            "Child", "Html", "Title", "Result", "Data", "URL", "Note", "User", "Flag", "File", "Session",
            "Author",
        ])
    func stillAcceptedModelNames(name: String) throws {
        #expect(throws: Never.self) { try GeneratorNames.model(name) }
        #expect(try CumulusCLI.parseAsRoot(["g", "scaffold", name, "title"]) is GenerateScaffold)
    }

    @Test(
        "a name another module also exports is accepted",
        arguments: ["Flag", "File", "Session", "Tag", "Form", "Page", "Answer", "Browser"])
    func acceptedModelNames(name: String) throws {
        #expect(throws: Never.self) { try GeneratorNames.model(name) }
        #expect(try CumulusCLI.parseAsRoot(["g", "scaffold", name, "title"]) is GenerateScaffold)
    }

    /// A tripwire for a type added to an emitter later, not a parser: one
    /// regex over the app files (not the tests, which qualify the model),
    /// comment lines dropped, takes each capitalized identifier after `: `,
    /// `-> `, `as ` or `<`, or before `(`.
    @Test("every type the emitters spell is reserved")
    func everyEmittedTypeIsReserved() throws {
        let arguments =
            ["g", "scaffold", "StockItem"] + GenerateScaffoldCommandTests.everyType + [
                "--namespace", "admin",
            ]
        let command = try #require(try CumulusCLI.parseAsRoot(arguments) as? GenerateScaffold)
        let (names, fields) = try command.parsed()
        var own: Set<String> = [
            names.singular, names.plural, names.controllerType, names.itemComponentType,
            names.fieldsComponentType,
        ]
        own.formUnion(["index", "show", "new", "edit"].map(names.pageType))
        if let namespace = names.namespace { own.insert(namespace) }
        let regex = try Regex(#"(?:(?:: |-> |as )|<)([A-Z][A-Za-z0-9_]*)|\b([A-Z][A-Za-z0-9_]*)\("#)
        var spelled: Set<String> = []
        for file in try GenerateScaffold.files(names, fields: fields) where file.path.hasPrefix("app/") {
            spelled.formUnion(Self.captures(of: regex, in: String(decoding: file.contents, as: UTF8.self)))
        }
        let missing = spelled.subtracting(own).subtracting(GeneratorNames.reservedTypes)
        #expect(missing.isEmpty, "types the emitters spell that are not reserved: \(missing.sorted())")
        #expect(spelled.contains("Request"))
    }

    /// Every capture `regex` makes in `text`, comment lines dropped: the
    /// scan the two tripwires share.
    private static func captures(of regex: Regex<AnyRegexOutput>, in text: String) -> Set<String> {
        var found: Set<String> = []
        for line in text.components(separatedBy: "\n")
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            for match in line.matches(of: regex) {
                for index in 1..<match.output.count {
                    if let name = match.output[index].substring { found.insert(String(name)) }
                }
            }
        }
        return found
    }

    /// Capitalized words the template scan reports that are not types a
    /// model could shadow. Keep it short: if it grows past a handful,
    /// narrow the regex instead.
    private static let templateScanExclusions: Set<String> = [
        // `"GET /up: MongoDB did not answer ping: …"`, a string literal in
        // HealthController.swift.
        "MongoDB",
        // `Self.lifetime` and `Self.truncated` in Session.swift: a keyword,
        // and a model named `Self` is refused for its variable `self`.
        "Self",
    ]

    /// A tripwire for a type added to `cumulus new`'s or `g auth`'s files
    /// later: a model shadows a type for every file in the app module, not
    /// only the ones the scaffold writes. One regex over every `.swift`
    /// file under each template's `app/` (not `Tests/`: a type a test file
    /// spells is an ambiguity there, not a shadowed type in the app),
    /// comment lines dropped, takes each capitalized identifier after
    /// `: `, `-> `, `as `, `some `, `any `, `<`, `[` or `@`, or before `(`
    /// or `.`. The trees' own declarations and compiled pages are not
    /// reserved: a model of the same name meets the existing file, or is a
    /// redeclaration the compiler names.
    @Test("every type the app and auth templates spell is reserved")
    func everyTemplateTypeIsReserved() throws {
        let spelling = try Regex(
            #"(?:: |-> |\bas |\bsome |\bany |<|\[|@)([A-Z][A-Za-z0-9_]*)|\b([A-Z][A-Za-z0-9_]*)[(.]"#)
        let declaring = try Regex(#"\b(?:struct|enum|class|actor|protocol|typealias)\s+([A-Z][A-Za-z0-9_]*)"#)
        var spelled: Set<String> = []
        var declared: Set<String> = []
        for root in [try AppGenerator.templateRoot(), try AuthGenerator.templateRoot()] {
            let app = root.appendingPathComponent("app")
            let views = app.appendingPathComponent("views").standardizedFileURL.path + "/"
            let enumerator = try #require(
                FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            for case let url as URL in enumerator {
                let path = url.standardizedFileURL.path
                if url.pathExtension == "swift" {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    spelled.formUnion(Self.captures(of: spelling, in: text))
                    declared.formUnion(Self.captures(of: declaring, in: text))
                } else if path.hasPrefix(views), url.pathExtension == "html" {
                    let type = try TemplateTypeName.derive(fromViewPath: String(path.dropFirst(views.count)))
                    declared.insert(type.name)
                    if let namespace = type.namespace { declared.insert(namespace) }
                }
            }
        }
        #expect(spelled.contains("Response"))
        #expect(spelled.contains("Abort"))
        let missing = spelled.subtracting(declared).subtracting(Self.templateScanExclusions)
            .subtracting(GeneratorNames.reservedTypes)
        #expect(
            missing.isEmpty,
            """
            types the app and auth templates spell that are not reserved: \(missing.sorted()). \
            Add each type to GeneratorNames.reservedTypes, or a word that is not a type to \
            templateScanExclusions with the reason.
            """)
    }

    @Test("humanize matches the framework's labels")
    func humanize() {
        #expect(GeneratorNames.humanize("publishedAt") == "Published at")
        #expect(GeneratorNames.humanize("metaDescription") == "Meta description")
        #expect(GeneratorNames.humanize("HTMLBody") == "Html body")
        #expect(GeneratorNames.humanize("StockItem") == "Stock item")
    }
}
