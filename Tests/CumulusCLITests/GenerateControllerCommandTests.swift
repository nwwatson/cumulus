import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g controller` (ADR 0033).
@Suite("cumulus g controller")
struct GenerateControllerCommandTests {
    @Test("Admin::Posts and admin/posts plan the same files")
    func bothSpellingsPlanTheSameFiles() throws {
        let colons = try GenerateController.files(try Self.emitter(["Admin::Posts", "index", "about"]))
        let slash = try GenerateController.files(try Self.emitter(["admin/posts", "index", "about"]))
        #expect(colons == slash)
        #expect(
            colons.map(\.path) == [
                "app/controllers/admin/Admin.swift",
                "app/controllers/admin/AdminPostsController.swift",
                "app/config/admin_posts_routes.swift",
                "app/views/admin/posts/index.html",
                "app/views/admin/posts/about.html",
                "Tests/AppTests/AdminPostsControllerTests.swift",
            ])
    }

    @Test("a namespaced controller's file carries the namespace; one without keeps its name")
    func controllerFileNames() throws {
        let admin = try GenerateController.files(try Self.emitter(["Admin::Pages", "index"]))
        #expect(admin.contains { $0.path == "app/controllers/admin/AdminPagesController.swift" })
        let plain = try GenerateController.files(try Self.emitter(["Reports", "show"]))
        #expect(plain.contains { $0.path == "app/controllers/ReportsController.swift" })
    }

    @Test("REST read roles become one Resources in initializer order; any other name a Get")
    func routes() throws {
        let emitter = try Self.emitter(["Admin::Reports", "edit", "about", "show", "index", "new"])
        let routes = emitter.routes()
        let roles = ["in:", "index:", "new:", "show:", "edit:"].compactMap {
            routes.range(of: $0)?.lowerBound
        }
        #expect(roles.count == 5)
        #expect(roles == roles.sorted())
        #expect(
            routes.contains(
                #"static let adminReportsAbout = Get("admin/reports/about", Admin.ReportsController.about)"#))
        #expect(emitter.routeStatics == ["adminReports", "adminReportsAbout"])
    }

    @Test("only non-REST actions give no Resources")
    func onlyGets() throws {
        let emitter = try Self.emitter(["Reports", "about", "faq"])
        #expect(!emitter.routes().contains("Resources("))
        #expect(emitter.routeStatics == ["reportsAbout", "reportsFaq"])
        #expect(
            try GenerateController.files(emitter).first?.path == "app/controllers/ReportsController.swift")
    }

    @Test("a write action is a usage error naming the scaffold", arguments: ["create", "update", "destroy"])
    func writeActionsAreRefused(action: String) {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "controller", "Admin::Posts", "index", action])
            Issue.record("\(action) was accepted")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("cumulus g scaffold"))
        }
    }

    @Test("no action, a nested namespace and a bad action name are usage errors")
    func otherUsageErrors() {
        for arguments in [
            ["Admin::Posts"], ["admin/blog/posts", "index"], ["Posts", "Index"], ["Posts", "a-b"],
        ] {
            do {
                _ = try CumulusCLI.parseAsRoot(["g", "controller"] + arguments)
                Issue.record("\(arguments) was accepted")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .validationFailure, "\(arguments)")
            }
        }
    }

    @Test("the printed step lists each route static")
    func printedStep() throws {
        let emitter = try Self.emitter(["Admin::Reports", "index", "about"])
        #expect(
            GenerateController.steps(emitter) == [
                "In app/config/routes.swift, add inside `body`:\n\n        adminReports\n        adminReportsAbout"
            ])
    }

    @Test("writes Admin::Reports into an app, matching the golden")
    func matchesTheGolden() throws {
        try GeneratorTestSupport.withApp { app in
            let arguments = ["Admin::Reports", "index", "show", "edit", "about"]
            let emitter = try Self.emitter(arguments)
            let files = try GenerateController.files(emitter)
            try GeneratorTestSupport.runCommand(["g", "controller"] + arguments + ["--directory", app.path])
            for file in files {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
            let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
            try GeneratorTestSupport.expectGolden(
                "controller-admin-reports", files: files,
                stdout: GeneratedFileWriter.report(outcomes, steps: GenerateController.steps(emitter)))
        }
    }

    /// The emitter for the arguments after `g controller`.
    private static func emitter(_ arguments: [String]) throws -> ControllerEmitter {
        try #require(CumulusCLI.parseAsRoot(["g", "controller"] + arguments) as? GenerateController).parsed()
    }
}
