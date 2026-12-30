import ArgumentParser
import CumulusData
import CumulusQueue
import CumulusTestSubprocess
import CumulusTesting
import Foundation
import MongoKitten
import Testing

@testable import cumulus_cli

/// The generated-tree table from `docs/plans/issue-12.md`, the only single
/// source of truth for "every file the generator ships" —
/// `generatesTheTree` enforces it against `Sources/cumulus/AppTemplate/**`
/// in both directions, so a template file added without a matching entry
/// here fails the test.
private let generatedTree: [String] = [
    "Package.swift",
    "README.md",
    "AGENTS.md",
    "CLAUDE.md",
    ".gitignore",
    ".env.example",
    ".swift-format",
    ".dockerignore",
    ".github/workflows/ci.yml",
    "Dockerfile",
    "compose.yaml",
    "bin/setup",
    "bin/check",
    "bin/docker-entrypoint",
    "bin/docker-healthcheck",
    "app/Entrypoint.swift",
    "app/config/configure.swift",
    "app/config/routes.swift",
    "app/config/importmap.swift",
    "app/config/seeds.swift",
    "app/javascript/application.js",
    "app/javascript/controllers/application.js",
    "app/javascript/controllers/index.js",
    "vendor/javascript/turbo.min.js",
    "vendor/javascript/stimulus.min.js",
    "vendor/javascript/stimulus-loading.js",
    "vendor/README.md",
    "vendor/THIRD_PARTY_NOTICES.md",
    "app/controllers/PagesController.swift",
    "app/controllers/HealthController.swift",
    "app/models/Note.swift",
    "app/models/Author.swift",
    "app/views/layouts/application.html",
    "app/views/components/greeting.html",
    "app/views/pages/home.html",
    "app/assets/tailwind/application.css",
    "app/assets/builds/.keep",
    "public/.keep",
    "public/robots.txt",
    "public/404.html",
    "public/422.html",
    "public/500.html",
    "Tests/AppTests/AppTests.swift",
]

/// A listener on 127.0.0.1 and a free port. A background thread accepts one
/// connection, reads the request up to the blank line, writes `response` and
/// closes. POSIX sockets only: the test target takes no NIO dependency.
private final class OneShotServer: @unchecked Sendable {
    // @unchecked: `received` is written by the accept thread and read by the
    // test only after `done` is signalled; `lock` guards both accesses.
    private let lock = NSLock()
    private var received = ""
    private let done = DispatchSemaphore(value: 0)
    private var descriptor: Int32
    let port: UInt16

    struct SocketError: Error { let call: String }

    init(response: String) throws {
        #if canImport(Glibc)
            let stream = Int32(SOCK_STREAM.rawValue)
        #else
            let stream = SOCK_STREAM
        #endif
        let fd = socket(AF_INET, stream, 0)
        guard fd >= 0 else { throw SocketError(call: "socket") }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 1) == 0 else {
            Foundation.close(fd)
            throw SocketError(call: "bind/listen")
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else {
            Foundation.close(fd)
            throw SocketError(call: "getsockname")
        }
        descriptor = fd
        port = UInt16(bigEndian: address.sin_port)
        guard !response.isEmpty else { return }
        let listener = fd
        let thread = Thread { [self] in
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else {
                done.signal()
                return
            }
            var request = Data()
            var byte = [UInt8](repeating: 0, count: 1024)
            while !request.suffix(4).elementsEqual([13, 10, 13, 10]) {
                let count = read(connection, &byte, byte.count)
                if count <= 0 { break }
                request.append(contentsOf: byte[0..<count])
            }
            lock.lock()
            received = String(decoding: request, as: UTF8.self)
            lock.unlock()
            let bytes = Array(response.utf8)
            _ = write(connection, bytes, bytes.count)
            Foundation.close(connection)
            done.signal()
        }
        thread.start()
    }

