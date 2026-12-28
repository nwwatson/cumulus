import Foundation

/// A code block that is meant to fail, and part of the error it gives
/// (ADR 0099): ```` ```swift app/A.swift fails: has no member 'slugg' ````.
///
/// Rust's analogue is rustdoc's `compile_fail`. The divergence is that the
/// error's text is checked too, so a block cannot fail for another reason.
struct FailingBlock: Equatable {
    /// The file the block takes the place of, inside the guide's module.
    let name: String
    let expected: String
    /// The line of the block's fence in the Markdown.
    let line: Int
    /// Which `##` section the block is in, counted from 1.
    let section: Int
    let sample: Sample
    /// The indexes of the sample's lines that the page shows.
    let shown: [Int]
}

/// The products of a built guides package, as `swiftc` needs them.
///
/// SwiftPM has no public way to ask for these, so this reads its build
/// folder (the risk ADR 0099 names). A part that has moved shows up as a
/// failing block that gives the wrong error, never as one that passes.
struct BuildProducts {
    /// `swift build --show-bin-path`.
    let bin: URL
    /// The package's `.build`.
    let build: URL

    var templateCompiler: URL { bin.appendingPathComponent("cumulus-template-compiler") }

    /// Modules, C headers and the `@Model` macro.
    func compilerFlags() -> [String] {
        let files = FileManager.default
        func contents(_ directory: URL) -> [URL] {
            let names = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.sorted().map { directory.appendingPathComponent($0) }
        }
        var flags = ["-I", bin.path]
        let intermediates = build.appendingPathComponent("out/Intermediates.noindex")
        for directory in contents(intermediates)
        where directory.lastPathComponent.hasPrefix("GeneratedModuleMaps") {
            for map in contents(directory) where map.pathExtension == "modulemap" {
                flags += ["-Xcc", "-fmodule-map-file=\(map.path)"]
            }
        }
        for package in contents(build.appendingPathComponent("checkouts")) {
            for target in contents(package.appendingPathComponent("Sources")) {
                // A C target's headers are in `include`; a system library's
                // module map is in the target's own folder.
                let include = target.appendingPathComponent("include")
                if files.fileExists(atPath: include.path) { flags += ["-Xcc", "-I", "-Xcc", include.path] }
                if files.fileExists(atPath: target.appendingPathComponent("module.modulemap").path) {
                    flags += ["-Xcc", "-I", "-Xcc", target.path]
                }
            }
        }
        let macros = bin.appendingPathComponent("CumulusDataMacros")
        if files.fileExists(atPath: macros.path) {
            flags += ["-load-plugin-executable", "\(macros.path)#CumulusDataMacros"]
        }
        return flags
    }
}

extension Guide {
    /// The files a reader has at the end of a `##` section: the last version
    /// each file had by then. A guide that never starts a file over can show
    /// its files in any order, so there it is all of them. Tests are left out:
    /// they import Testing, which only SwiftPM's own build can find.
    func files(after section: Int) -> [String: Sample] {
        let isInOrder = Set(versions.map(\.name)).count < versions.count
        let compiled = versions.filter { !$0.name.hasPrefix("Tests/") }
        return Dictionary(
            compiled.filter { !isInOrder || $0.section <= section }.map { ($0.name, $0.sample) },
            uniquingKeysWith: { $1 })
    }

    /// The sections whose files the package's own build does not compile as
    /// they stand, because a later section starts one of them over.
    var earlierSections: [Int] {
        let last = files(after: .max)
        return Set(versions.map(\.section)).sorted().filter { section in
            files(after: section).contains { last[$0.key] != $0.value }
        }
    }
}

/// Compiles what the package's own build leaves out: each failing block with
/// its guide's other files, and the files as they stand at the end of a
/// section that a later one changes.
struct FailingBlockCheck {
    let root: URL
    let products: BuildProducts

