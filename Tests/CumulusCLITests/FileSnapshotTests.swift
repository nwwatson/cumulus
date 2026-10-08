import Foundation
import Testing

@testable import cumulus_cli

@Suite("file snapshot")
struct FileSnapshotTests {
    @Test("diff reports added, removed and modified paths sorted")
    func diffReportsAddedRemovedModifiedSorted() {
        let date = Date(timeIntervalSince1970: 1_000)
        let old = FileSnapshot(entries: [
            "app/z.swift": .init(modified: date, size: 1),
            "app/kept.swift": .init(modified: date, size: 1),
            "app/removed.swift": .init(modified: date, size: 1),
            "app/touched.swift": .init(modified: date, size: 1),
        ])
        let new = FileSnapshot(entries: [
            "app/z.swift": .init(modified: date, size: 2),
            "app/kept.swift": .init(modified: date, size: 1),
            "app/added.swift": .init(modified: date, size: 1),
            "app/touched.swift": .init(modified: date.addingTimeInterval(0.01), size: 1),
        ])

        #expect(
            FileSnapshot.changes(from: old, to: new)
                == ["app/added.swift", "app/removed.swift", "app/touched.swift", "app/z.swift"])
        #expect(FileSnapshot.changes(from: new, to: new) == [])
    }

    @Test("take walks nested directories and honours exclusions")
    func takeWalksNestedDirectoriesAndHonoursExclusions() throws {
        try Self.withTemporaryDirectory { root in
            for path in [
                "app/views/pages/home.html",
                "app/assets/tailwind/application.css",
                "public/tailwind.css",
                "app/assets/builds/tailwind.css",
                "public/assets/x-0.css",
                "app/javascript/controllers/x_controller.js",
                "vendor/javascript/turbo.min.js",
                ".build/x",
                "Package.swift",
            ] {
                try Self.write("x", to: root.appendingPathComponent(path))
            }

            let snapshot = try FileSnapshot.take(
                root: root, watching: FileSnapshot.watchedPaths, excluding: FileSnapshot.excludedPaths)

            #expect(snapshot.entries.keys.sorted() == ["Package.swift", "app/views/pages/home.html"])
        }
    }

    @Test("exclusions apply even when their parent is watched")
    func exclusionsApplyUnderAWatchedParent() throws {
        try Self.withTemporaryDirectory { root in
            try Self.write("x", to: root.appendingPathComponent("app/a.swift"))
            try Self.write("x", to: root.appendingPathComponent("app/assets/b.css"))
            try Self.write("x", to: root.appendingPathComponent("app/assetsful/c.swift"))
            try Self.write("x", to: root.appendingPathComponent(".build/d"))

            let snapshot = try FileSnapshot.take(
                root: root, watching: ["app", ".build"], excluding: ["app/assets", ".build"])

            #expect(snapshot.entries.keys.sorted() == ["app/a.swift", "app/assetsful/c.swift"])
        }
    }

    @Test("a rewrite with the same size is detected by mtime")
    func sameSizeRewriteDetectedByMtime() throws {
        try Self.withTemporaryDirectory { root in
            let file = root.appendingPathComponent("app/views/pages/home.html")
            // Whole-second mtimes: `setAttributes` stores microseconds, so
            // only a round value survives the round trip exactly.
            let modified = Date(timeIntervalSince1970: 1_700_000_000)
            try Self.write("<p>one</p>", to: file, modified: modified)
            let before = try FileSnapshot.take(root: root, watching: ["app"], excluding: [])

            try Self.write("<p>two</p>", to: file, modified: modified.addingTimeInterval(1))
            let after = try FileSnapshot.take(root: root, watching: ["app"], excluding: [])

            #expect(
                after.entries["app/views/pages/home.html"]?.size
                    == before.entries["app/views/pages/home.html"]?.size)
            #expect(FileSnapshot.changes(from: before, to: after) == ["app/views/pages/home.html"])
        }
    }

    @Test("a rewrite in the same instant is detected by size")
    func sameInstantRewriteDetectedBySize() throws {
        try Self.withTemporaryDirectory { root in
            let file = root.appendingPathComponent("app/views/pages/home.html")
            let modified = Date(timeIntervalSince1970: 1_700_000_000)
            try Self.write("<p>one</p>", to: file, modified: modified)
            let before = try FileSnapshot.take(root: root, watching: ["app"], excluding: [])

            try Self.write("<p>longer</p>", to: file, modified: modified)
            let after = try FileSnapshot.take(root: root, watching: ["app"], excluding: [])

            #expect(after.entries["app/views/pages/home.html"]?.modified == modified)
            #expect(FileSnapshot.changes(from: before, to: after) == ["app/views/pages/home.html"])
        }
    }

    @Test("a watched path that does not exist is skipped")
    func missingWatchedPathIsSkipped() throws {
        try Self.withTemporaryDirectory { root in
            try Self.write("x", to: root.appendingPathComponent("Package.swift"))

            let snapshot = try FileSnapshot.take(
                root: root, watching: FileSnapshot.watchedPaths, excluding: FileSnapshot.excludedPaths)

            #expect(snapshot.entries.keys.sorted() == ["Package.swift"])
        }
    }

    private static func write(_ contents: String, to url: URL, modified: Date? = nil) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
