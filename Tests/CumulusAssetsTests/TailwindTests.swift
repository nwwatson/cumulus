import CumulusTestSubprocess
import Foundation
import Testing

@testable import CumulusAssets

@Suite("tailwind")
struct TailwindTests {
    @Test("locate prefers bin/tailwindcss in the app")
    func locatePrefersTheAppBinary() throws {
        try Self.withTemporaryDirectory { root in
            let app = root.appendingPathComponent("app-root")
            let appBinary = try Self.executable(at: app.appendingPathComponent("bin/tailwindcss"))
            let pathDirectory = root.appendingPathComponent("path-bin")
            _ = try Self.executable(at: pathDirectory.appendingPathComponent("tailwindcss"))

            #expect(Tailwind.locate(in: app, path: pathDirectory.path)?.path == appBinary.path)
        }
    }

    @Test("locate falls back to PATH")
    func locateFallsBackToPath() throws {
        try Self.withTemporaryDirectory { root in
            let app = root.appendingPathComponent("app-root")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let empty = root.appendingPathComponent("empty")
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            let full = root.appendingPathComponent("full")
            let binary = try Self.executable(at: full.appendingPathComponent("tailwindcss"))

            #expect(Tailwind.locate(in: app, path: "\(empty.path):\(full.path)")?.path == binary.path)
        }
    }

    @Test("locate returns nil when absent")
    func locateReturnsNilWhenAbsent() throws {
        try Self.withTemporaryDirectory { root in
            let app = root.appendingPathComponent("app-root")
            let empty = root.appendingPathComponent("empty")
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            // Present but not executable does not count.
            let other = root.appendingPathComponent("other")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: other.appendingPathComponent("tailwindcss"))

            #expect(Tailwind.locate(in: app, path: "\(empty.path):\(other.path)") == nil)
            #expect(Tailwind.locate(in: app, path: "") == nil)
        }
    }

    @Test("watchCommand uses watch=always into app/assets/builds/tailwind.css")
    func watchCommandUsesWatchAlwaysIntoAssetBuilds() {
        let app = URL(fileURLWithPath: "/apps/hello")
        let binary = URL(fileURLWithPath: "/usr/local/bin/tailwindcss")

        #expect(
            Tailwind.watchCommand(
                binary: binary,
                input: app.appendingPathComponent("app/assets/tailwind/application.css"),
                output: Tailwind.output(in: app)
            ) == [
                "/usr/local/bin/tailwindcss",
                "-i", "/apps/hello/app/assets/tailwind/application.css",
                "-o", "/apps/hello/app/assets/builds/tailwind.css",
                "--watch=always",
            ])
    }

    @Test("configuration is the v4 entry css or nil")
    func configurationIsTheEntryCSSOrNil() throws {
        try Self.withTemporaryDirectory { app in
            #expect(Tailwind.configuration(in: app) == nil)

            let entry = app.appendingPathComponent("app/assets/tailwind/application.css")
            try FileManager.default.createDirectory(
                at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("@import \"tailwindcss\";\n".utf8).write(to: entry)

            #expect(Tailwind.configuration(in: app)?.path == entry.path)
        }
    }

    @Test("buildCommand minifies into app/assets/builds/tailwind.css")
    func buildCommandMinifies() {
        let app = URL(fileURLWithPath: "/apps/hello")
        let binary = URL(fileURLWithPath: "/usr/local/bin/tailwindcss")
        #expect(
            Tailwind.buildCommand(
                binary: binary, input: app.appendingPathComponent(Tailwind.entryPath),
                output: Tailwind.output(in: app)
            ) == [
                "/usr/local/bin/tailwindcss",
                "-i", "/apps/hello/app/assets/tailwind/application.css",
                "-o", "/apps/hello/app/assets/builds/tailwind.css",
                "--minify",
            ])
    }

    @Test("build without an entry stylesheet runs nothing")
    func buildWithoutEntryIsFalse() throws {
        try Self.withTemporaryDirectory { app in
            let built = try Tailwind.build(in: app, path: "")
            #expect(!built)
            #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("app").path))
        }
    }

    @Test("build runs the bin/tailwindcss stub with the build command")
    func buildRunsTheStub() async throws {
        try await Self.withTemporaryDirectory { app in
            try Self.writeEntry(in: app)
            try Self.stub(
                in: app, body: "echo \"$@\" >> \"$(dirname \"$0\")/argv.txt\"\nprintf '/* built */' > \"$4\"")

            let built = try await onBlockingThread { try Tailwind.build(in: app, path: "") }
            #expect(built)

            let argv = try String(contentsOf: app.appendingPathComponent("bin/argv.txt"), encoding: .utf8)
            let expected = Tailwind.buildCommand(
                binary: app.appendingPathComponent("bin/tailwindcss"),
                input: app.appendingPathComponent(Tailwind.entryPath), output: Tailwind.output(in: app)
            ).dropFirst().joined(separator: " ")
            #expect(argv.trimmingCharacters(in: .whitespacesAndNewlines) == expected)
            #expect(
                try String(contentsOf: Tailwind.output(in: app), encoding: .utf8) == "/* built */")
        }
    }

    @Test("build with an entry and no binary names bin/tailwindcss and PATH")
    func buildWithoutBinaryThrows() throws {
        try Self.withTemporaryDirectory { app in
            try Self.writeEntry(in: app)
            let error = #expect(throws: AssetError.self) { try Tailwind.build(in: app, path: "") }
            #expect(error == .tailwindNotFound(path: ""))
            #expect(error?.description.contains("bin/tailwindcss") == true)
            #expect(error?.description.contains("PATH") == true)
        }
    }

    @Test("a failing binary throws tailwindFailed with its status")
    func buildFailureThrows() async throws {
        try await Self.withTemporaryDirectory { app in
            try Self.writeEntry(in: app)
            try Self.stub(in: app, body: "exit 3")
            await #expect(throws: AssetError.tailwindFailed(status: 3)) {
                try await onBlockingThread { try Tailwind.build(in: app, path: "") }
            }
        }
    }

    private static func writeEntry(in app: URL) throws {
        let entry = app.appendingPathComponent(Tailwind.entryPath)
        try FileManager.default.createDirectory(
            at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("@import \"tailwindcss\";\n".utf8).write(to: entry)
    }

    private static func stub(in app: URL, body: String) throws {
        let url = app.appendingPathComponent("bin/tailwindcss")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private static func executable(at url: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-tailwind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private static func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-tailwind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }
}