    /// The blocks that compile, or that fail for another reason.
    func faults(in guide: Guide) throws -> [GuideError] {
        guard !guide.failing.isEmpty else { return [] }
        let directory = root.appendingPathComponent(".build/failing/\(guide.module)")
        try? FileManager.default.removeItem(at: directory)
        let flags = products.compilerFlags()
        return try guide.failing.compactMap { block in
            let folder = directory.appendingPathComponent("\(block.line)")
            let output = try compile(block, of: guide, in: folder, flags: flags)
            return Self.fault(block, errors: Self.errors(in: output.text), failed: output.failed).map {
                GuideError(file: "source/\(guide.slug).md", line: block.line, message: $0)
            }
        }
    }

    /// What is wrong with a block that compiled with these errors, if anything.
    static func fault(_ block: FailingBlock, errors: [String], failed: Bool) -> String? {
        guard failed else { return "this block is meant to fail, and it compiles" }
        guard !errors.isEmpty else { return "the compiler failed without an error message" }
        guard let other = errors.first(where: { !$0.contains(block.expected) }) else { return nil }
        return "this block is meant to fail with \"\(block.expected)\", but it gives: \(other)"
    }

    /// The messages of the errors in a compiler's output, without their places.
    static func errors(in log: String) -> [String] {
        log.replacing(#/\u{1B}\[[0-9;]*m/#, with: "").split(separator: "\n").compactMap { line in
            line.firstMatch(of: #/^(?:\S.*?:\d+(?::\d+)?: )?error: (.*)/#).map { String($0.1) }
        }
    }

    /// The errors in the guide's earlier versions, each at its line in the
    /// Markdown.
    func earlierFaults(in guide: Guide) throws -> [GuideError] {
        let sections = guide.earlierSections
        guard !sections.isEmpty else { return [] }
        let directory = root.appendingPathComponent(".build/earlier/\(guide.module)")
        try? FileManager.default.removeItem(at: directory)
        let flags = products.compilerFlags()
        var faults: [GuideError] = []
        for section in sections {
            let files = guide.files(after: section)
            let folder = directory.appendingPathComponent("\(section)")
            let output = try compile(files, of: guide, in: folder, flags: flags)
            guard output.failed else { continue }
            let found = guide.places(in: output.text, samples: files).map {
                GuideError(file: "source/\(guide.slug).md", line: $0.line, message: $0.message)
            }
            let start = guide.versions.first { $0.section == section }?.sample.origins.first?.line ?? 1
            faults += found.isEmpty ? [unexplained(guide, line: start, output.text)] : found
        }
        return faults.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func unexplained(_ guide: Guide, line: Int, _ log: String) -> GuideError {
        GuideError(
            file: "source/\(guide.slug).md", line: line,
            message: "this section's files do not compile: \(Self.errors(in: log).first ?? log)")
    }

    private func compile(
        _ block: FailingBlock, of guide: Guide, in folder: URL, flags: [String]
    ) throws -> (text: String, failed: Bool) {
        var files = guide.files(after: block.section)
        files[block.name] = block.sample
        return try compile(files, of: guide, in: folder, flags: flags)
    }

    private func compile(
        _ files: [String: Sample], of guide: Guide, in folder: URL, flags: [String]
    ) throws -> (text: String, failed: Bool) {
        var sources: [String] = []
        for (index, (name, sample)) in files.sorted(by: { $0.key < $1.key }).enumerated() {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sample.source.write(to: file, atomically: true, encoding: .utf8)
            guard file.pathExtension != "swift" else {
                sources.append(file.path)
                continue
            }
            // As the build plugin runs it: the view path is what follows `views/`.
            let generated = folder.appendingPathComponent("Template\(index).swift")
            let view = name.firstRange(of: "views/").map { String(name[$0.upperBound...]) } ?? name
            let result = try run([products.templateCompiler.path, file.path, generated.path, view])
            if result.failed { return result }
            sources.append(generated.path)
        }
        let cache = root.appendingPathComponent(".build/failing/ModuleCache").path
        // One line for each error, whatever the toolchain's default style.
        return try run(
            ["swiftc", "-typecheck", "-swift-version", "6", "-diagnostic-style", "llvm"]
                + ["-module-name", "\(guide.module)Failing", "-module-cache-path", cache] + flags + sources)
    }

    private func run(_ command: [String]) throws -> (text: String, failed: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus != 0)
    }
}
