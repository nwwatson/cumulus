import Foundation

/// What `App assets build` does (ADR 0011 decision 2): Tailwind's release
/// build, then scan, digest, prune and manifest.
///
/// Rails analogue: `bin/rails assets:precompile` under Propshaft.
public enum AssetBuild {
    /// What a build did.
    public struct Report: Sendable, Equatable {
        /// Digested names written this run, relative to `public/assets/`.
        public var written: [String]

        /// Files deleted from `public/assets/` this run, relative to it.
        public var pruned: [String]

        /// Whether `.manifest.json` was (re)written.
        public var manifestWritten: Bool

        /// How many assets the load paths hold.
        public var assetCount: Int

        /// Whether Tailwind's release build ran (the app has an entry
        /// stylesheet).
        public var tailwindBuilt: Bool

        public init(
            written: [String], pruned: [String], manifestWritten: Bool, assetCount: Int,
            tailwindBuilt: Bool = false
        ) {
            self.tailwindBuilt = tailwindBuilt
            self.written = written
            self.pruned = pruned
            self.manifestWritten = manifestWritten
            self.assetCount = assetCount
        }

        /// The console output: one line per written and pruned file, then
        /// exactly one summary line.
        public var lines: [String] {
            let summary: String
            if manifestWritten {
                summary = "assets: \(assetCount) files, manifest written"
            } else if written.isEmpty && pruned.isEmpty {
                summary = "assets: \(assetCount) files, up to date — nothing written"
            } else {
                summary = "assets: \(assetCount) files, manifest unchanged"
            }
            return (tailwindBuilt ? ["tailwind: built \(Tailwind.outputPath)"] : [])
                + written.map { "wrote \(AssetManifest.directory)/\($0)" }
                + pruned.map { "pruned \(AssetManifest.directory)/\($0)" }
                + [summary]
        }
    }

    /// Builds Tailwind first when `appRoot` has an entry stylesheet
    /// (``Tailwind/build(in:path:)``; `path` is where to look for the binary
    /// after `bin/tailwindcss`), then scans the load paths under `appRoot`, writes each
    /// `public/assets/<stem>-<digest>.<ext>` not already present, deletes
    /// every file there the new manifest does not name (and any directory
    /// that leaves empty), and writes
    /// `.manifest.json` only when its entries changed. A second run with
    /// unchanged inputs writes nothing.
    public static func run(
        appRoot: URL, path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
    ) throws -> Report {
        let fileManager = FileManager.default
        let tailwindBuilt = try Tailwind.build(in: appRoot, path: path)
        let files = try AssetScan.scan(appRoot)
        let directory = appRoot.appendingPathComponent(AssetManifest.directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var manifest = AssetManifest()
        var written: [String] = []
        for file in files {
            let contents = try Data(contentsOf: file.url)
            let served = AssetDigest.fingerprintedName(for: file.logicalPath, contents: Array(contents))
            manifest.entries[file.logicalPath] = served
            let destination = directory.appendingPathComponent(served)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: destination, options: .atomic)
            written.append(served)
        }

        let keep = Set(manifest.entries.values).union([AssetManifest.fileName])
        var pruned: [String] = []
        if let enumerator = fileManager.enumerator(atPath: directory.path) {
            while let relative = enumerator.nextObject() as? String {
                let url = directory.appendingPathComponent(relative)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue, !keep.contains(relative)
                else { continue }
                try fileManager.removeItem(at: url)
                pruned.append(relative)
            }
        }
        try removeEmptiedDirectories(after: pruned, in: directory)

        let manifestURL = directory.appendingPathComponent(AssetManifest.fileName)
        let previous = try? AssetManifest.read(from: manifestURL)
        let manifestWritten = previous != manifest
        if manifestWritten { try manifest.write(to: manifestURL) }

        return Report(
            written: written.sorted(), pruned: pruned.sorted(), manifestWritten: manifestWritten,
            assetCount: files.count, tailwindBuilt: tailwindBuilt)
    }

    /// Removes each directory under `directory` (never `directory` itself)
    /// that pruning `pruned` left empty, deepest first, walking up while the
    /// parent is empty too. Only pruned files' ancestors are considered, so
    /// a run that prunes nothing touches no directory.
    private static func removeEmptiedDirectories(after pruned: [String], in directory: URL) throws {
        let fileManager = FileManager.default
        var candidates = Set<String>()
        for relative in pruned {
            var parent = (relative as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                candidates.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        let deepestFirst = candidates.sorted {
            ($0.split(separator: "/").count, $0) > ($1.split(separator: "/").count, $1)
        }
        for relative in deepestFirst {
            let url = directory.appendingPathComponent(relative)
            guard (try? fileManager.contentsOfDirectory(atPath: url.path))?.isEmpty == true else {
                continue
            }
            try fileManager.removeItem(at: url)
        }
    }
}
