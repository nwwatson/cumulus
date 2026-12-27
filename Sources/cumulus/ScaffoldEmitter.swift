/// Writes every `cumulus g scaffold` file but the model and the two shared
/// ones (ADR 0033): `Draft`, the controller, the routes file, the four
/// pages, the item and fields components, and the two test files. One
/// function per file, from the parsed arguments to the file's text.
///
/// Rails analogue: the templates of `bin/rails generate scaffold`
/// (`scaffold_controller`, `erb`, `resource_route`, `test_unit`). The
/// divergences are ADR 0033's: Swift emitters instead of ERB, `Draft` in
/// place of `post_params`, the routes in their own file, and plain HTML
/// forms with round-trip tests (ADR 0028).
struct ScaffoldEmitter {
    let names: GeneratorNames
    let fields: [FieldSpec]

    /// `Post`.
    private var type: String { names.singular }
    /// `post`.
    private var variable: String { names.singularVariable }
    /// `posts`.
    private var plural: String { GeneratorNames.lowerFirst(names.plural) }
    /// `Routes.adminPosts`.
    private var route: String { "Routes.\(names.routeStatic)" }
    /// `App.Post`: the model as the generated tests spell it, so a model
    /// named like a type another imported module exports (`Flag`, `Session`)
    /// or the suite's own `Answer` is never ambiguous (ADR 0034 decision 4).
    private var qualified: String { "App.\(type)" }
    /// `record`: the generated tests' one record, whatever the model's name,
    /// so it never meets a test's other locals (`form`, `page`, `draft`).
    private let record = "record"
    /// The required references. Such a field cannot be `nil`, so a new record
    /// holds a made-up id; the new page and the fields component take the
    /// text to show as a prop of the field's name instead (ADR 0106).
    private var requiredReferences: [FieldSpec] {
        fields.filter { $0.type == .references && !$0.isOptional }
    }

    // MARK: Model+Draft

    /// `app/models/Post+Draft.swift`: `Post.Draft` and `apply(_:)`.
    func draft() -> String {
        let permitted = fields.map { ":" + railsName($0) }.joined(separator: ", ")
        var lines = [
            "import CumulusCore", "import CumulusData", "import Foundation", "", "extension \(type) {",
        ]
        lines += SwiftLayout.docComment(
            "What the \(names.lowerSingular) form sends. Rails analogue: "
                + "`params.expect(\(names.singularSnake): [\(permitted)])`.",
            indent: 4)
        lines.append("    struct Draft: Decodable, Sendable {")
        lines += fields.map { "        var \($0.name): \($0.swiftType)" }
        lines += ["    }", ""]
        lines += SwiftLayout.docComment(
            "Copies every field of `draft`. A field the form leaves out is reset", indent: 4)
        lines += SwiftLayout.docComment(
            "(ADR 0027 decision 3). Rails analogue: `assign_attributes(\(names.singularSnake)_params)`.",
            indent: 4)
        lines.append("    mutating func apply(_ draft: Draft) {")
        lines += fields.map { "        self.\($0.name) = draft.\($0.name)" }
        lines += ["    }", "}"]
        return Self.file(lines)
    }

    /// The name Rails' strong parameters would use: `published_at`,
    /// `category_id`.
    private func railsName(_ field: FieldSpec) -> String {
        field.typedName + (field.type == .references ? "_id" : "")
    }

    // MARK: Controller