    /// The request the client sent, once the connection has been served.
    func request() -> String {
        _ = done.wait(timeout: .now() + 10)
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    func close() {
        if descriptor >= 0 { Foundation.close(descriptor) }
        descriptor = -1
    }

    deinit { close() }
}

@Suite("cumulus new")
struct NewCommandTests {
    /// Tailwind's reset leaves fields without borders and buttons and links
    /// looking like text, so a new app puts a plain look back (clean machine
    /// test, 2026-12-28).
    @Test("the Tailwind stylesheet gives unstyled elements a look, in the base layer")
    func tailwindBaseStyles() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let css = try String(
                contentsOf: destination.appendingPathComponent("app/assets/tailwind/application.css"),
                encoding: .utf8)
            #expect(css.hasPrefix("@import \"tailwindcss\";\n"))
            // In the base layer, or a Tailwind class on an element would lose.
            let layer = try #require(css.range(of: "@layer base {"))
            let rules = css[layer.upperBound...]
            for selector in ["h1 {", "a {", "ul {", "input:not(", "textarea {", "button,"] {
                #expect(rules.contains("\n  \(selector)"), "no rule for \(selector)")
            }
        }
    }

    @Test("generates the tree")
    func generatesTheTree() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination,
                appName: "hello",
                cumulusDependency: .path("../cumulus")
            )

            let created = try generator.generate()

            let files = created.filter { path in
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(
                    atPath: destination.appendingPathComponent(path).path, isDirectory: &isDirectory)
                return exists && !isDirectory.boolValue
            }
            let diff = Set(files).symmetricDifference(generatedTree)
            #expect(Set(files) == Set(generatedTree), "symmetric difference: \(diff)")
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/setup").path))
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/check").path))
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/docker-entrypoint").path))
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/docker-healthcheck").path))
        }
    }

    @Test("skips build and IDE artifacts planted in the template")
    func skipsArtifactsPlantedInTheTemplate() throws {
        try Self.withTemporaryDirectory { directory in
            let fileManager = FileManager.default
            let template = directory.appendingPathComponent("template")
            try fileManager.copyItem(at: try AppGenerator.templateRoot(), to: template)
            for planted in [
                ".build/index-build/x", ".swiftpm/xcode/package.xcworkspace/y",
                ".DS_Store", "app/views/.DS_Store",
            ] {
                let url = template.appendingPathComponent(planted)
                try fileManager.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("junk".utf8).write(to: url)
            }

            let destination = directory.appendingPathComponent("hello")
            let created = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate(from: template)

            let files = created.filter { path in
                var isDirectory: ObjCBool = false
                let exists = fileManager.fileExists(
                    atPath: destination.appendingPathComponent(path).path, isDirectory: &isDirectory)
                return exists && !isDirectory.boolValue
            }
            let diff = Set(files).symmetricDifference(generatedTree)
            #expect(Set(files) == Set(generatedTree), "symmetric difference: \(diff)")
            #expect(!created.contains(where: AppGenerator.isExcludedTemplateEntry))
            for absent in [".build", ".swiftpm", ".DS_Store", "app/views/.DS_Store"] {
                #expect(
                    !fileManager.fileExists(atPath: destination.appendingPathComponent(absent).path),
                    "\(absent) was generated")
            }

            let gitignore = try String(
                contentsOf: destination.appendingPathComponent(".gitignore"), encoding: .utf8)
            let lines = Set(gitignore.split(separator: "\n").map(String.init))
            for name in AppGenerator.excludedTemplateEntryNames {
                #expect(
                    lines.contains(name) || lines.contains(name + "/"),
                    "generated .gitignore does not list \(name)")
            }
        }
    }

    @Test(
        "excludes artifacts by exact component",
        arguments: [
            (".build", true), (".build/index-build/x", true), (".swiftpm", true),
            (".swiftpm/xcode/y", true), (".DS_Store", true), ("app/views/.DS_Store", true),
            (".gitignore", false), (".dockerignore", false), (".env.example", false),
            (".swift-format", false), (".github", false), (".github/workflows/ci.yml", false),
            ("app/assets/builds/.keep", false), ("public/.keep", false), ("Package.swift", false),
            (".buildkite/x", false), ("app/build/x", false), (".DS_Store.swift", false),
        ])
    func excludesArtifactsByExactComponent(path: String, expected: Bool) {
        #expect(AppGenerator.isExcludedTemplateEntry(path) == expected)
    }

    @Test("no shipped template file is excluded")
    func noShippedFileIsExcluded() {
        #expect(!generatedTree.contains(where: AppGenerator.isExcludedTemplateEntry))
    }

    @Test("substitutes every placeholder")
    func substitutesEveryPlaceholder() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination,
                appName: "hello",
                cumulusDependency: .path("../cumulus")
            )

            let created = try generator.generate()

            for path in created {
                let url = destination.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                let contents = try String(contentsOf: url, encoding: .utf8)
                #expect(!contents.contains("__APP_NAME__"), "\(path) still contains __APP_NAME__")
                #expect(!contents.contains("__CUMULUS_PATH__"), "\(path) still contains __CUMULUS_PATH__")
                #expect(
                    !contents.contains("__CUMULUS_CHECKOUT__"),
                    "\(path) still contains __CUMULUS_CHECKOUT__")
                #expect(!contents.contains("__DATABASE_NAME__"), "\(path) still contains __DATABASE_NAME__")
            }

            let package = try String(
                contentsOf: destination.appendingPathComponent("Package.swift"), encoding: .utf8)
            #expect(package.contains(#"name: "hello""#))
            #expect(package.contains(#".package(name: "cumulus", path: "../cumulus")"#))

            let envExample = try String(
                contentsOf: destination.appendingPathComponent(".env.example"), encoding: .utf8)
            #expect(envExample.contains("MONGO_URL=mongodb://localhost:27017/hello_development"))
            #expect(envExample.contains("# SECRET_KEY_BASE="))
            #expect(!envExample.split(separator: "\n").contains { $0.hasPrefix("SECRET_KEY_BASE=") })
            let gitignore = try String(
                contentsOf: destination.appendingPathComponent(".gitignore"), encoding: .utf8)
            #expect(gitignore.contains("!.env.example"))
            let compose = try String(
                contentsOf: destination.appendingPathComponent("compose.yaml"), encoding: .utf8)
            #expect(compose.contains("mongodb://mongo:27017/hello_production"))
        }
    }

    /// ADR 0028 decision 2: the app's tests link CumulusTesting for
    /// `RenderedForm`; the `App` target does not.
    @Test("AppTests links the CumulusTesting product")
    func appTestsLinksCumulusTesting() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()
            let package = try String(
                contentsOf: destination.appendingPathComponent("Package.swift"), encoding: .utf8)
            let testTarget = try #require(package.range(of: #"name: "AppTests""#))
            let product = #".product(name: "CumulusTesting", package: "cumulus")"#
            #expect(package[testTarget.upperBound...].contains(product))
            #expect(!package[..<testTarget.lowerBound].contains(product))
        }
    }

    /// ADR 0032's follow-up: the layout gives Turbo and `fetch` the form
    /// token. Auth stays opt-in: `cumulus new` writes none of the files
    /// `cumulus g auth` does (#212).
    @Test("the layout emits the csrf meta tags; no auth file is generated")
    func layoutEmitsTheCSRFMetaTagsAndNoAuthFile() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let created = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let layout = try String(
                contentsOf: destination.appendingPathComponent("app/views/layouts/application.html"),
                encoding: .utf8)
            #expect(layout.contains("    { context.csrfMetaTags }\n"))
            #expect(Set(generatedTree).isDisjoint(with: generatedAuthFiles))
            #expect(Set(created).isDisjoint(with: generatedAuthFiles))
        }
    }

    /// The zero-downtime rule (#106): a generated startup path — `bin/setup`
    /// and #119's container entrypoint — runs plain `db prepare`, because
    /// two app versions share the database during a deploy. Scans every
    /// generated file, so a new one is covered the day it is added. The one
    /// exception is the README's "When `db prepare` fails at start" section
    /// (#257): it names `--force` as an instruction for a person, not a
    /// startup path, and is cut out of the README before the scan. The cut
    /// ends at the next heading of either level, so a later subsection is
    /// scanned; the README test pins that `--force` appears nowhere else.
    @Test("generated files never pass --prune or --force")
    func generatedFilesNeverPassPruneOrForce() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            let created = try generator.generate()

            var scanned = 0
            for path in created {
                let url = destination.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                var contents = try String(contentsOf: url, encoding: .utf8)
                if path == "README.md" {
                    contents.removeSubrange(try Self.failureSection(in: contents))
                }
                #expect(!contents.contains("--prune"), "\(path) passes --prune")
                #expect(!contents.contains("--force"), "\(path) passes --force")
                scanned += 1
            }
            #expect(scanned == generatedTree.count)

            // Positive controls: the scan is looking at files that do run
            // `db prepare` and register the models it reads.
            let setup = try String(
                contentsOf: destination.appendingPathComponent("bin/setup"), encoding: .utf8)
            #expect(setup.contains("swift run App db prepare"))
            let entrypoint = try String(
                contentsOf: destination.appendingPathComponent("bin/docker-entrypoint"), encoding: .utf8)
            #expect(entrypoint.contains("./App db prepare"))
            let configure = try String(
                contentsOf: destination.appendingPathComponent("app/config/configure.swift"), encoding: .utf8)
            #expect(configure.contains("app.cumulus.models = [Note.self]"))
        }
    }

    private static let failureHeading = "### When `db prepare` fails at start"

    private struct FailureSectionMissing: Error {}

    /// The range of the README's failure section: from its heading to the
    /// nearer of the next `## ` and `### ` heading, or the end of the text.
    /// A `####` heading belongs to the section.
    private static func failureSection(in readme: String) throws -> Range<String.Index> {
        guard let heading = readme.range(of: failureHeading + "\n") else {
            throw FailureSectionMissing()
        }
        let rest = readme[heading.upperBound...]
        let ends = ["\n## ", "\n### "].compactMap { rest.range(of: $0)?.lowerBound }
        return heading.lowerBound..<(ends.min() ?? rest.endIndex)
    }

    @Test("the failure-section cut stops at the next heading of either level")
    func failureSectionStopsAtTheNextHeading() throws {
        let heading = Self.failureHeading
        let subsection = "\(heading)\nbody\n### Later\nlater --force\n\n## JavaScript\n"
        let cut = try Self.failureSection(in: subsection)
        var outside = subsection
        outside.removeSubrange(cut)
        #expect(outside.contains("### Later"))
        #expect(outside.contains("later --force"))

        let inner = "\(heading)\nbody\n#### Detail\ninner\n\n## JavaScript\n"
        var rest = inner
        rest.removeSubrange(try Self.failureSection(in: inner))
        #expect(!rest.contains("inner"))
        #expect(rest.contains("## JavaScript"))

        #expect(throws: (any Error).self) {
            try Self.failureSection(in: "no heading here\n## JavaScript\n")
        }
    }

    /// The README's account of a failed `db prepare` at container start
    /// (#257): what happens, why a detached deploy hides it, how to check
    /// and how to recover. Pinned by content, not by wording.
    @Test("the README says what a failed db prepare at start looks like")
    func readmeSaysWhatAFailedPrepareLooksLike() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let readme = try String(
                contentsOf: destination.appendingPathComponent("README.md"), encoding: .utf8)

            let heading = try #require(readme.range(of: Self.failureHeading + "\n"))
            let deploy = try #require(readme.range(of: "\n## Deploy\n"))
            let javascript = try #require(readme.range(of: "\n## JavaScript\n"))
            #expect(deploy.upperBound <= heading.lowerBound)
            #expect(heading.upperBound <= javascript.lowerBound)

            let cut = try Self.failureSection(in: readme)
            let section = String(readme[cut])
            let outside = String(readme[..<cut.lowerBound]) + String(readme[cut.upperBound...])
            let tls = try #require(readme.range(of: "does not terminate TLS"))
            #expect(tls.upperBound <= heading.lowerBound)

            for pin in [
                "docker compose up -d", "docker compose up -d --wait",
                "docker compose ps -a", "docker compose logs app",
                "docker compose run --rm app ./App db prepare --check",
                "docker compose run --rm app ./App db prepare --force",
                "/up", "set -e", "healthcheck", "docs/cli/db-prepare-output.md",
                "How `--force` replaces an index", "hello_production",
                "exited (1)", "bin/docker-healthcheck", "is unhealthy", "start_period",
            ] {
                #expect(section.contains(pin), "the section lacks \(pin)")
            }
            // The caveat's words (#275): `--wait` is reliable now.
            for gone in [
                "has no `healthcheck`", "not instead of it", "passes `--wait`", "however long",
            ] {
                #expect(!readme.contains(gone), "the README still says \(gone)")
            }
            // Detached is pinned separately from the `--wait` form.
            let detached = section.components(separatedBy: "docker compose up -d").count
            let waiting = section.components(separatedBy: "docker compose up -d --wait").count
            #expect(detached > waiting)

            #expect(!section.contains("--prune"))
            #expect(!section.contains("--force-recreate"))
            #expect(!outside.contains("--force"))

            for pin in ["rerun with --force", "fix the models", "Per-index lines"] {
                #expect(section.contains(pin), "the section lacks \(pin)")
            }
            for absent in ["-f compose.yaml", "docker build", "TLS"] {
                #expect(!section.contains(absent), "the section holds \(absent)")
            }
            for pin in [
                "docker build --build-context cumulus=", "compose.override.yaml",
                "does not terminate TLS", "docker compose up -d --wait", "start_period",
                "is unhealthy", "--wait-timeout", "503 from the start", "do not count",
            ] {
                #expect(outside.contains(pin), "outside the section lacks \(pin)")
            }
            // The lines that state the `--wait` budget stay wrapped at 78.
            let deployText = String(readme[deploy.upperBound..<javascript.lowerBound])
            for line in deployText.split(separator: "\n", omittingEmptySubsequences: false)
            where line.contains("start_period") || line.contains("is unhealthy")
                || line.contains("MongoDB is down")
            {
                #expect(line.count <= 78, "over 78 columns: \(line)")
            }
            #expect(readme.contains("never drops anything"))
        }
    }

    /// Where the form token starts and what skips it (#302, ADR 0041
    /// decisions 3 and 4, ADR 0044's `PostRoute`). The generated app has no form, so the README is
    /// where a developer learns the rule.
    @Test("the README says where the form token starts")
    func readmeSaysWhereTheFormTokenStarts() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let readme = try String(
                contentsOf: destination.appendingPathComponent("README.md"), encoding: .utf8)

            let routes = try #require(readme.range(of: "\n## Routes\n"))
            let forms = try #require(readme.range(of: "\n## Forms\n"))
            let run = try #require(readme.range(of: "\n## Run\n"))
            #expect(routes.upperBound <= forms.lowerBound)
            #expect(forms.upperBound <= run.lowerBound)

            let routesSection = String(readme[routes.upperBound..<forms.lowerBound])
            #expect(routesSection.contains("formToken: .skip"))

            let section = String(readme[forms.upperBound..<run.lowerBound])
            for pin in [
                "Group(before: StartFormToken()) {", "Group(formToken: .skip) {",
                "{ context.csrfTokenField }", "{ context.csrfMetaTags }",
                "try app.cumulus.secrets.configure()", "SECRET_KEY_BASE", "form_token", "TestBrowser", "422",
                "PostRoute(\"unsubscribe\", UnsubscribesController.create)", "data-turbo=\"false\"",
                "RFC 8058",
            ] {
                #expect(section.contains(pin), "the Forms section lacks \(pin)")
            }
        }
    }

    /// The README points at a section of the CLI doc; the pointer must
    /// not go stale.
    @Test("the README's doc pointer names a section that exists")
    func readmeDocPointerNamesASectionThatExists() throws {
        let doc = try String(
            contentsOf: Self.repoRoot.appendingPathComponent("docs/cli/db-prepare-output.md"),
            encoding: .utf8)
        let lines = Set(doc.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        #expect(lines.contains("## How `--force` replaces an index"))
        #expect(lines.contains("## Container start"))
        #expect(lines.contains("## Per-index lines"))
        #expect(doc.contains("rerun with --force to drop and recreate"))
        #expect(doc.contains("fix the models (no flag resolves it)"))
        #expect(!doc.contains("has no entrypoint yet"))
        #expect(!doc.contains("the generated compose file has none"))
    }

    /// Seeds (#127, ADR 0025 §5): `bin/setup` seeds after preparing, the
    /// generated `configure` registers the empty function, and no
    /// production path — the Dockerfile or the container entrypoint — ever
    /// runs `db seed`.
    @Test("bin/setup seeds after db prepare; the image never seeds")
    func setupSeedsAndTheImageNeverDoes() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let setup = try read("bin/setup")
            let prepare = try #require(setup.range(of: "swift run App db prepare"))
            let seed = try #require(setup.range(of: "swift run App db seed"))
            #expect(prepare.upperBound <= seed.lowerBound)
            #expect(!setup.contains("--allow-production"))

            #expect(try read("app/config/configure.swift").contains("app.cumulus.seeds = seeds"))
            let seeds = try read("app/config/seeds.swift")
            #expect(seeds.contains("@Sendable func seeds(_ app: Application, _ db: Database) async throws"))

            for path in ["Dockerfile", "bin/docker-entrypoint"] {
                let contents = try read(path)
                #expect(!contents.contains("db seed"), "\(path) runs db seed")
                #expect(!contents.contains("--allow-production"), "\(path) passes --allow-production")
            }
        }
    }

    /// Runs only the Tailwind step of the generated `bin/setup`: the rest of
    /// the script builds and tests the app (#664).
    @Test(
        "bin/setup says whether a usable Tailwind was found",
        arguments: [
            ("echo; echo 'tailwindcss v3.4.19'", "is Tailwind 3.4.19; this app needs Tailwind 4"),
            ("echo '≈ tailwindcss v4.1.18'", "Tailwind 4.1.18 found at ./bin/tailwindcss."),
            ("exit 1", "could not read the version of ./bin/tailwindcss"),
            (nil, "no tailwindcss found in bin/ or on PATH"),
        ] as [(String?, String)])
    func setupReportsTailwind(binary: String?, expected: String) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-setup-tailwind-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("hello")
        _ = try AppGenerator(
            destination: app, appName: "hello", cumulusDependency: .path("../cumulus")
        ).generate()
        if let binary {
            try await TestScript.write(
                "#!/bin/sh\n\(binary)\n", to: app.appendingPathComponent("bin/tailwindcss"))
        }

        // Only the system tools: a developer's own tailwindcss stays out.
        let (status, output) = try await Self.runSetupStep(
            of: app, from: "Checking Tailwind", to: "Running the verification gate",
            environment: ["PATH": "/usr/bin:/bin"])
        #expect(status == 0)
        #expect(output.contains(expected), "\(output)")
    }

    /// Runs only the MongoDB step, with a `mongosh` that records its first
    /// argument, the address, and fails.
    @Test(
        "bin/setup pings MONGO_URL from the environment, then .env, then the default, and never prints a password",
        arguments: [
            (
                "mongodb://app:s3cret@db.example:27018/blog?tls=true", nil,
                "mongodb://app:s3cret@db.example:27018/blog?tls=true", "at db.example:27018 "
            ),
            (
                nil, "# MONGO_URL=mongodb://no\nMONGO_URL=\"mongodb+srv://u:s3cret@env.example/blog\"\n",
                "mongodb+srv://u:s3cret@env.example/blog", "at env.example "
            ),
            ("mongodb://shell:1/a", "MONGO_URL=mongodb://file:2/b\n", "mongodb://shell:1/a", "at shell:1 "),
            (nil, nil, "mongodb://localhost:27017/hello_development", "at localhost:27017 "),
        ] as [(String?, String?, String, String)])
    func setupChecksTheAppsDatabase(
        variable: String?, envFile: String?, pinged: String, expected: String
    ) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-setup-mongo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("hello")
        _ = try AppGenerator(
            destination: app, appName: "hello", cumulusDependency: .path("../cumulus")
        ).generate()
        let tools = directory.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try await TestScript.write(
            "#!/bin/sh\nprintf '%s' \"$1\" > pinged\nexit 1\n", to: tools.appendingPathComponent("mongosh"))
        if let envFile {
            try Data(envFile.utf8).write(to: app.appendingPathComponent(".env"))
        }
        var environment = ["PATH": "\(tools.path):/usr/bin:/bin"]
        environment["MONGO_URL"] = variable

        let (status, output) = try await Self.runSetupStep(
            of: app, from: "Checking MongoDB", to: "Checking Tailwind", environment: environment)
        #expect(status == 0)
        #expect(output.contains(expected), "\(output)")
        #expect(!output.contains("s3cret"), "\(output)")
        #expect(try String(contentsOf: app.appendingPathComponent("pinged"), encoding: .utf8) == pinged)
    }

    /// Runs the part of the app's `bin/setup` between two `== … ==` lines,
    /// so a test need not run the full gate.
    private static func runSetupStep(
        of app: URL, from first: String, to next: String, environment: [String: String]
    ) async throws -> (Int32, String) {
        let setup = try String(contentsOf: app.appendingPathComponent("bin/setup"), encoding: .utf8)
        let start = try #require(setup.range(of: "echo \"== \(first) ==\"")).lowerBound
        let end = try #require(setup.range(of: "echo \"== \(next) ==\"")).lowerBound
        let step = "set -euo pipefail\n" + setup[start..<end]
        return try await onBlockingThread { () -> (Int32, String) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", step]
            process.currentDirectoryURL = app
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            var data = Data()
            let status = try runToCompletion(process) {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
            }
            return (status, String(decoding: data, as: UTF8.self))
        }
    }

    @Test("`cumulus new` ends with the commands to run next, quoting a path that needs it")
    func newPrintsTheNextSteps() {
        let steps = New.nextSteps(path: "code/hello")
        #expect(steps.contains("  cd code/hello\n  bin/setup "), "\(steps)")
        #expect(steps.contains("\n  cumulus dev "), "\(steps)")
        #expect(New.nextSteps(path: "my code/it's").contains(#"  cd 'my code/it'\''s'"# + "\n"))
    }

    @Test("vendored JavaScript is copied byte for byte")
    func vendoredJavaScriptIsCopiedByteForByte() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            // The notes sit beside `vendor/javascript/`, not in it: a file there
            // is an asset and would ship as public/assets/README-<digest>.md.
            #expect(
                !FileManager.default.fileExists(
                    atPath: destination.appendingPathComponent("vendor/javascript/README.md").path))

            for file in ["turbo.min.js", "stimulus.min.js", "stimulus-loading.js"] {
                let generated = try Data(
                    contentsOf: destination.appendingPathComponent("vendor/javascript/" + file))
                let template = try Data(
                    contentsOf: try AppGenerator.templateRoot().appendingPathComponent(
                        "vendor/javascript/" + file))
                #expect(!generated.isEmpty)
                #expect(generated == template, "\(file)")
            }
        }
    }

    /// Ties the README's trailing-newline claim to the bytes generated apps
    /// receive (the test above proves those equal the template's).
    @Test("vendored JavaScript ends with one newline, as vendor/README.md says")
    func vendoredJavaScriptEndsWithOneNewline() throws {
        let root = try AppGenerator.templateRoot()
        for file in ["turbo.min.js", "stimulus.min.js", "stimulus-loading.js"] {
            let bytes = Array(try Data(contentsOf: root.appendingPathComponent("vendor/javascript/" + file)))
            #expect(bytes.count >= 2, "\(file)")
            #expect(bytes.last == 0x0A, "\(file)")
            #expect(bytes.dropLast().last != 0x0A, "\(file)")
        }
        let readme = try String(contentsOf: root.appendingPathComponent("vendor/README.md"), encoding: .utf8)
        #expect(readme.contains("exactly one newline"))
    }

    /// Fails when a vendored file is added, or upgraded in `vendor/README.md`,
    /// without its license notice.
    @Test("every vendored JavaScript file has its license notice, in the app and in the repository")
    func vendoredJavaScriptHasLicenseNotices() throws {
        let vendor = try AppGenerator.templateRoot().appendingPathComponent("vendor")
        let notices = try String(
            contentsOf: vendor.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        let readme = try String(contentsOf: vendor.appendingPathComponent("README.md"), encoding: .utf8)
        let files = try FileManager.default.contentsOfDirectory(
            atPath: vendor.appendingPathComponent("javascript").path
        ).filter { !AppGenerator.isExcludedTemplateEntry($0) }
        #expect(files.count >= 3)
        for file in files {
            // `| `turbo.min.js` | `@hotwired/turbo` | 8.0.23 (…) | … |`
            let row = try #require(
                readme.split(separator: "\n").first { $0.hasPrefix("| `\(file)` |") }, "\(file)")
            let version = try #require(
                row.split(separator: "|")[2].split(separator: " ").first, "\(file)")
            let entry = try #require(
                notices.split(separator: "\n").first { $0.hasPrefix("- Files: `\(file)` ") }, "\(file)")
            #expect(entry.contains(" \(version))"), "\(file)")
        }

        // The repository's own file repeats the app's entries word for word.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let repository = try String(
            contentsOf: root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        let entries = try #require(notices.range(of: "## Turbo"))
        #expect(repository.contains(notices[entries.lowerBound...]))
    }

    /// The image must carry `public/assets/` or production refuses to boot
    /// (ADR 0011): the build stage runs `App assets build` after the release
    /// build and before the runtime stage copies `public/` out. No MongoDB
    /// is needed there (ADR 0018). No Docker daemon is assumed.
    @Test("the Dockerfile builds assets after swift build, before the runtime stage")
    func dockerfileBuildsAssetsInTheBuildStage() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let lines = try String(
                contentsOf: destination.appendingPathComponent("Dockerfile"), encoding: .utf8
            )
            .split(separator: "\n").map(String.init)
            // A whole-module release build: #194's 6.2 workaround,
            // `-no-whole-module-optimization`, breaks swift:6.4-noble (#593).
            let build = try #require(
                lines.firstIndex(of: "RUN swift build -c release --static-swift-stdlib --product App"))
            let assets = try #require(lines.firstIndex(of: "RUN .build/release/App assets build"))
            let runtime = try #require(lines.firstIndex { $0.hasPrefix("FROM ubuntu") })
            let copyPublic = try #require(lines.firstIndex(of: "COPY --from=build /build/public ./public"))
            let code = lines.filter { !$0.hasPrefix("#") && !$0.isEmpty }
            #expect(code.first == "FROM scratch AS cumulus")
            let pathArg = try #require(lines.firstIndex(of: "ARG CUMULUS_PATH=../cumulus"))
            let namedContext = try #require(
                lines.firstIndex(of: "COPY --from=cumulus / /build/${CUMULUS_PATH}"))
            let sumX64 = "737becf8d4ad1115ea98df69fa94026d402ca8feb91306a035b5b004167da8dd"
            let sumArm64 = "7a7702db6c93718a9b6655d455304edda18600f5a4f195242342ed3b5b70ebe8"
            let argX64 = try #require(lines.firstIndex(of: "ARG TAILWINDCSS_SHA256_X64=\(sumX64)"))
            let argArm64 = try #require(lines.firstIndex(of: "ARG TAILWINDCSS_SHA256_ARM64=\(sumArm64)"))
            let verify = try #require(
                lines.firstIndex(
                    of:
                        #"RUN case "$TARGETARCH" in amd64) sum="$TAILWINDCSS_SHA256_X64" ;; arm64) sum="$TAILWINDCSS_SHA256_ARM64" ;; *) echo "no tailwindcss checksum for $TARGETARCH" >&2; exit 1 ;; esac && echo "$sum  bin/tailwindcss" | sha256sum -c -"#
                ))

            let copy = try #require(lines.firstIndex(of: "COPY . ."))
            let tailwindVersion = try #require(lines.firstIndex(of: "ARG TAILWINDCSS_VERSION=4.1.18"))
            let download = try #require(
                lines.firstIndex(
                    of:
                        "ADD --chmod=755 https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss"
                ))
            // After COPY, so a local macOS bin/tailwindcss never shadows it.
            #expect(copy < tailwindVersion)
            #expect(tailwindVersion < download)
            #expect(copy < pathArg)
            #expect(pathArg < namedContext)
            #expect(namedContext < download)
            #expect(download < argX64)
            #expect(argX64 < argArm64)
            #expect(argArm64 < verify)
            #expect(verify < build)
            #expect(download < build)
            #expect(build < assets)
            #expect(assets < runtime)
            #expect(runtime < copyPublic)
            // No instruction (comments aside) supplies a database URL.
            #expect(!lines.contains { !$0.hasPrefix("#") && $0.contains("MONGO_URL") })
        }
    }

    /// A boot refusal is logged once (#529): the entrypoint reports a
    /// `configure` error itself, and leaves an `execute()` error to Vapor,
    /// which logs it before rethrowing.
    @Test("the entrypoint logs a configure error itself and leaves an execute error to Vapor")
    func entrypointLogsEachBootRefusalOnce() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let text = try String(
                contentsOf: destination.appendingPathComponent("app/Entrypoint.swift"), encoding: .utf8
            )
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")

            let parts = text.components(separatedBy: "try await app.execute()")
            try #require(parts.count == 2)
            func count(_ needle: String, in haystack: String) -> Int {
                haystack.components(separatedBy: needle).count - 1
            }
            #expect(count("app.logger.report(error: error)", in: parts[0]) == 1)
            #expect(count("report(error", in: parts[1]) == 0)
            let shutdown = try #require(parts[1].range(of: "try? await app.asyncShutdown()"))
            let exit = try #require(parts[1].range(of: "exit(1)"))
            #expect(shutdown.lowerBound < exit.lowerBound)
        }
    }

    /// The runtime stage (#119): the process is uid 1000, the files it runs
    /// are root-owned (that is what makes `public/` read-only to it), and the
    /// entrypoint runs before the server.
    @Test("the Dockerfile runs as a non-root user behind the entrypoint")
    func dockerfileRunsAsNonRootWithAnEntrypoint() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let lines = try String(
                contentsOf: destination.appendingPathComponent("Dockerfile"), encoding: .utf8
            )
            .split(separator: "\n").map(String.init)
            let runtime = try #require(lines.firstIndex { $0.hasPrefix("FROM ubuntu") })
            let stage = Array(lines[runtime...])

            #expect(
                stage.contains {
                    $0.hasPrefix("RUN ") && $0.contains("userdel ubuntu") && $0.contains("useradd --uid 1000")
                })
            #expect(stage.contains("ENV VAPOR_ENV=production"))
            #expect(
                stage.contains(
                    "COPY --from=build --chmod=755 /build/bin/docker-entrypoint ./bin/docker-entrypoint"))

            #expect(
                stage.contains(
                    "COPY --from=build --chmod=755 /build/bin/docker-healthcheck ./bin/docker-healthcheck"))
            // The bundled JavaScript's licenses ship with it, outside public/.
            #expect(
                stage.contains(
                    "COPY --from=build /build/vendor/THIRD_PARTY_NOTICES.md ./vendor/THIRD_PARTY_NOTICES.md"))
            // The probe is compose's, so an operator can override it (#275).
            #expect(!lines.contains { $0.hasPrefix("HEALTHCHECK") })
            let apt = try #require(stage.first { $0.contains("apt-get -q install") })
            #expect(apt.contains("install -y --no-install-recommends ca-certificates tzdata &&"))
            #expect(!apt.contains("curl") && !apt.contains("wget"))

            let lastCopy = try #require(stage.lastIndex { $0.hasPrefix("COPY --from=build") })
            let user = try #require(stage.firstIndex(of: "USER 1000:1000"))
            let entrypoint = try #require(stage.firstIndex(of: #"ENTRYPOINT ["./bin/docker-entrypoint"]"#))
            let cmd = try #require(
                stage.firstIndex(
                    of:
                        #"CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]"#
                ))
            #expect(lastCopy < user)
            #expect(user < entrypoint)
            #expect(entrypoint < cmd)
            // Root ownership is the read-only mechanism.
            #expect(!lines.contains { !$0.hasPrefix("#") && $0.contains("--chown") })
        }
    }

    /// The entrypoint's only logic: prepare the database when, and only
    /// when, the command is `./App serve`. Runs the real script against a
    /// stub `App`; no Docker daemon.
    @Test("the entrypoint prepares the database only for serve")
    func entrypointPreparesTheDatabaseOnlyForServe() async throws {
        try await Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let script = try String(
                contentsOf: destination.appendingPathComponent("bin/docker-entrypoint"), encoding: .utf8)
            #expect(script.contains("./App db prepare"))
            #expect(script.contains(#""serve""#))
            #expect(script.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(#"exec "$@""#))

            let work = directory.appendingPathComponent("work")
            try FileManager.default.createDirectory(
                at: work.appendingPathComponent("bin"), withIntermediateDirectories: true)
            try await TestScript.write(
                script, to: work.appendingPathComponent("bin/docker-entrypoint"))
            let stub = work.appendingPathComponent("App")
            func writeStub(_ body: String) async throws {
                try await TestScript.write(body, to: stub)
            }
            try await writeStub("#!/bin/sh\necho \"$@\" >> argv.txt\n")
            let argv = work.appendingPathComponent("argv.txt")
            func recorded() -> [String] {
                ((try? String(contentsOf: argv, encoding: .utf8)) ?? "")
                    .split(separator: "\n").map(String.init)
            }

            let serve = try await Self.run(
                ["./bin/docker-entrypoint", "./App", "serve", "--port", "1"], in: work)
            #expect(serve.status == 0, "\(serve.output)")
            #expect(recorded() == ["db prepare", "serve --port 1"])

            try FileManager.default.removeItem(at: argv)
            let routes = try await Self.run(["./bin/docker-entrypoint", "./App", "routes"], in: work)
            #expect(routes.status == 0, "\(routes.output)")
            #expect(recorded() == ["routes"])

            try FileManager.default.removeItem(at: argv)
            let other = try await Self.run(["./bin/docker-entrypoint", "ls"], in: work)
            #expect(other.status == 0, "\(other.output)")
            #expect(recorded().isEmpty)

            // A prepare that exits 1 ends the container before the server
            // starts (`set -e`); the README's failure section relies on it.
            try? FileManager.default.removeItem(at: argv)
            try await writeStub(
                "#!/bin/sh\necho \"$@\" >> argv.txt\n[ \"$1 $2\" = \"db prepare\" ] && exit 1\nexit 0\n")
            let failing = try await Self.run(
                ["./bin/docker-entrypoint", "./App", "serve", "--port", "1"], in: work)
            #expect(failing.status == 1, "\(failing.output)")
            #expect(recorded() == ["db prepare"], "\(failing.output)")
        }
    }

    @Test("compose runs the app beside MongoDB on a named volume")
    func composeRunsTheAppBesideMongo() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let compose = try String(
                contentsOf: destination.appendingPathComponent("compose.yaml"), encoding: .utf8)
            for pin in [
                "image: mongo:8", "mongo-data:/data/db", "condition: service_healthy",
                "MONGO_URL: mongodb://mongo:27017/hello_production", #""8080:8080""#,
            ] {
                #expect(compose.contains(pin), "compose.yaml lacks \(pin)")
            }
            // The app's own build is the default: `image:` appears once, for mongo.
            #expect(compose.components(separatedBy: "image:").count == 2)
            #expect(compose.contains("build: ."))
            // SECRET_KEY_BASE is there for the app to uncomment, never live: a live
            // `${…:?}` makes every compose command fail until it is set.
            #expect(compose.contains("      # " + AuthGenerator.composeSecretLine))
            #expect(
                !compose.split(separator: "\n").contains {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix("SECRET_KEY_BASE:")
                })
        }
    }

    /// #661: an app with uploads deploys from the generated files. The
    /// storage directory and its volume are ready, vips is a line to
    /// uncomment, and the README lists all of it in one section.
    @Test("the Docker files carry what uploads and image variants need")
    func dockerFilesCarryWhatUploadsNeed() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let lines = try read("Dockerfile").split(separator: "\n").map(String.init)
            let workdir = try #require(lines.lastIndex(of: "WORKDIR /app"))
            let storage = try #require(lines.firstIndex(of: "RUN install -d -o app -g app storage"))
            let user = try #require(lines.firstIndex(of: "USER 1000:1000"))
            #expect(workdir < storage && storage < user)
            // Installed only on request: about 240 MB.
            let vips = lines.filter { $0.contains("install -y --no-install-recommends libvips-tools") }
            #expect(vips.count == 1 && vips.first?.hasPrefix("# RUN ") == true, "\(vips)")

            let compose = try read("compose.yaml")
            #expect(compose.contains("      - app-storage:/app/storage\n"))
            #expect(compose.hasSuffix("\nvolumes:\n  mongo-data:\n  app-storage:\n"))

            // Anchored in git only: a .dockerignore pattern is always from the root.
            #expect(try read(".gitignore").split(separator: "\n").contains("/storage/"))
            #expect(try read(".dockerignore").split(separator: "\n").contains("storage/"))

            let readme = try read("README.md")
            let section =
                try #require(readme.components(separatedBy: "\n### Uploads and images\n").last)
                .components(separatedBy: "\n#").first ?? ""
            for pin in ["`storage/`", "`app-storage`", "`libvips-tools`", "`SECRET_KEY_BASE`"] {
                #expect(section.contains(pin), "the section lacks \(pin)")
            }
        }
    }

    /// Development mail goes to `tmp/mail/` (#298, ADR 0042 decision 7), and
    /// the directory is git- and docker-ignored: the files may hold live
    /// sign-in links, and `COPY . .` would put them in the build stage.
    @Test("the app writes development mail to tmp/mail and ignores it")
    func appWritesDevelopmentMailToTmpMail() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let configure = try read("app/config/configure.swift")
            #expect(configure.contains("import CumulusMail\n"))
            let guarded = try #require(
                configure.range(
                    of: """
                        if app.environment == .development {
                                app.cumulus.mail.delivery = .file(directory: "tmp/mail")
                            }
                        """))
            let routes = try #require(configure.range(of: "try app.cumulus.routes(Routes.self)"))
            #expect(guarded.upperBound <= routes.lowerBound)

            #expect(try read(".gitignore").split(separator: "\n").contains("tmp/mail/"))
            #expect(try read(".dockerignore").split(separator: "\n").contains("tmp/"))
        }
    }

    /// ADR 0042 decision 4: a production boot refuses without
    /// `app.cumulus.baseURL`, so the app reads `APP_URL` when it is set and
    /// never defaults it (a default would set it in production too), and
    /// compose, `.env.example` and the README name it.
    @Test("the app reads APP_URL into app.cumulus.baseURL, and compose sets it")
    func appReadsAppURL() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let configure = try read("app/config/configure.swift")
            let baseURL = try #require(
                configure.range(
                    of: #"if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }"#
                ))
            let routes = try #require(configure.range(of: "try app.cumulus.routes(Routes.self)"))
            #expect(baseURL.upperBound <= routes.lowerBound)
            #expect(!configure.contains(#"?? "http://localhost:8080""#))

            #expect(try read("compose.yaml").contains("      APP_URL: http://localhost:8080\n"))
            let envExample = try read(".env.example")
            #expect(envExample.contains("# APP_URL=https://example.com"))
            #expect(!envExample.split(separator: "\n").contains { $0.hasPrefix("APP_URL=") })
            #expect(try read("README.md").contains("`APP_URL=http://localhost:8080`"))
        }
    }

    /// The SendGrid block of the generated `configure.swift`, as generated
    /// (commented) and as an app enables it (ADR 0042's sample, #299).
    private static let sendGridBlockCommented = """
            // app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
            // if app.environment == .production {
            //     guard let key = Environment.get("SENDGRID_API_KEY"), !key.isEmpty else {
            //         throw ConfigurationMissing(name: "SENDGRID_API_KEY")
            //     }
            //     app.cumulus.mail.delivery = .sendGrid(apiKey: key)
            // }

        """
    private static let sendGridBlockUncommented = """
            app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
            if app.environment == .production {
                guard let key = Environment.get("SENDGRID_API_KEY"), !key.isEmpty else {
                    throw ConfigurationMissing(name: "SENDGRID_API_KEY")
                }
                app.cumulus.mail.delivery = .sendGrid(apiKey: key)
            }

        """

    /// #299: a generated app carries ADR 0042's SendGrid block for the app
    /// to uncomment, never live, so a default app sends no mail and needs no
    /// key; `.env.example` and compose name the key the same way.
    @Test("the app carries the SendGrid block commented")
    func appCarriesTheSendGridBlockCommented() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let configure = try read("app/config/configure.swift")
            let block = try #require(configure.range(of: Self.sendGridBlockCommented))
            let routes = try #require(configure.range(of: "try app.cumulus.routes(Routes.self)"))
            #expect(block.upperBound <= routes.lowerBound)
            #expect(configure.contains("import CumulusMail\n"))
            #expect(configure.contains("struct ConfigurationMissing: Error, CustomStringConvertible {"))
            let live = configure.split(separator: "\n").filter {
                !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
            }
            #expect(!live.contains { $0.contains(".sendGrid(") || $0.contains("SENDGRID_API_KEY") })

            let envExample = try read(".env.example")
            #expect(envExample.contains("# SENDGRID_API_KEY=\n"))
            #expect(envExample.contains("# MAIL_FROM=newsletter@example.com\n"))
            #expect(!envExample.split(separator: "\n").contains { $0.hasPrefix("SENDGRID_API_KEY=") })
            #expect(
                !(try read("compose.yaml")).split(separator: "\n").contains {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix("SENDGRID_API_KEY:")
                })
        }
    }

    /// #324, ADR 0052: once the app sets a sender, every environment other
    /// than development and testing refuses to boot while the delivery is
    /// `.log`. The README and `.env.example` say so, and the README no longer
    /// claims production mail is logged (a new app has no sender and sends
    /// nothing).
    @Test("the app says when a .log delivery refuses to boot")
    func theAppSaysWhenLogDeliveryRefusesToBoot() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            func read(_ path: String) throws -> String {
                try String(contentsOf: destination.appendingPathComponent(path), encoding: .utf8)
            }

            let readme = try read("README.md")
            #expect(!readme.contains("Production mail is logged, not sent"))
            #expect(readme.contains("`noSender`"))
            #expect(readme.contains("to boot while `app.cumulus.mail.delivery` is `.log`"))
            #expect(readme.contains("a staging environment needs its own"))

            let envExample = try read(".env.example")
            #expect(
                envExample.contains("# app.cumulus.mail.delivery is .log, so give staging its own delivery."))

            let configure = try read("app/config/configure.swift")
            #expect(configure.contains("// naming app.cumulus.mail.delivery."))
        }
    }

    @Test("compose gives the app's jobs time to stop")
    func composeGivesTheAppsJobsTimeToStop() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let compose = try String(
                contentsOf: destination.appendingPathComponent("compose.yaml"), encoding: .utf8)

            let servicesStart = try #require(compose.range(of: "\nservices:\n"))
            let volumesStart = try #require(compose.range(of: "\nvolumes:\n"))
            let serviceNames = compose[servicesStart.upperBound..<volumesStart.lowerBound]
                .split(separator: "\n", omittingEmptySubsequences: true)
                .filter { $0.hasPrefix("  ") && !$0.hasPrefix("   ") && $0.hasSuffix(":") }
                .map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(serviceNames == ["app:", "mongo:"])
            #expect(!compose.contains("worker:"))
            #expect(!compose.contains("jobs:"))

            let appStart = try #require(compose.range(of: "\n  app:\n"))
            let mongoStart = try #require(compose.range(of: "\n  mongo:\n"))
            let app = String(compose[appStart.upperBound..<mongoStart.lowerBound])
            let mongo = String(compose[mongoStart.upperBound...])
            #expect(!mongo.contains("stop_grace_period"))

            let appLines = app.components(separatedBy: "\n")
            let graceIndexes = appLines.indices.filter {
                appLines[$0].hasPrefix("    stop_grace_period: ")
            }
            #expect(graceIndexes.count == 1)
            let index = try #require(graceIndexes.first)
            let value = appLines[index].dropFirst("    stop_grace_period: ".count)
            #expect(value.hasSuffix("s"))
            let seconds = try #require(Int(value.dropLast()))
            let devGrace = DevRunner(app: destination).gracePeriod.components.seconds
            #expect(value == "\(devGrace)s", "compose and DevRunner.gracePeriod disagree")
            let devOutput = try String(
                contentsOf: Self.repoRoot.appendingPathComponent("docs/cli/dev-output.md"),
                encoding: .utf8)
            #expect(devOutput.contains("up to \(devGrace) seconds"))
            let grace = WorkerTimings().shutdownGrace
            #expect(.seconds(seconds) >= StopBudget.worstCase + StopBudget.headroom)

            var comment: [String] = []
            var cursor = index - 1
            while cursor >= 0, appLines[cursor].trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                comment.insert(appLines[cursor], at: 0)
                cursor -= 1
            }
            let commentText = comment.joined(separator: "\n")
            #expect(commentText.contains("SIGTERM"))
            #expect(commentText.contains("\(grace.components.seconds) seconds"))
            #expect(commentText.contains("\(StopBudget.worstCase.components.seconds) seconds"))
            #expect(commentText.contains("\(StopBudget.httpServer.components.seconds) seconds"))
        }
    }

    @Test("the README says where jobs run")
    func readmeSaysWhereJobsRun() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let readme = try String(
                contentsOf: destination.appendingPathComponent("README.md"), encoding: .utf8)

            let run = try #require(readme.range(of: "\n## Run\n"))
            let jobs = try #require(readme.range(of: "\n## Jobs\n"))
            let deploy = try #require(readme.range(of: "\n## Deploy\n"))
            #expect(run.upperBound <= jobs.lowerBound)
            #expect(jobs.upperBound <= deploy.lowerBound)
            let section = String(readme[jobs.upperBound..<deploy.lowerBound])

            let devGrace = DevRunner(app: destination).gracePeriod.components.seconds
            for phrase in [
                "App serve", "cumulus dev", "docker compose logs app", "app.cumulus.queue.jobs",
                "app.cumulus.queue.recurring", "job.name", "job.id", "job.logger", "LOG_LEVEL=info",
                "scheduler", "claimed once", "A separate worker container is not supported",
                "stop_grace_period: \(devGrace)s", "up to \(devGrace) seconds", "-t \(devGrace)",
                "\(WorkerTimings().shutdownGrace.components.seconds) seconds",
                "\(StopBudget.worstCase.components.seconds) seconds",
                "idempotent",
            ] {
                #expect(section.contains(phrase), "the Jobs section lacks \(phrase)")
            }

            let queueSources = Self.repoRoot.appendingPathComponent("Sources/CumulusQueue")
            let queueText = try FileManager.default.contentsOfDirectory(
                at: queueSources, includingPropertiesForKeys: nil
            )
            .filter { $0.pathExtension == "swift" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
            for phrase in [
                "queue: running jobs in this process", "job failed, retrying at", "job succeeded in",
                "released to run again without using an attempt",
            ] {
                #expect(section.contains(phrase), "the README does not quote \(phrase)")
                #expect(queueText.contains(phrase), "the queue no longer logs \(phrase)")
            }

            #expect(!section.contains("logs nothing"))
            #expect(String(readme[run.upperBound..<jobs.lowerBound]).contains(#"see "Jobs""#))
            let afterDeploy = readme[deploy.upperBound...]
            let failure = try #require(afterDeploy.range(of: "\n### When `db prepare` fails at start"))
            let deploySection = String(afterDeploy[..<failure.lowerBound])
            #expect(deploySection.contains("stop_grace_period"))
            #expect(deploySection.contains("--stop-timeout \(devGrace)"))
        }
    }

    /// The `app` service's healthcheck (#275) is what makes
    /// `docker compose up -d --wait` fail when `db prepare` fails late.
    @Test("compose waits for the app through /up")
    func composeWaitsForTheAppThroughUp() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            let compose = try String(
                contentsOf: destination.appendingPathComponent("compose.yaml"), encoding: .utf8)
            let appStart = try #require(compose.range(of: "\n  app:\n"))
            let mongoStart = try #require(compose.range(of: "\n  mongo:\n"))
            #expect(appStart.upperBound <= mongoStart.lowerBound)
            let app = String(compose[appStart.upperBound..<mongoStart.lowerBound])

            for pin in [
                "healthcheck:", #"test: ["CMD", "./bin/docker-healthcheck"]"#, "interval: 5s",
                "timeout: 15s", "retries: 3", "start_period: 10m",
            ] {
                #expect(app.contains(pin), "the app service lacks \(pin)")
            }
            #expect(compose.components(separatedBy: "healthcheck:").count == 3)
            #expect(!compose.contains("restart:"))
            #expect(!compose.contains("start_interval"))
            // The header says when `--wait` reports what (review of #280).
            let header = String(compose[..<(try #require(compose.range(of: "\nservices:\n"))).lowerBound])
            #expect(header.contains("is unhealthy"))
            #expect(header.contains("start_period"))
            #expect(!compose.contains("however long"))

            // One port, three places: the script's default, the CMD, compose.
            let script = try String(
                contentsOf: destination.appendingPathComponent("bin/docker-healthcheck"),
                encoding: .utf8)
            let dockerfile = try String(
                contentsOf: destination.appendingPathComponent("Dockerfile"), encoding: .utf8)
            #expect(script.contains("${1:-8080}"))
            #expect(dockerfile.contains(#""--port", "8080"]"#))
            #expect(compose.contains(#""8080:8080""#))
        }
    }

    /// Runs the generated script against a listener on a free port.
    @Test("the healthcheck is healthy only for a 200 from /up")
    func healthcheckIsHealthyOnlyFor200() async throws {
        try await Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus")
            ).generate()
            try await TestScript.rewrite(destination.appendingPathComponent("bin/docker-healthcheck"))
            let script = "./bin/docker-healthcheck"

            let ok = try OneShotServer(response: "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
            let okRun = try await Self.run([script, String(ok.port)], in: destination)
            #expect(okRun.status == 0, "\(okRun.output)")
            #expect(ok.request().hasPrefix("GET /up HTTP/1.1\r\n"), "\(ok.request())")

            let down = try OneShotServer(
                response: "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 11\r\n\r\nunavailable")
            let downRun = try await Self.run([script, String(down.port)], in: destination)
            #expect(downRun.status == 1, "\(downRun.output)")

            let closed = try OneShotServer(response: "")
            let closedPort = closed.port
            closed.close()
            let closedRun = try await Self.run([script, String(closedPort)], in: destination)
            #expect(closedRun.status == 1, "\(closedRun.output)")
        }
    }

    /// Mirrors `DatabaseURL.databaseName(for:)` in CumulusData — the
    /// framework's development default and the generated `.env.example`
    /// must name the same database.
    @Test(
        "database name table",
        arguments: [("hello", "hello"), ("My-App", "my_app"), ("prose_swift", "prose_swift")])
    func databaseNameTable(appName: String, expected: String) {
        #expect(AppGenerator.databaseName(for: appName) == expected)
    }

    @Test("pins the git branch without --path")
    func pinsTheGitBranchWithoutPath() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .gitBranch)

            _ = try generator.generate()

            let package = try String(
                contentsOf: destination.appendingPathComponent("Package.swift"), encoding: .utf8)
            #expect(
                package.contains(
                    #".package(url: "https://github.com/nwwatson/cumulus.git", branch: "master")"#))
            #expect(!package.contains(".package(name: \"cumulus\", path:"))
        }
    }

    /// ADR 0117: `AGENTS.md` sends a coding agent to the guides of the Cumulus
    /// the app builds with, and `CLAUDE.md` is only the import that makes
    /// Claude Code read it. `.build/checkouts/cumulus` is where SwiftPM clones
    /// the git dependency.
    @Test(
        "AGENTS.md points at the guides of the app's own Cumulus",
        arguments: [
            (CumulusDependency.gitBranch, ".build/checkouts/cumulus/guides/source/"),
            (.path("../cumulus"), "../cumulus/guides/source/"),
        ])
    func agentsFilePointsAtTheGuides(dependency: CumulusDependency, guides: String) throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            _ = try AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: dependency
            ).generate()

            let agents = try String(
                contentsOf: destination.appendingPathComponent("AGENTS.md"), encoding: .utf8)
            #expect(agents.contains("`\(guides)`"))
            let claude = try String(
                contentsOf: destination.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
            #expect(claude == "@AGENTS.md\n")
        }
    }

    // Note: docs/plans/issue-12.md's third tuple states an expected value of
    // "../x/cumulus" for (/x/cumulus, /y/hello), annotated "common prefix is
    // /". That resolves (relative to the app directory /y/hello) to
    // /y/x/cumulus, not /x/cumulus — verified against POSIX `relpath`
    // semantics (`python3 -c "import posixpath;
    // print(posixpath.relpath('/x/cumulus', '/y/hello'))"` prints
    // `../../x/cumulus`). The other two tuples already match standard
    // relpath math, so this implements that math throughout and corrects
    // the third expected value rather than reproducing a broken path.
    @Test(
        "relativizes --path against the app directory",
        arguments: [
            ("/a/b/cumulus", "/a/b/apps/hello", "../../cumulus"),
            ("/a/cumulus", "/a/hello", "../cumulus"),
            ("/x/cumulus", "/y/hello", "../../x/cumulus"),
        ]
    )
    func relativizesPathAgainstTheAppDirectory(cumulus: String, app: String, expected: String) {
        let relative = AppGenerator.relativePath(
            from: URL(fileURLWithPath: app), to: URL(fileURLWithPath: cumulus))
        #expect(relative == expected)
    }

    @Test("relativizes template entries through a symlinked root")
    func relativizesTemplateEntriesThroughASymlinkedRoot() throws {
        try Self.withTemporaryDirectory { directory in
            let realRoot = directory.appendingPathComponent("real/root")
            let realConfig = realRoot.appendingPathComponent("app/config")
            try FileManager.default.createDirectory(at: realConfig, withIntermediateDirectories: true)
            try "".write(
                to: realConfig.appendingPathComponent("c.swift"), atomically: true, encoding: .utf8)

            let link = directory.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: directory.appendingPathComponent("real"))
            let linkRoot = link.appendingPathComponent("root")

            #expect(
                AppGenerator.relativePath(of: realConfig, under: linkRoot) == "app/config")
            #expect(
                AppGenerator.relativePath(
                    of: linkRoot.appendingPathComponent("app/config/c.swift"), under: realRoot)
                    == "app/config/c.swift")
            #expect(
                AppGenerator.relativePath(
                    of: realRoot.appendingPathComponent("app"), under: realRoot) == "app")
        }
    }

    @Test(
        "relativizes a /tmp root against /private/tmp entries",
        .enabled(
            if: AppGenerator.canonicalPath("/tmp") == "/private/tmp",
            "only where /tmp resolves to /private/tmp (macOS)")
    )
    func relativizesATmpRootAgainstPrivateTmpEntries() throws {
        let name = "cumulus-new-\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/tmp/\(name)/root")
        let config = root.appendingPathComponent("app/config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: "/tmp/\(name)")) }

        let privateConfig = URL(fileURLWithPath: "/private/tmp/\(name)/root/app/config")
        #expect(AppGenerator.relativePath(of: privateConfig, under: root) == "app/config")
    }

    @Test("returns nil for an entry outside the template root")
    func returnsNilForAnEntryOutsideTheTemplateRoot() throws {
        try Self.withTemporaryDirectory { directory in
            let root = directory.appendingPathComponent("real/root")
            let other = directory.appendingPathComponent("real/other")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

            #expect(AppGenerator.relativePath(of: other, under: root) == nil)

            let rootx = directory.appendingPathComponent("real/rootx")
            try FileManager.default.createDirectory(at: rootx, withIntermediateDirectories: true)
            #expect(AppGenerator.relativePath(of: rootx, under: root) == nil)
        }
    }

    @Test(
        "refuses a bad name",
        arguments: ["", ".", "..", "my app"]
    )
    func refusesABadName(name: String) {
        #expect(throws: GeneratorError.invalidName(name)) {
            _ = try AppGenerator.validate(name: name)
        }
    }

    @Test("refuses a non-empty destination")
    func refusesANonEmptyDestination() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try "stray".write(
                to: destination.appendingPathComponent("stray.txt"), atomically: true, encoding: .utf8)
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            #expect(throws: GeneratorError.destinationNotEmpty(destination.path)) {
                _ = try generator.generate()
            }
        }
    }

    @Test("refuses a missing Cumulus checkout")
    func refusesAMissingCumulusCheckout() throws {
        try Self.withTemporaryDirectory { directory in
            let nonexistent = directory.appendingPathComponent("nowhere").path
            #expect(throws: GeneratorError.cumulusCheckoutMissing(nonexistent)) {
                _ = try AppGenerator.validate(cumulusPath: nonexistent)
            }

            let emptyDirectory = directory.appendingPathComponent("empty")
            try FileManager.default.createDirectory(
                at: emptyDirectory, withIntermediateDirectories: true)
            #expect(throws: GeneratorError.cumulusCheckoutMissing(emptyDirectory.path)) {
                _ = try AppGenerator.validate(cumulusPath: emptyDirectory.path)
            }
        }
    }

    @Test("accepts a Cumulus checkout")
    func acceptsACumulusCheckout() throws {
        try Self.withTemporaryDirectory { directory in
            try "".write(
                to: directory.appendingPathComponent("Package.swift"), atomically: true,
                encoding: .utf8)

            let url = try AppGenerator.validate(cumulusPath: directory.path)
            #expect(url.path == directory.path)
        }
    }

    @Test("refuses a Cumulus checkout whose Package.swift is a directory")
    func refusesACumulusCheckoutWithADirectoryManifest() throws {
        try Self.withTemporaryDirectory { directory in
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("Package.swift"),
                withIntermediateDirectories: true)

            #expect(throws: GeneratorError.cumulusCheckoutMissing(directory.path)) {
                _ = try AppGenerator.validate(cumulusPath: directory.path)
            }
        }
    }

    @Test("refuses a file destination")
    func refusesAFileDestination() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            try "stray".write(to: destination, atomically: true, encoding: .utf8)
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            #expect(throws: GeneratorError.destinationNotDirectory(destination.path)) {
                _ = try generator.generate()
            }
        }
    }

    @Test("fails before generating on a bad path")
    func failsBeforeGeneratingOnABadPath() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let badPath = directory.appendingPathComponent("nowhere").path
            let command = try New.parseAsRoot([destination.path, "--path", badPath])
            let new = try #require(command as? New)

            #expect(throws: GeneratorError.cumulusCheckoutMissing(badPath)) {
                try new.run()
            }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test("the command parses")
    func theCommandParses() throws {
        let command = try New.parseAsRoot(["hello", "--path", "../c"])
        let new = try #require(command as? New)
        #expect(new.name == "hello")
        #expect(new.path == "../c")
    }

    /// The repo root, three `deletingLastPathComponent()` up from this file
    /// — `TemplateCompilerToolTests` stops one level higher, at `Tests/`,
    /// because it only needs a path under `Tests/`; this needs the root
    /// itself to use as the `--path` dependency.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // NewCommandTests.swift -> CumulusCLITests
        .deletingLastPathComponent()  // CumulusCLITests -> Tests
        .deletingLastPathComponent()  // Tests -> repo root

    @Test(
        "generated app builds and serves the page",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"] == "1",
            "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈3 min)"
        ),
        .timeLimit(.minutes(30))
    )
    func generatedAppBuildsAndServesThePage() async throws {
        // The generated `configure` connects at boot (#103), so the app's own
        // tests need the test database; the build, which is what catches
        // generator breakage, always runs.
        let databaseReachable = await TestDatabase.isReachable()
        let generatedDatabase = try Self.generatedDatabaseURL()
        do {
            try await Self.withTemporaryDirectory { directory in
                let destination = directory.appendingPathComponent("hello")
                let dependency = CumulusDependency.path(
                    AppGenerator.relativePath(from: destination, to: Self.repoRoot))
                let generator = AppGenerator(
                    destination: destination, appName: "hello", cumulusDependency: dependency)
                _ = try generator.generate()
                try Self.plantRenderedFormProbe(in: destination)
                try Self.plantOutboxProbe(in: destination)

                let build = try await Self.run(
                    ["swift", "build", "--build-tests", "--package-path", destination.path])
                #expect(build.status == 0, "swift build failed:\n\(build.output)")

                try await Self.missingMongoURLFailsCleanly(app: destination)

                guard databaseReachable else { return }
                let test = try await Self.run(
                    ["swift", "test", "--skip-build", "--package-path", destination.path])
                #expect(test.status == 0, "swift test failed:\n\(test.output)")

                try await Self.prepareGeneratedDatabase(app: destination, url: generatedDatabase)
                try await Self.seedGeneratedDatabase(app: destination, url: generatedDatabase)
                try await Self.sendGridBootInGeneratedApp(app: destination, url: generatedDatabase)
                try await Self.routesInGeneratedApp(app: destination, url: generatedDatabase)
            }
        } catch {
            if databaseReachable { await Self.dropDatabase(generatedDatabase) }
            throw error
        }
        if databaseReachable { await Self.dropDatabase(generatedDatabase) }
    }

    /// Writes a test into the generated app that uses CumulusTesting's
    /// public names (#211, ADR 0028 decision 2), so the build proves an app
    /// can link the product and `swift test` runs it. No Mongo, no app.
    private static func plantRenderedFormProbe(in app: URL) throws {
        try """
        import CumulusTesting
        import Testing

        private struct ProbeDraft: Decodable {
            var title: String
            var subtitle: String?
            var featured: Bool
        }

        @Test func renderedFormIsUsableFromAnApp() throws {
            let html = \"\"\"
                <form id="probe_form"><input type="hidden" name="authenticity_token" value="test">
                <input name="title" value="Hello"><input name="subtitle" value="">
                <input type="checkbox" name="featured" value="1" checked></form>
                \"\"\"
            let form = try RenderedForm(html, id: "probe_form")
            let draft = try form.decode(ProbeDraft.self)
            #expect(draft.title == "Hello")
            #expect(form.unsetFields(of: draft) == ["subtitle"])
            #expect(form["authenticity_token"] == "test")
            #expect(TestBrowser().formToken == nil)
        }

        """.write(
            to: app.appendingPathComponent("Tests/AppTests/RenderedFormProbeTests.swift"), atomically: true,
            encoding: .utf8)
    }

    /// Writes a test into the generated app that records mail with
    /// `app.cumulus.mail.recording()` (#298, ADR 0042 decision 8), so the build
    /// proves an app can spell `Outbox`, `SentMail` and `recording()`.
    private static func plantOutboxProbe(in app: URL) throws {
        try """
        import CumulusCore
        import CumulusMail
        import CumulusTesting
        import CumulusView
        import Testing
        import Vapor
        import VaporTesting

        private struct ProbeMail: Template {
            func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                buffer.raw("<a href=\\"http://localhost:8080/welcome?a=1&amp;b=2\\">Go</a>")
            }
        }

        private struct ProbeMailText: TextTemplate {
            func render(into buffer: inout TextBuffer, context: RenderContext) {
                buffer.raw("Go")
            }
        }

        @Test func outboxIsUsableFromAnApp() async throws {
            try await withApp { app in
                app.cumulus.mail.defaultFrom = EmailAddress("noreply@example.com")
                let outbox = app.cumulus.mail.recording()
                try await Mail(
                    to: EmailAddress("reader@example.com"), subject: "Probe", html: ProbeMail(),
                    text: ProbeMailText()
                ).deliverNow(on: app.cumulus.mail)
                let sent: SentMail = try #require(outbox.last(to: "reader@example.com"))
                #expect(sent.linkPaths == ["/welcome?a=1&b=2"])
                #expect(outbox.all.count == 1)
            }
        }

        """.write(
            to: app.appendingPathComponent("Tests/AppTests/OutboxProbeTests.swift"), atomically: true,
            encoding: .utf8)
    }

    /// A production-environment boot without `MONGO_URL` (#119): exit status
    /// 1 and the #103 message, not a trap with a backtrace. Needs no MongoDB.
    private static func missingMongoURLFailsCleanly(app: URL) async throws {
        let bin = try await run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"

        let result = try await run(
            [binary, "db", "prepare", "--env", "production"], in: app, unsetting: ["MONGO_URL"])
        #expect(result.status == 1, "expected exit 1:\n\(result.output)")
        #expect(
            result.output.contains("MONGO_URL is not set; the production environment requires it"),
            "\(result.output)")
        // The `configure` path keeps the entrypoint's own `report` (#529).
        let needle = "MONGO_URL is not set; the production environment requires it"
        #expect(
            result.output.components(separatedBy: needle).count - 1 == 1,
            "the refusal is logged once:\n\(result.output)")
        #expect(!result.output.contains("Fatal error"), "\(result.output)")
    }

    /// The test server's URL with its database replaced by the generated
    /// app's own, `cumulus_generated_106`.
    private static func generatedDatabaseURL() throws -> String {
        var components = try #require(
            URLComponents(string: TestDatabase.url),
            "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive the generated app's database")
        components.path = "/cumulus_generated_106"
        return try #require(components.string)
    }

    /// `App db prepare` in the generated app (#106) against a database of
    /// its own on the test server: creates `notes.title_1`, then has
    /// nothing to do, passes `--check`, and documents the drain rule in
    /// `--help`. The one place a test touches a second database — the
    /// generated app's, which the caller drops.
    private static func prepareGeneratedDatabase(app: URL, url: String) async throws {
        let bin = try await run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        // The last line: `run` merges stderr, where SwiftPM may say more.
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"
        let environment = ["MONGO_URL": url]

        let first = try await run([binary, "db", "prepare"], in: app, environment: environment)
        #expect(first.status == 0, "db prepare failed:\n\(first.output)")
        #expect(first.output.contains("create     notes.title_1  { title: 1 }"), "\(first.output)")

        let second = try await run([binary, "db", "prepare"], in: app, environment: environment)
        #expect(second.status == 0, "second db prepare failed:\n\(second.output)")
        #expect(second.output.contains("nothing to do"), "\(second.output)")

        let check = try await run([binary, "db", "prepare", "--check"], in: app, environment: environment)
        #expect(check.status == 0, "db prepare --check failed:\n\(check.output)")

        let help = try await run([binary, "db", "prepare", "--help"], in: app, environment: environment)
        #expect(help.output.contains("fully drained"), "\(help.output)")
    }

    /// `App db seed` in the generated app (#127, ADR 0025): the empty
    /// function exits 0 twice with the same count line; production is
    /// refused with exit 1 and the `SeedRefused.production` text, and runs
    /// with `--allow-production`; a seeds function that throws exits 1
    /// naming its error. The only place the real `exit(1)` paths run — no
    /// `Fatal error` trap on any of them. The throwing seeds file is
    /// restored afterwards, so later steps build the app as generated.
    private static func seedGeneratedDatabase(app: URL, url: String) async throws {
        func binary() async throws -> String {
            let bin = try await run(["swift", "build", "--show-bin-path", "--package-path", app.path])
            let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
            return binPath.trimmingCharacters(in: .whitespaces) + "/App"
        }
        let environment = ["MONGO_URL": url]
        let appBinary = try await binary()

        for attempt in ["first", "second"] {
            let seed = try await run([appBinary, "db", "seed"], in: app, environment: environment)
            #expect(seed.status == 0, "\(attempt) db seed failed:\n\(seed.output)")
            #expect(seed.output.contains("seeded: notes 0"), "\(seed.output)")
        }

        // A production boot needs `public/assets/.manifest.json` for every
        // command but `assets` (ADR 0011, `AssetBootHandler`), as the image
        // has. Build it with the app's own command; the Tailwind entry is
        // moved aside for the build so no `tailwindcss` binary is needed.
        let tailwind = app.appendingPathComponent("app/assets/tailwind/application.css")
        let tailwindAside = app.appendingPathComponent("tailwind-application.css.aside")
        try FileManager.default.moveItem(at: tailwind, to: tailwindAside)
        let assets = try await run([appBinary, "assets", "build"], in: app, environment: environment)
        try FileManager.default.moveItem(at: tailwindAside, to: tailwind)
        #expect(assets.status == 0, "App assets build failed:\n\(assets.output)")

        // A production boot also needs a base URL (ADR 0042 decision 4).
        let production = environment.merging(["APP_URL": "https://example.test"]) { $1 }
        let refused = try await run(
            [appBinary, "db", "seed", "--env", "production"], in: app, environment: production)
        #expect(refused.status == 1, "expected exit 1:\n\(refused.output)")
        #expect(
            refused.output.contains(
                "error: refusing to seed: the environment is production and seeds are development data"),
            "\(refused.output)")
        #expect(!refused.output.contains("Fatal error"), "\(refused.output)")

        let allowed = try await run(
            [appBinary, "db", "seed", "--env", "production", "--allow-production"], in: app,
            environment: production)
        #expect(allowed.status == 0, "db seed --allow-production failed:\n\(allowed.output)")
        #expect(allowed.output.contains("seeded: notes 0"), "\(allowed.output)")

        let seedsFile = app.appendingPathComponent("app/config/seeds.swift")
        let original = try String(contentsOf: seedsFile, encoding: .utf8)
        defer { try? original.write(to: seedsFile, atomically: true, encoding: .utf8) }
        try """
        import CumulusData
        import Vapor

        struct GeneratorSeedProbeFailed: Error {}

        @Sendable func seeds(_ app: Application, _ db: Database) async throws {
            throw GeneratorSeedProbeFailed()
        }

        """.write(to: seedsFile, atomically: true, encoding: .utf8)
        let rebuild = try await run(["swift", "build", "--package-path", app.path])
        #expect(rebuild.status == 0, "rebuild with a throwing seeds function failed:\n\(rebuild.output)")
        let failed = try await run([try await binary(), "db", "seed"], in: app, environment: environment)
        #expect(failed.status == 1, "expected exit 1:\n\(failed.output)")
        #expect(
            failed.output.contains("error: the seeds function threw: GeneratorSeedProbeFailed"),
            "\(failed.output)")
        #expect(!failed.output.contains("Fatal error"), "\(failed.output)")

        try original.write(to: seedsFile, atomically: true, encoding: .utf8)
        let restored = try await run(["swift", "build", "--package-path", app.path])
        #expect(restored.status == 0, "rebuild with the generated seeds function failed:\n\(restored.output)")
    }

    /// The generated app with its SendGrid block uncommented (#299, ADR 0042
    /// decision 7): a production boot without `SENDGRID_API_KEY`, or with it
    /// empty, exits 1 naming it, with a key it boots (a boot sends nothing),
    /// development boots without one, and staging refuses to boot on `.log`
    /// (#324, ADR 0052). Then the restored generated app, which has no sender,
    /// boots in production, and without `APP_URL` exits 1 (the entrypoint
    /// catches a boot refusal). Each refusal is logged once (#529): Vapor's
    /// `execute()` reports it and the entrypoint does not repeat it. Needs the asset manifest `seedGeneratedDatabase`
    /// built. Runs before `routesInGeneratedApp`, which leaves the app's
    /// routes file broken; the configure file is restored and the app rebuilt
    /// afterwards.
    private static func sendGridBootInGeneratedApp(app: URL, url: String) async throws {
        let configureFile = app.appendingPathComponent("app/config/configure.swift")
        let original = try String(contentsOf: configureFile, encoding: .utf8)
        defer { try? original.write(to: configureFile, atomically: true, encoding: .utf8) }
        let enabled = original.replacingOccurrences(
            of: sendGridBlockCommented, with: sendGridBlockUncommented)
        try #require(enabled != original, "the SendGrid block is not in configure.swift")
        try enabled.write(to: configureFile, atomically: true, encoding: .utf8)

        let rebuild = try await run(["swift", "build", "--package-path", app.path])
        #expect(rebuild.status == 0, "rebuild with the SendGrid block failed:\n\(rebuild.output)")
        let bin = try await run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"
        let production = ["MONGO_URL": url, "APP_URL": "https://example.test"]

        let missing = try await run(
            [binary, "routes", "--env", "production"], in: app, environment: production,
            unsetting: ["SENDGRID_API_KEY"])
        #expect(missing.status == 1, "expected exit 1:\n\(missing.output)")
        #expect(missing.output.contains("SENDGRID_API_KEY is not set"), "\(missing.output)")
        #expect(!missing.output.contains("Fatal error"), "\(missing.output)")

        let empty = try await run(
            [binary, "routes", "--env", "production"], in: app,
            environment: production.merging(["SENDGRID_API_KEY": ""]) { $1 })
        #expect(empty.status == 1, "expected exit 1 for an empty key:\n\(empty.output)")
        #expect(empty.output.contains("SENDGRID_API_KEY is not set"), "\(empty.output)")

        let withKey = try await run(
            [binary, "routes", "--env", "production"], in: app,
            environment: production.merging(["SENDGRID_API_KEY": "SG.not-a-real-key"]) { $1 })
        #expect(withKey.status == 0, "production boot with a key failed:\n\(withKey.output)")

        let development = try await run(
            [binary, "routes"], in: app, environment: ["MONGO_URL": url], unsetting: ["SENDGRID_API_KEY"])
        #expect(development.status == 0, "development boot without a key failed:\n\(development.output)")

        // #324, ADR 0052: the block sets a sender everywhere and a delivery in
        // production only, so staging keeps `.log` and refuses to boot.
        let staging = try await run(
            [binary, "routes", "--env", "staging"], in: app, environment: production,
            unsetting: ["SENDGRID_API_KEY"])
        #expect(staging.status == 1, "expected exit 1 for staging on .log:\n\(staging.output)")
        #expect(staging.output.contains("app.cumulus.mail.delivery"), "\(staging.output)")
        #expect(
            staging.output.components(separatedBy: "app.cumulus.mail.delivery is .log").count - 1 == 1,
            "the refusal is logged once (#529):\n\(staging.output)")
        #expect(!staging.output.contains("Fatal error"), "\(staging.output)")
        #expect(!staging.output.contains("Assertion failed"), "\(staging.output)")

        try original.write(to: configureFile, atomically: true, encoding: .utf8)
        let restored = try await run(["swift", "build", "--package-path", app.path])
        #expect(restored.status == 0, "rebuild with the generated configure failed:\n\(restored.output)")

        // The generated app sets no sender, so production boots on `.log`.
        let generated = try await run(
            [binary, "routes", "--env", "production"], in: app, environment: production,
            unsetting: ["SENDGRID_API_KEY"])
        #expect(generated.status == 0, "the generated app's production boot failed:\n\(generated.output)")

        // A boot handler's refusal exits 1 through the entrypoint, not a trap:
        // production without APP_URL (ADR 0042 decision 4).
        let noBaseURL = try await run(
            [binary, "routes", "--env", "production"], in: app, environment: ["MONGO_URL": url],
            unsetting: ["APP_URL", "SENDGRID_API_KEY"])
        #expect(noBaseURL.status == 1, "expected exit 1 without APP_URL:\n\(noBaseURL.output)")
        #expect(noBaseURL.output.contains("app.cumulus.baseURL"), "\(noBaseURL.output)")
        #expect(
            noBaseURL.output.components(separatedBy: "app.cumulus.baseURL is not set").count - 1 == 1,
            "the refusal is logged once (#529):\n\(noBaseURL.output)")
        #expect(!noBaseURL.output.contains("Fatal error"), "\(noBaseURL.output)")
        #expect(!noBaseURL.output.contains("Assertion failed"), "\(noBaseURL.output)")
    }

    /// `App routes` and `cumulus routes` in the generated app (#114): the
    /// framework command prints the template's `Root` row (the `/up` row sits beside it, so the path column is padded), the CLI builds
    /// and prints the same line, and a build error exits non-zero with
    /// swiftc's diagnostic. The failing build comes last; it leaves the
    /// app's routes file broken.
    private static func routesInGeneratedApp(app: URL, url: String) async throws {
        let bin = try await run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"
        let environment = ["MONGO_URL": url]
        let pattern = try Regex(#"^GET  /\s+PagesController \(App/routes\.swift:[0-9]+\)$"#)
        func hasRootRow(_ output: String) -> Bool {
            output.split(separator: "\n").contains { $0.wholeMatch(of: pattern) != nil }
        }

        let framework = try await run([binary, "routes"], in: app, environment: environment)
        #expect(framework.status == 0, "App routes failed:\n\(framework.output)")
        #expect(hasRootRow(framework.output), "\(framework.output)")

        // `swift test` has just built every product, so the binary is current.
        // Neither a nested `swift build` nor `--show-bin-path` can run here:
        // both wait forever on the lock the running `swift test` holds on this
        // package's `.build`, so go through SwiftPM's `debug` symlink.
        let cli = repoRoot.appendingPathComponent(".build/debug/cumulus").path
        #expect(FileManager.default.isExecutableFile(atPath: cli), "no cumulus binary at \(cli)")

        let viaCLI = try await run([cli, "routes", app.path], environment: environment)
        #expect(viaCLI.status == 0, "cumulus routes failed:\n\(viaCLI.output)")
        #expect(hasRootRow(viaCLI.output), "\(viaCLI.output)")

        let routes = app.appendingPathComponent("app/config/routes.swift")
        let source = try String(contentsOf: routes, encoding: .utf8)
        try (source + "\nlet broken: Int = \"x\"\n").write(to: routes, atomically: true, encoding: .utf8)
        let broken = try await run([cli, "routes", app.path], environment: environment)
        #expect(broken.status != 0, "cumulus routes succeeded on a broken app:\n\(broken.output)")
        #expect(broken.output.contains("error:"), "\(broken.output)")
    }

    /// Drops the database at `url`, connecting through the framework's own
    /// path (`DriverBoundaryTests` forbids a direct driver connect).
    private static func dropDatabase(_ url: String) async {
        guard let database = try? await TestDatabase.connect(to: url) else { return }
        try? await database.mongo.drop()
        await database.close()
    }

    // MARK: Helpers

    /// Runs `arguments` via `/usr/bin/env`, inheriting the environment, and
    /// captures combined stdout/stderr for a legible failure message.
    /// Suspends, rather than blocks, until the child exits (#379).
    private static func run(
        _ arguments: [String], in directory: URL? = nil, environment: [String: String] = [:],
        unsetting: [String] = []
    ) async throws -> (status: Int32, output: String) {
        var merged: [String: String]?
        if !environment.isEmpty || !unsetting.isEmpty {
            merged = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            for key in unsetting { merged?[key] = nil }
        }
        return try await TestSubprocess.run(arguments, in: directory, environment: merged)
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    /// `withTemporaryDirectory` for a body that awaits.
    private static func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }
}
