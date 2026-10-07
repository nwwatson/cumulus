import Foundation
import Testing

@testable import cumulus_cli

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

    @Test("command uses watch=always into app/assets/builds/tailwind.css")
    func commandUsesWatchAlwaysIntoAssetBuilds() {
        let app = URL(fileURLWithPath: "/apps/hello")
        let binary = URL(fileURLWithPath: "/usr/local/bin/tailwindcss")

        #expect(
            Tailwind.command(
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
}