    /// `app/controllers/admin/PostsController.swift`: the seven actions.
    func controller() -> String {
        let outer = names.namespace == nil ? 0 : 4
        let body = outer + 4
        let inner = body + 4
        let pad = String(repeating: " ", count: outer)
        let bodyPad = String(repeating: " ", count: body)
        let innerPad = String(repeating: " ", count: inner)
        let rails = (names.namespace.map { "\($0)::" } ?? "") + names.controllerType
        let some = "async throws -> some AsyncResponseEncodable {"

        var lines = ["import CumulusCore", "import CumulusData", "import Vapor", ""]
        if let namespace = names.namespace { lines.append("extension \(namespace) {") }
        lines += SwiftLayout.docComment(
            "Lists, shows, creates, edits and deletes \(names.lowerPlural). Rails analogue: "
                + "`\(rails)` from `bin/rails generate scaffold`.",
            indent: outer)
        lines.append("\(pad)struct \(names.controllerType): Controller {")

        lines.append("\(bodyPad)func index(_ req: Request) \(some)")
        lines += render(
            "index", [.call("\(plural): try await \(type).all(", [.text("on: req.db")], ")")], indent: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func show(_ req: Request, id: ObjectID) \(some)")
        lines += render("show", [find(label: "\(variable): ")], indent: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func new(_ req: Request) \(some)")
        let empty = requiredReferences.map { SwiftExpression.text("\($0.name): \"\"") }
        lines += render(
            "new", [.text("\(variable): \(type)()")] + empty + [.text("errors: []")], indent: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func create(_ req: Request) async throws -> FormOutcome {")
        lines.append("\(innerPad)var \(variable) = \(type)()")
        lines += write(action: "new", call: "create", notice: "created", inner: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func edit(_ req: Request, id: ObjectID) \(some)")
        lines += render("edit", [find(label: "\(variable): "), .text("errors: []")], indent: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {")
        lines += SwiftLayout.layout(find(label: "var \(variable) = "), indent: inner)
        lines += write(action: "edit", call: "save", notice: "updated", inner: inner)
        lines += ["\(bodyPad)}", ""]

        lines.append("\(bodyPad)func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {")
        let chained = "\(innerPad)\(find(label: "").flat).delete(on: req.db)"
        if chained.count <= SwiftLayout.lineLength {
            lines.append(chained)
        } else {
            lines += SwiftLayout.layout(find(label: "let \(variable) = "), indent: inner)
            lines.append("\(innerPad)try await \(variable).delete(on: req.db)")
        }
        lines += redirect(to: "\(route).path()", notice: "destroyed", indent: inner)
        lines.append("\(bodyPad)}")

        lines.append("\(pad)}")
        if names.namespace != nil { lines.append("}") }
        return Self.file(lines)
    }

    /// `<label>try await Post.find(\.id, id, on: req.db)`.
    private func find(label: String) -> SwiftExpression {
        .call(
            "\(label)try await \(type).find(", [.text("\\.id"), .text("id"), .text("on: req.db")], ")")
    }

    /// `render(AdminPostsShow(<arguments>))`, laid out at `indent`.
    private func render(_ action: String, _ arguments: [SwiftExpression], indent: Int) -> [String] {
        SwiftLayout.layout(
            .call("render(", [.call("\(names.pageType(action))(", arguments, ")")], ")"), indent: indent)
    }

    /// The body `create` and `update` share after loading the record: apply
    /// the draft, write, re-render `action` with a 422 on a validation
    /// failure, else redirect to show.
    private func write(action: String, call: String, notice: String, inner: Int) -> [String] {
        let pad = String(repeating: " ", count: inner)
        var lines = SwiftLayout.layout(
            .call(
                "\(variable).apply(", [.call("try req.form(", [.text("\(type).Draft.self")], ")")], ")"),
            indent: inner)
        lines += [
            "\(pad)do {",
            "\(pad)    try await \(variable).\(call)(on: req.db)",
            "\(pad)} catch let failed as ValidationFailed<\(type)> {",
        ]
        lines += SwiftLayout.layout(
            .call(
                "return .invalid(",
                [
                    .call(
                        "render(",
                        [
                            .call(
                                "\(names.pageType(action))(",
                                [.text("\(variable): \(variable)")]
                                    + (action == "new" ? shownReferences(of: variable) : [])
                                    + [.text("errors: failed.errors.fullMessages")],
                                ")")
                        ],
                        ")")
                ],
                ")"),
            indent: inner + 4)
        lines.append("\(pad)}")
        lines += redirect(to: "\(route).path(\(variable).id)", notice: notice, indent: inner)
        return lines
    }

    /// `categoryID: post.categoryID.hexString` for each required reference:
    /// what a new page shown for `record` puts in its boxes.
    private func shownReferences(of record: String) -> [SwiftExpression] {
        requiredReferences.map { .member("\($0.name): \(record)", ".\($0.name).hexString") }
    }

    /// `return .redirect(to: …, notice: "Post was successfully <verb>.")`.
    private func redirect(to path: String, notice verb: String, indent: Int) -> [String] {
        SwiftLayout.layout(
            .call(
                "return .redirect(",
                [
                    .text("to: \(path)"),
                    .text("notice: \"\(names.humanSingular) was successfully \(verb).\""),
                ],
                ")"),
            indent: indent)
    }

    // MARK: Routes

    /// `app/config/admin_posts_routes.swift`: `Routes.adminPosts`, in a
    /// file of its own (#194), the namespace inline so it compiles with or
    /// without `g auth`'s `Routes.admin`.
    func routes() -> String {
        let rails =
            names.namespaceSnake.map { "namespace :\($0) do resources :\(names.pluralSnake) end" }
            ?? "resources :\(names.pluralSnake)"
        var arguments = names.namespaceSnake.map { ["in: Namespace(\"\($0)\")"] } ?? []
        arguments += ["index", "new", "create", "show", "edit", "update", "destroy"].map {
            "\($0): \(names.qualifiedController).\($0)"
        }
        var lines = ["import CumulusCore", "", "extension Routes {"]
        lines += SwiftLayout.docComment("`/\(names.urlPath)`. Rails analogue: `\(rails)`.", indent: 4)
        lines += SwiftLayout.callPerLine(
            "static let \(names.routeStatic) = Resources(", arguments, close: ")", indent: 4)
        lines.append("}")
        return Self.file(lines)
    }

    // MARK: Pages

    /// `app/views/admin/posts/index.html`.
    func indexPage() -> String {
        Self.file([
            "@template(\(plural): [\(type)])",
            "@layout(Layouts.Application(title: \"\(names.humanPlural)\"))",
            noticeLine,
            "<h1>\(names.humanPlural)</h1>",
            "@for \(variable) in \(plural) {",
            "  <\(names.itemComponentType) \(variable)={ \(variable) } />",
            "  <a href={ \(route).path(\(variable).id) }>Show this \(names.lowerSingular)</a>",
            "}",
            "<a href={ \(route).newPath() }>New \(names.lowerSingular)</a>",
        ])
    }

    /// `app/views/admin/posts/show.html`, ending with Rails'
    /// `button_to "Destroy this post"` as a plain form.
    func showPage() -> String {
        Self.file([
            "@template(\(variable): \(type))",
            "@layout(Layouts.Application(title: \"\(names.humanSingular)\"))",
            noticeLine,
            "<\(names.itemComponentType) \(variable)={ \(variable) } />",
            "<a href={ \(route).editPath(\(variable).id) }>Edit this \(names.lowerSingular)</a>",
            "<a href={ \(route).path() }>Back to \(names.lowerPlural)</a>",
            "<form id=\"\(names.deleteFormID)\" action={ \(route).path(\(variable).id) } method=\"post\">",
            "  { context.csrfTokenField }",
            "  <input type=\"hidden\" name=\"_method\" value=\"delete\">",
            "  <button>Destroy this \(names.lowerSingular)</button>",
            "</form>",
        ])
    }

    /// `app/views/admin/posts/new.html`.
    func newPage() -> String {
        formPage(
            title: "New \(names.lowerSingular)", action: "\(route).path()", method: nil,
            button: "Create \(names.lowerSingular)",
            props: requiredReferences.map { ", \($0.name): String" }.joined(),
            references: requiredReferences.map { " \($0.name)={ \($0.name) }" }.joined(),
            links: ["<a href={ \(route).path() }>Back to \(names.lowerPlural)</a>"])
    }

    /// `app/views/admin/posts/edit.html`.
    func editPage() -> String {
        formPage(
            title: "Editing \(names.lowerSingular)", action: "\(route).path(\(variable).id)", method: "patch",
            button: "Update \(names.lowerSingular)", props: "",
            references: requiredReferences.map { " \($0.name)={ \(value($0)).hexString }" }.joined(),
            links: [
                "<a href={ \(route).path(\(variable).id) }>Show this \(names.lowerSingular)</a>",
                "<a href={ \(route).path() }>Back to \(names.lowerPlural)</a>",
            ])
    }

    /// `props` are the page's own beside the record and the errors, and
    /// `references` the attributes that fill the fields component's.
    private func formPage(
        title: String, action: String, method: String?, button: String, props: String, references: String,
        links: [String]
    ) -> String {
        var lines = [
            "@template(\(variable): \(type)\(props), errors: [String])",
            "@layout(Layouts.Application(title: \"\(title)\"))",
            "<h1>\(title)</h1>",
            "<form id=\"\(names.formID)\" action={ \(action) } method=\"post\">",
            "  { context.csrfTokenField }",
        ]
        if let method { lines.append("  <input type=\"hidden\" name=\"_method\" value=\"\(method)\">") }
        lines += [
            "  <FormErrors messages={ errors } />",
            "  <\(names.fieldsComponentType) \(variable)={ \(variable) }\(references) />",
            "  <button>\(button)</button>",
            "</form>",
        ]
        return Self.file(lines + links)
    }

    /// The flash notice, as Rails' scaffold views print it.
    private var noticeLine: String { "@if let notice = context.flash.notice { <p>{ notice }</p> }" }

    // MARK: Components

    /// `app/views/components/admin/post_item.html`: one record's fields
    /// (Rails' `_post.html.erb`). A `text` field keeps its line breaks with
    /// CSS, where a Rails app would call `simple_format` (ADR 0109).
    func itemComponent() -> String {
        Self.file(
            ["@template(\(variable): \(type))"]
                + fields.map { field in
                    let style = field.type == .text ? " style=\"white-space: pre-line\"" : ""
                    return "<p\(style)><strong>\(label(field)):</strong> \(displayValue(field))</p>"
                })
    }

    /// `app/views/components/admin/post_fields.html`: the form fields new
    /// and edit share (ADR 0028). A required reference's text is a prop, so
    /// the new form can start empty (ADR 0106).
    func fieldsComponent() -> String {
        let props = requiredReferences.map { ", \($0.name): String" }.joined()
        var lines = ["@template(\(variable): \(type)\(props))"]
        for (index, field) in fields.enumerated() {
            if index > 0 { lines.append("") }
            lines += control(field)
        }
        return Self.file(lines)
    }

    /// The label: the humanized Swift name without a reference's `ID`.
    private func label(_ field: FieldSpec) -> String {
        GeneratorNames.humanize(field.type == .references ? String(field.name.dropLast(2)) : field.name)
    }

    /// `post.title`.
    private func value(_ field: FieldSpec) -> String { "\(variable).\(field.name)" }

    /// A value as the item component prints it: a `Bool` as Yes/No, a date
    /// as `datetimeLocal`, a reference as its hex string, `nil` as nothing.
    private func displayValue(_ field: FieldSpec) -> String {
        let optional = field.isOptional ? "?" : ""
        switch field.type {
        case .bool: return "@if \(value(field)) { Yes } @else { No }"
        case .datetime: return "{ \(value(field))\(optional).datetimeLocal }"
        case .references: return "{ \(value(field))\(optional).hexString }"
        case .string, .text, .int, .double: return "{ \(value(field)) }"
        }
    }

    /// One field's label and control, per ADR 0033's type table. A `string`
    /// or `text` control states its type (`as String`), so a `--skip` over a
    /// model whose field is `SafeHTML` fails to compile here instead of
    /// writing the markup raw into a textarea or a quoted attribute
    /// (ADR 0036). A required number, date or reference is `required`: a
    /// blank one cannot be read as its type, so the browser is asked to stop
    /// it (ADR 0105, ADR 0106).
    private func control(_ field: FieldSpec) -> [String] {
        let name = field.name
        let optional = field.isOptional ? "?" : ""
        let labelLine = "<label for=\"\(name)\">\(label(field))</label>"
        let required = field.isOptional ? "" : " required"
        func input(_ attributes: String, _ value: String, _ trailing: String = "") -> String {
            "<input id=\"\(name)\" \(attributes) name=\"\(name)\" value={ \(value) }\(trailing)>"
        }
        switch field.type {
        case .string:
            return [labelLine, input("type=\"text\"", "\(value(field)) as String\(optional)")]
        case .text:
            return [
                labelLine, "<textarea id=\"\(name)\" name=\"\(name)\">",
                "{ \(value(field)) as String\(optional) }</textarea>",
            ]
        case .int:
            return [labelLine, input("type=\"number\" step=\"1\"", value(field), required)]
        case .double:
            return [labelLine, input("type=\"number\" step=\"any\"", value(field), required)]
        case .bool:
            return [
                "<label><input type=\"checkbox\" name=\"\(name)\" value=\"1\" @if \(value(field)) { checked }> "
                    + "\(label(field))</label>"
            ]
        case .datetime:
            return [
                labelLine,
                "<input id=\"\(name)\" type=\"datetime-local\" step=\"1\" name=\"\(name)\"",
                "       value={ \(value(field))\(optional).datetimeLocal }\(required)>",
            ]
        case .references:
            // An id's shape without `{24}`: a brace opens an interpolation.
            return [
                labelLine, "<input id=\"\(name)\" type=\"text\" name=\"\(name)\"",
                "       value={ \(field.isOptional ? "\(value(field))?.hexString" : name) }",
                "       pattern=\"[0-9a-fA-F]+\" minlength=\"24\" maxlength=\"24\""
                    + " title=\"24 letters and digits\"\(required)>",
            ]
        }
    }

    // MARK: Request tests

    /// `Tests/AppTests/AdminPostsTests.swift`: index, show, new, create
    /// (valid, and a 422 when there is a `.presence` field), edit, update
    /// and destroy, through a `TestBrowser` with the form-token check on
    /// (ADR 0032), against the test database. Paths come from the route
    /// value, through four private helpers, so the path has one source.
    func requestTests() -> String {
        let suite = GeneratorNames.humanize((names.namespace ?? "") + names.plural)
        let one = names.lowerSingular
        var lines = [
            "import CumulusCore",
            "import CumulusData",
            "import CumulusTesting",
            "import Foundation",
            "import Testing",
            "import Vapor",
            "import VaporTesting",
            "",
            "@testable import App",
            "",
            "extension \(qualified) {",
        ]
        lines += SwiftLayout.docComment(
            "\(SwiftLayout.article(one, capitalized: true)) \(one) with every field set: every optional "
                + "filled, every `Bool` true, dates in whole seconds.",
            indent: 4)
        lines += [
            "    static var filled: \(qualified) {",
            "        let date = Date(timeIntervalSince1970: 1_767_323_045)",
        ]
        let filledArguments =
            ["id: ObjectID()"] + fields.map { "\($0.name): \(filledValue($0))" }
            + ["createdAt: date", "updatedAt: date"]
        lines += SwiftLayout.call("return \(qualified)(", filledArguments, close: ")", indent: 8)
        lines += ["    }", "}", ""]
        lines += SwiftLayout.docComment(
            "Index, show, new, create, edit, update and destroy for \(names.lowerPlural), through the app's "
                + "routes and a real database (`CUMULUS_TEST_MONGO_URL`). Form-token checks stay on: each test "
                + "drives a `TestBrowser`, which keeps the cookies and sends the token the last page gave it "
                + "(ADR 0032).",
            indent: 0)
        lines.append("///")
        lines += SwiftLayout.docComment(
            "This suite is the only one that writes `\(names.collection)`, so each test starts by deleting "
                + "every document in it.",
            indent: 0)
        lines += ["@Suite(\"\(suite)\", .serialized)", "struct \(names.testsType) {"]

        let stored = "var \(record) = \(qualified).filled"
        let create = "try await \(record).create(on: db)"
        let id = "\(record).id"

        lines += test("index lists the \(names.lowerPlural)", "indexListsThem", [stored, create])
        lines += call("let answer = try await get(", "app", "indexPath()", "&browser")
        lines.append("            #expect(answer.status == .ok)")
        lines += call("#expect(answer.body.contains(", "showPath(\(id))", close: "))")
        lines += endTest()

        lines += test(
            "show shows \(SwiftLayout.article(one)) \(one)", "showShowsOne", [stored, create])
        lines += call("let answer = try await get(", "app", "showPath(\(id))", "&browser")
        lines += [
            "            #expect(answer.status == .ok)",
            "            #expect(answer.body.contains(#\"id=\"\(names.deleteFormID)\"\"#))",
        ]
        lines += endTest()

        lines += test("new renders the form", "newRendersTheForm", [])
        lines += call("let answer = try await get(", "app", "newPath()", "&browser")
        lines += [
            "            #expect(answer.status == .ok)",
            "            #expect(answer.body.contains(#\"id=\"\(names.formID)\"\"#))",
        ]
        lines += endTest()

        lines += test(
            "create stores a valid \(one) and redirects to it", "createStoresAValidOne",
            ["_ = try await get(app, newPath(), &browser)", "let filled = \(qualified).filled"])
        lines += call("let answer = try await submit(", "app", "indexPath()", "fields(filled)", "&browser")
        lines += [
            "            #expect(answer.status == .seeOther)",
            "            let stored = try #require(try await \(qualified).first(on: db))",
            "            #expect(answer.location == showPath(stored.id))",
            "            var expected = filled",
            "            expected.id = stored.id",
            "            expected.createdAt = stored.createdAt",
            "            expected.updatedAt = stored.updatedAt",
            "            #expect(stored == expected)",
        ]
        lines += followed(notice: "created")
        lines += endTest()

        if let required = fields.first(where: \.requiresPresence) {
            lines += test(
                "create refuses an invalid \(one) with a 422 and stores nothing", "createRefusesAnInvalidOne",
                [
                    "_ = try await get(app, newPath(), &browser)",
                    "let blank = fields(.filled).map { $0.0 == \"\(required.name)\" ? ($0.0, \"\") : $0 }",
                ])
            lines += call("let answer = try await submit(", "app", "indexPath()", "blank", "&browser")
            lines += [
                "            #expect(answer.status == .unprocessableEntity)",
                "            #expect(answer.body.contains(\"\(label(required)) can&#39;t be blank</li>\"))",
                "            #expect(try await \(qualified).count(on: db) == 0)",
            ]
            lines += endTest()
        }

        if let reference = requiredReferences.first {
            let name = label(reference).lowercased()
            lines += test(
                "a form with no \(name) stores nothing", "createNeedsAReference",
                [
                    "_ = try await get(app, newPath(), &browser)",
                    "let blank = fields(.filled).map { $0.0 == \"\(reference.name)\" ? ($0.0, \"\") : $0 }",
                ])
            lines += call("let answer = try await submit(", "app", "indexPath()", "blank", "&browser")
            lines += [
                "            #expect(answer.status == .badRequest)",
                "            #expect(try await \(qualified).count(on: db) == 0)",
            ]
            lines += endTest()
        }

        lines += test("edit renders the form", "editRendersTheForm", [stored, create])
        lines += call("let answer = try await get(", "app", "editPath(\(id))", "&browser")
        lines += [
            "            #expect(answer.status == .ok)",
            "            #expect(answer.body.contains(#\"<input type=\"hidden\" name=\"_method\" value=\"patch\">\"#))",
        ]
        lines += endTest()

        var update = [stored, create, "_ = try await get(app, editPath(\(id)), &browser)"]
        update.append("var changed = \(record)")
        if let first = fields.first { update.append("changed.\(first.name) = \(changedValue(first))") }
        lines += test("update saves the changes and redirects to the \(one)", "updateSavesTheChanges", update)
        lines += call(
            "let answer = try await submit(", "app", "showPath(\(id))",
            "[(\"_method\", \"patch\")] + fields(changed)", "&browser")
        lines += [
            "            #expect(answer.status == .seeOther)",
            "            #expect(answer.location == showPath(\(id)))",
        ]
        lines += SwiftLayout.layout(
            .call(
                "let stored = try await \(qualified).find(", [.text("\\.id"), .text(id), .text("on: db")], ")"
            ),
            indent: 12)
        lines += [
            "            var expected = changed",
            "            expected.createdAt = stored.createdAt",
            "            expected.updatedAt = stored.updatedAt",
            "            #expect(stored == expected)",
        ]
        lines += followed(notice: "updated")
        lines += endTest()

        lines += test(
            "destroy deletes the \(one) and redirects to the index", "destroyDeletesIt",
            [stored, create, "_ = try await get(app, showPath(\(id)), &browser)"])
        lines += call(
            "let answer = try await submit(", "app", "showPath(\(id))", "[(\"_method\", \"delete\")]",
            "&browser")
        lines += [
            "            #expect(answer.status == .seeOther)",
            "            #expect(answer.location == indexPath())",
            "            #expect(try await \(qualified).count(on: db) == 0)",
        ]
        lines += followed(notice: "destroyed")
        lines += endTest()

        lines += helpers()
        return Self.file(lines)
    }

    /// The end of the request tests' `withCleanApp`, which starts signed
    /// out.
    static let browserLines = [
        "            var browser = TestBrowser()",
        "            try await test(app, db, &browser)",
    ]

    /// What replaces ``browserLines`` when the routes are behind sign-in,
    /// with the helper `g auth` writes; the scaffold's printed step.
    static let signedInBrowserLines = [
        "            try await withSignedInBrowser(app, db) { browser in",
        "                try await test(app, db, &browser)",
        "            }",
    ]

    /// The request tests' helpers: the paths from the route, the app with
    /// an empty collection, the fields a form sends, and the browser's
    /// requests.
    private func helpers() -> [String] {
        var lines = [
            "    // MARK: Helpers",
            "",
            "    /// What a test reads from a response.",
            "    private struct Answer {",
            "        var status: HTTPStatus",
            "        var location: String?",
            "        var body: String",
            "    }",
            "",
            "    /// `\(route).path()`.",
            "    private func indexPath() -> String {",
            "        \(route).path().description",
            "    }",
            "",
            "    /// `\(route).newPath()`.",
            "    private func newPath() -> String {",
            "        \(route).newPath().description",
            "    }",
            "",
            "    /// `\(route).path(id)`.",
            "    private func showPath(_ id: ObjectID) -> String {",
            "        \(route).path(id).description",
            "    }",
            "",
            "    /// `\(route).editPath(id)`.",
            "    private func editPath(_ id: ObjectID) -> String {",
            "        \(route).editPath(id).description",
            "    }",
            "",
            "    /// Boots the app, empties `\(names.collection)`, and runs `test` with a new browser.",
            "    private func withCleanApp(",
            "        _ test: (Application, Database, inout TestBrowser) async throws -> Void",
            "    ) async throws {",
            "        try await withApp(configure: configure) { app in",
            "            let db = try #require(app.cumulus.database.current)",
            "            for record in try await \(qualified).all(on: db) {",
            "                try await record.delete(on: db)",
            "            }",
        ]
        lines += Self.browserLines
        lines += [
            "        }",
            "    }",
            "",
        ]
        lines += SwiftLayout.docComment(
            "The fields the \(names.lowerSingular) form sends for `record`, as a browser sends them: "
                + "a checked box as `1`, an unchecked one not at all.",
            indent: 4)
        lines.append("    private func fields(_ record: \(qualified)) -> [(String, String)] {")
        let pairs = fields.filter { $0.type != .bool }.map { ("\"\($0.name)\"", sentValue($0)) }
        let boxes = fields.filter { $0.type == .bool }
        if boxes.isEmpty {
            lines += pairList("return ", pairs)
        } else {
            lines += pairList("var pairs: [(String, String)] = ", pairs)
            lines += boxes.map { "        if record.\($0.name) { pairs.append((\"\($0.name)\", \"1\")) }" }
            lines.append("        return pairs")
        }
        lines += ["    }", ""]
        lines += [
            "    /// A GET with the browser's cookies; the browser takes in the answer.",
            "    private func get(_ app: Application, _ path: String, _ browser: inout TestBrowser) async throws -> Answer",
            "    {",
            "        try await send(app, .GET, path, headers: browser.headers, body: nil, &browser)",
            "    }",
            "",
            "    /// A URL-encoded POST with the browser's cookies and form token.",
            "    private func submit(",
            "        _ app: Application, _ path: String, _ fields: [(String, String)], _ browser: inout TestBrowser",
            "    ) async throws -> Answer {",
            "        let unreserved = CharacterSet(",
            "            charactersIn: \"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~\")",
            "        func encoded(_ text: String) -> String {",
            "            text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text",
            "        }",
            "        var headers = browser.headers",
            "        headers.replaceOrAdd(name: .contentType, value: \"application/x-www-form-urlencoded\")",
            "        let body = fields.map { encoded($0.0) + \"=\" + encoded($0.1) }.joined(separator: \"&\")",
            "        return try await send(app, .POST, path, headers: headers, body: ByteBuffer(string: body), &browser)",
            "    }",
            "",
            "    private func send(",
            "        _ app: Application, _ method: HTTPMethod, _ path: String, headers: HTTPHeaders, body: ByteBuffer?,",
            "        _ browser: inout TestBrowser",
            "    ) async throws -> Answer {",
            "        var answer: Answer?",
            "        try await app.testing().test(method, path, headers: headers, body: body) { response in",
            "            browser.absorb(response.headers, body: response.body)",
            "            answer = Answer(",
            "                status: response.status, location: response.headers.first(name: .location),",
            "                body: response.body.string)",
            "        }",
            "        return try #require(answer)",
            "    }",
            "}",
        ]
        return lines
    }

    /// The start of one request test, through `withCleanApp`, with `setup`
    /// as its first statements.
    private func test(_ title: String, _ function: String, _ setup: [String]) -> [String] {
        [
            "    @Test(\"\(title)\")", "    func \(function)() async throws {",
            "        try await withCleanApp { app, db, browser in",
        ]
            + setup.flatMap { statement(.text($0)) }
    }

    /// Following the redirect shows the notice.
    private func followed(notice verb: String) -> [String] {
        ["            let shown = try await get(app, try #require(answer.location), &browser)"]
            + call(
                "#expect(shown.body.contains(", "\"\(names.humanSingular) was successfully \(verb).\"",
                close: "))")
    }

    /// The end of one request test.
    private func endTest() -> [String] { ["        }", "    }", ""] }

    /// One statement inside a request test's closure.
    private func statement(_ expression: SwiftExpression) -> [String] {
        SwiftLayout.layout(expression, indent: 12)
    }

    /// A call statement inside a request test's closure, its arguments
    /// filled when it is too long.
    private func call(_ open: String, _ arguments: String..., close: String = ")") -> [String] {
        statement(.call(open, arguments.map { .text($0) }, close))
    }

    /// `prefix[` then one pair per line with a trailing comma, then `]`;
    /// none or one pair on one line, as swift-format keeps them. A pair too
    /// long for its line is split one element per line.
    private func pairList(_ prefix: String, _ pairs: [(String, String)]) -> [String] {
        let tuples = pairs.map { "(\($0.0), \($0.1))" }
        guard pairs.count > 1 else {
            return SwiftLayout.layout(.call(prefix + "[", tuples.map { .text($0) }, "]"), indent: 8)
        }
        var lines = ["        \(prefix)["]
        for (pair, tuple) in zip(pairs, tuples) {
            if ("            " + tuple + ",").count <= SwiftLayout.lineLength {
                lines.append("            \(tuple),")
            } else {
                lines += [
                    "            (", "                \(pair.0),", "                \(pair.1)",
                    "            ),",
                ]
            }
        }
        return lines + ["        ]"]
    }

    /// What `filled` sets a field to: the label for a string, 42, 1.5,
    /// true, `date` or a new id.
    private func filledValue(_ field: FieldSpec) -> String {
        switch field.type {
        case .string, .text: return "\"\(label(field))\""
        case .int: return "42"
        case .double: return "1.5"
        case .bool: return "true"
        case .datetime: return "date"
        case .references: return "ObjectID()"
        }
    }

    /// What the update test changes the first field to.
    private func changedValue(_ field: FieldSpec) -> String {
        switch field.type {
        case .string, .text: return "\"Changed\""
        case .int: return "43"
        case .double: return "2.5"
        case .bool: return "false"
        case .datetime: return "Date(timeIntervalSince1970: 1_767_409_445)"
        case .references: return "ObjectID()"
        }
    }

    /// How a browser sends a field's value: text as is, numbers through
    /// `String`, a date as `datetimeLocal`, a reference as hex; a nil
    /// optional as blank. `record` is the `fields` helper's parameter.
    private func sentValue(_ field: FieldSpec) -> String {
        let value = "record.\(field.name)"
        switch (field.type, field.isOptional) {
        case (.string, false), (.text, false): return value
        case (.string, true), (.text, true): return "\(value) ?? \"\""
        case (.int, false), (.double, false): return "String(\(value))"
        case (.int, true), (.double, true): return "\(value).map { String($0) } ?? \"\""
        case (.datetime, false): return "\(value).datetimeLocal"
        case (.datetime, true): return "\(value)?.datetimeLocal ?? \"\""
        case (.references, false): return "\(value).hexString"
        case (.references, true): return "\(value)?.hexString ?? \"\""
        case (.bool, _): return "\(value) ? \"1\" : \"\""
        }
    }

    // MARK: Form tests

    /// `Tests/AppTests/AdminPostsFormTests.swift`: the new and edit forms
    /// decode as `Draft` and give the record back; the error box shows; the
    /// delete form deletes (ADR 0028 decision 2).
    func formTests() -> String {
        let suite = GeneratorNames.humanize((names.namespace ?? "") + names.singular) + " forms"
        var lines = [
            "import CumulusTesting",
            "import Testing",
            "",
            "@testable import App",
            "",
        ]
        lines += SwiftLayout.docComment(
            "The \(names.lowerSingular) forms, rendered and read back as a browser would submit them "
                + "(ADR 0028 decision 2): a misspelt field name fails `decode` here, not in production. No "
                + "database.",
            indent: 0)
        lines += [
            "@Suite(\"\(suite)\")",
            "struct \(names.formTestsType) {",
        ]
        for (page, method) in [("new", "nil"), ("edit", "\"patch\"")] {
            lines += [
                "    @Test(\"the \(page) form decodes as Draft and gives the \(names.lowerSingular) back\")",
                "    func \(page)FormRoundTrips() throws {",
                "        let \(record) = \(qualified).filled",
            ]
            lines += SwiftLayout.layout(
                .call(
                    "let page = \(names.pageType(page))(",
                    [.text("\(variable): \(record)")]
                        + (page == "new" ? shownReferences(of: record) : []) + [.text("errors: []")],
                    ")"),
                indent: 8)
            lines += [
                "        let html = renderedPage(page)",
                "        let form = try RenderedForm(html, id: \"\(names.formID)\")",
                "        let draft = try form.decode(\(qualified).Draft.self)",
                "        #expect(form.unsetFields(of: draft).isEmpty)",
                "        #expect(form[\"authenticity_token\"] == \"test\")",
                "        #expect(form[\"_method\"] == \(method))",
                "        var saved = \(record)",
                "        saved.apply(draft)",
                "        #expect(saved == \(record))",
                "    }",
                "",
            ]
        }
        lines += [
            "    @Test(\"the new form shows its errors in the error box\")",
            "    func newFormShowsErrors() {",
        ]
        lines += SwiftLayout.layout(
            .call(
                "let page = \(names.pageType("new"))(",
                [.text("\(variable): .filled")]
                    + requiredReferences.map { .text("\($0.name): \"\"") }
                    + [.text("errors: [\"Something is wrong\"]")], ")"),
            indent: 8)
        lines += [
            "        let html = renderedPage(page)",
            "        #expect(html.contains(\"<li>Something is wrong</li>\"))",
            "    }",
            "",
        ]
        if !requiredReferences.isEmpty {
            lines += [
                "    @Test(\"the new form does not start with a made-up reference\")",
                "    func newFormStartsWithNoReference() throws {",
            ]
            lines += SwiftLayout.layout(
                .call(
                    "let page = \(names.pageType("new"))(",
                    [.text("\(variable): \(qualified)()")]
                        + requiredReferences.map { .text("\($0.name): \"\"") } + [.text("errors: []")],
                    ")"),
                indent: 8)
            lines += [
                "        let html = renderedPage(page)",
                "        let form = try RenderedForm(html, id: \"\(names.formID)\")",
            ]
            lines += requiredReferences.map { "        #expect(form[\"\($0.name)\"] == \"\")" }
            lines += ["    }", ""]
        }
        lines += [
            "    @Test(\"the delete form deletes the \(names.lowerSingular)\")",
            "    func deleteFormDeletes() throws {",
        ]
        lines += SwiftLayout.layout(
            .call("let page = \(names.pageType("show"))(", [.text("\(variable): .filled")], ")"), indent: 8)
        lines += [
            "        let html = renderedPage(page)",
            "        let form = try RenderedForm(html, id: \"\(names.deleteFormID)\")",
            "        #expect(form[\"_method\"] == \"delete\")",
            "        #expect(form[\"authenticity_token\"] == \"test\")",
            "    }",
            "}",
        ]
        return Self.file(lines)
    }

    /// Lines joined with a final newline.
    private static func file(_ lines: [String]) -> String {
        lines.joined(separator: "\n") + "\n"
    }
}
