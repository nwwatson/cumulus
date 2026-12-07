/// Writes `cumulus g controller`'s files (ADR 0033): a read-only
/// controller, its routes file, one page per action and one test file.
///
/// Rails analogue: the templates of `bin/rails generate controller`. The
/// divergences: the REST read roles (`index`, `new`, `show`, `edit`) become
/// one `Resources` and any other action a `Get`, in a routes file of their
/// own (#194); and write actions are refused, since a write needs a form and
/// a `Draft`, which is the scaffold's job.
struct ControllerEmitter {
    let names: GeneratorNames
    /// The actions, in the order typed.
    let actions: [String]

    /// The REST roles `Resources` serves for a read-only controller, in its
    /// initializer's order.
    static let resourceRoles = ["index", "new", "show", "edit"]

    /// The roles that take the member param.
    private static let memberRoles: Set<String> = ["show", "edit"]

    /// The actions `Resources` serves, in initializer order.
    var resourceActions: [String] { Self.resourceRoles.filter(actions.contains) }

    /// The actions served by a `Get`, in the order typed.
    var getActions: [String] { actions.filter { !Self.resourceRoles.contains($0) } }

    /// The statics the routes file declares, `Resources` first: what goes in
    /// `Routes.body`.
    var routeStatics: [String] {
        (resourceActions.isEmpty ? [] : [names.routeStatic]) + getActions.map(names.routeStatic(action:))
    }

    /// `app/controllers/admin/ReportsController.swift`.
    func controller() -> String {
        let outer = names.namespace == nil ? 0 : 4
        let pad = String(repeating: " ", count: outer)
        let bodyPad = String(repeating: " ", count: outer + 4)
        let innerPad = String(repeating: " ", count: outer + 8)
        let rails = (names.namespace.map { "\($0)::" } ?? "") + names.controllerType
        var lines = ["import CumulusCore", "import Vapor", ""]
        if let namespace = names.namespace { lines.append("extension \(namespace) {") }
        lines += SwiftLayout.docComment(
            "The \(names.lowerPlural) pages. Rails analogue: `\(rails)` from `bin/rails generate controller`.",
            indent: outer)
        lines.append("\(pad)struct \(names.controllerType): Controller {")
        for (index, action) in actions.enumerated() {
            if index > 0 { lines.append("") }
            let parameters =
                Self.memberRoles.contains(action) ? "_ req: Request, id: String" : "_ req: Request"
            lines += [
                "\(bodyPad)func \(action)(\(parameters)) async throws -> some AsyncResponseEncodable {",
                "\(innerPad)render(\(names.pageType(action))())",
                "\(bodyPad)}",
            ]
        }
        lines.append("\(pad)}")
        if names.namespace != nil { lines.append("}") }
        return Self.file(lines)
    }

    /// `app/config/admin_reports_routes.swift`: one `Resources` for the REST
    /// read roles, one `Get` per other action.
    func routes() -> String {
        var lines = ["import CumulusCore", "", "extension Routes {"]
        var declarations: [[String]] = []
        if !resourceActions.isEmpty {
            let only = resourceActions.map { ":" + $0 }.joined(separator: ", ")
            let resources = "resources :\(names.pluralSnake), only: [\(only)]"
            let rails = names.namespaceSnake.map { "namespace :\($0) do \(resources) end" } ?? resources
            var arguments = names.namespaceSnake.map { ["in: Namespace(\"\($0)\")"] } ?? []
            arguments += resourceActions.map { "\($0): \(names.qualifiedController).\($0)" }
            declarations.append(
                SwiftLayout.docComment("`/\(names.urlPath)`. Rails analogue: `\(rails)`.", indent: 4)
                    + SwiftLayout.callPerLine(
                        "static let \(names.routeStatic) = Resources(", arguments, close: ")", indent: 4))
        }
        for action in getActions {
            let path = "\(names.urlPath)/\(action)"
            declarations.append(
                SwiftLayout.docComment("`/\(path)`. Rails analogue: `get \"\(path)\"`.", indent: 4)
                    + SwiftLayout.layout(
                        .call(
                            "static let \(names.routeStatic(action: action)) = Get(",
                            [.text("\"\(path)\""), .text("\(names.qualifiedController).\(action)")], ")"),
                        indent: 4))
        }
        lines += declarations.joined(separator: [""])
        lines.append("}")
        return Self.file(lines)
    }

    /// `app/views/admin/reports/<action>.html`: Rails' placeholder page.
    func page(_ action: String) -> String {
        Self.file([
            "@template()",
            "<h1>\(names.plural)#\(action)</h1>",
            "<p>Find me in \(names.pagePath(action))</p>",
        ])
    }

    /// `Tests/AppTests/AdminReportsControllerTests.swift`: GETs each page and
    /// expects 200 and its heading. `show` and `edit` are requested with id
    /// `1`.
    func tests() -> String {
        let rails = (names.namespace.map { "\($0)::" } ?? "") + names.plural
        var lines = [
            "import Testing",
            "import Vapor",
            "import VaporTesting",
            "",
            "@testable import App",
            "",
        ]
        lines += SwiftLayout.docComment(
            "GETs each page `cumulus g controller` generated for `\(rails)`. Booting through `configure` "
                + "connects to the database, so these need the test database (`CUMULUS_TEST_MONGO_URL`).",
            indent: 0)
        lines += ["@Suite(\"\(rails) controller\")", "struct \(names.controllerTestsType) {"]
        for (index, action) in actions.enumerated() {
            if index > 0 { lines.append("") }
            lines += [
                "    @Test(\"GET \(action) renders its page\")",
                "    func get\(GeneratorNames.upperFirst(action))() async throws {",
                "        try await withApp(configure: configure) { app in",
            ]
            lines += SwiftLayout.layout(.text("let path = \(pathExpression(action)).description"), indent: 12)
            lines += [
                "            try await app.testing().test(.GET, path) { response in",
                "                #expect(response.status == .ok)",
                "                #expect(response.body.string.contains(\"<h1>\(names.plural)#\(action)</h1>\"))",
                "            }",
                "        }",
                "    }",
            ]
        }
        lines.append("}")
        return Self.file(lines)
    }

    /// The route value's path for `action`.
    private func pathExpression(_ action: String) -> String {
        let route = "Routes.\(names.routeStatic)"
        switch action {
        case "index": return "\(route).path()"
        case "new": return "\(route).newPath()"
        case "show": return "\(route).path(\"1\")"
        case "edit": return "\(route).editPath(\"1\")"
        default: return "Routes.\(names.routeStatic(action: action)).path()"
        }
    }

    private static func file(_ lines: [String]) -> String {
        lines.joined(separator: "\n") + "\n"
    }
}
