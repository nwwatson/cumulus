import Foundation

/// The compressed copies `App assets build` writes beside the digested files
/// (ADR 0115): `app-<digest>.js.gz` for `app-<digest>.js`.
///
/// Made by the `gzip` program, which the Swift images and macOS have, once
/// per build, so serving one costs less than serving the file itself.
///
/// Rails analogue: none in Propshaft; Sprockets wrote `.gz` files beside the
/// assets, and Rails 8 leaves the job to Thruster.
package enum AssetCompression {
    /// What a compressed copy's name adds to the asset's.
    package static let suffix = ".gz"

    /// The kinds of file that are text. Pictures and fonts are compressed
    /// already.
    private static let extensions: Set<String> = ["css", "js", "json", "map", "mjs", "svg"]

    /// Smaller files are left alone: they fit in one network packet anyway.
    static let minimumSize = 1024

    /// Whether the asset `name`, of `size` bytes, gets a compressed copy.
    static func applies(to name: String, size: Int) -> Bool {
        size >= minimumSize && extensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// The first executable `gzip` in `path`, a `PATH`-style list.
    static func locate(path: String) -> URL? {
        path.split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("gzip") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// `file`'s bytes compressed by `gzip` as small as it can (`-9`), without
    /// the time or the name in the header (`-n`), so the same file always
    /// gives the same bytes.
    static func compressed(_ file: URL, gzip: URL) throws -> Data {
        let process = Process()
        process.executableURL = gzip
        process.arguments = ["-9", "-n", "-c", file.path]
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        var data = Data()
        let status = try Tailwind.runToCompletion(process) {
            data = output.fileHandleForReading.readDataToEndOfFile()
        }
        guard status == 0 else { throw AssetError.compressionFailed(path: file.path, status: status) }
        return data
    }
}
