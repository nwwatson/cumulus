import Foundation

/// One poll of the app's source tree: relative path → modification time and
/// size, for every regular file under the watched paths.
///
/// `cumulus dev` polls instead of subscribing to file-system events on
/// purpose: `DispatchSource.makeFileSystemObjectSource` does not exist on
/// Linux, and on macOS a directory source only sees its direct children. A
/// Foundation walk of a few dozen files every 500 ms is the same code on
/// both platforms. Size is compared alongside mtime so a rewrite within one
/// mtime tick still registers.
struct FileSnapshot: Equatable {
    struct Entry: Equatable {
        var modified: Date
        var size: Int
    }

    /// Relative path (from the app root, `/`-separated) → entry.
    var entries: [String: Entry]

    /// What a rebuild depends on: the `App` target's sources and templates,
    /// and the manifest and lockfile.
    static let watchedPaths = ["app", "Package.swift", "Package.resolved"]

    /// Never trigger a rebuild: `app/assets` — Tailwind's input (it has its
    /// own watcher) and its output, `app/assets/builds/tailwind.css`, which
    /// would otherwise start a Swift rebuild loop — `app/javascript`, which
    /// development serves from the load path on the next request (ADR 0011
    /// decision 5), build products, and `public/`, where `App assets build`
    /// writes `public/assets/`.
    static let excludedPaths = ["app/assets", "app/javascript", ".build", ".swiftpm", ".git", "public"]

    /// Walks each of `watching` (relative to `root`; a missing one is
    /// skipped), leaving out any path equal to or beneath an entry of
    /// `excluding`.
    static func take(root: URL, watching: [String], excluding: [String]) throws -> FileSnapshot {
        let fileManager = FileManager.default
        var entries: [String: Entry] = [:]

        func isExcluded(_ path: String) -> Bool {
            excluding.contains { path == $0 || path.hasPrefix($0 + "/") }
        }

        func record(_ relativePath: String) {
            let absolute = root.appendingPathComponent(relativePath).path
            guard let attributes = try? fileManager.attributesOfItem(atPath: absolute),
                attributes[.type] as? FileAttributeType == .typeRegular,
                let modified = attributes[.modificationDate] as? Date
            else { return }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            entries[relativePath] = Entry(modified: modified, size: size)
        }

        for watched in watching where !isExcluded(watched) {
            let absolute = root.appendingPathComponent(watched).path
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: absolute, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else {
                record(watched)
                continue
            }
            guard let enumerator = fileManager.enumerator(atPath: absolute) else { continue }
            while let child = enumerator.nextObject() as? String {
                let relativePath = watched + "/" + child
                if isExcluded(relativePath) {
                    enumerator.skipDescendants()
                    continue
                }
                record(relativePath)
            }
        }
        return FileSnapshot(entries: entries)
    }

    /// Added, removed and modified paths between two polls, sorted.
    static func changes(from old: FileSnapshot, to new: FileSnapshot) -> [String] {
        var changed: [String] = []
        for (path, entry) in new.entries where old.entries[path] != entry {
            changed.append(path)
        }
        for path in old.entries.keys where new.entries[path] == nil {
            changed.append(path)
        }
        return changed.sorted()
    }
}
