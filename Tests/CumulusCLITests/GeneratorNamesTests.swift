import CumulusCore
import CumulusTemplates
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
        #expect(names.controllerPath == "app/controllers/admin/PostsController.swift")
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

    @Test("humanize matches the framework's labels")
    func humanize() {
        #expect(GeneratorNames.humanize("publishedAt") == "Published at")
        #expect(GeneratorNames.humanize("metaDescription") == "Meta description")
        #expect(GeneratorNames.humanize("HTMLBody") == "Html body")
        #expect(GeneratorNames.humanize("StockItem") == "Stock item")
    }
}
