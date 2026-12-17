#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// The `vips thumbnail` command line for one variant, the environment the
/// child gets, and where `vips` is found (ADR 0069 decision 1; ADR 0084
/// decisions G3, G4 and G8, each flag pinned by the libvips 8.15.1 probe in
/// `docs/demos/m5/image-variants/`). Pure: nothing here runs a process.
///
/// | Transform | Command |
/// |---|---|
/// | `.limit(width: w, …)` | `vips thumbnail <in> <out>[<save>] w --height 10000000 --size down …` |
/// | `.fill(width: w, height: h, …)` | `vips thumbnail <in> <out>[<save>] w --height h --crop centre …` |
///
/// and both end `--fail-on truncated --export-profile srgb --vips-cache-max=0`.
///
/// - `--height 10000000`: `--height` defaults to the width, so without it a
///   portrait would fit a square (576×768 at width 768, not 768×1024).
///   Rails' `resize_to_limit [w, nil]` passes `Vips::MAX_COORD`, the same
///   number.
/// - `--size down`: `limit` never upscales; `fill`, as Rails'
///   `resize_to_fill`, does.
/// - `--fail-on truncated`: by default vips turns a truncated JPEG into a
///   variant with a grey lower part and exits 0.
/// - `--export-profile srgb`: the save strips the ICC profile, so a Display
///   P3 photo is converted to sRGB first or its colours dull.
/// - `<save>` is `Q=<quality>,keep=none` for a WebP quality and `keep=none`
///   otherwise: every variant drops EXIF, GPS and XMP (ADR 0069 decision 8).
///   `keep` is 8.15's spelling; `strip` is its deprecated alias.
///
/// Every path is absolute and built by ``DiskLayout`` from a key, so no
/// argument can begin with `-`, and the extension of `output` picks the
/// saver.
enum VipsCommand {
    /// The height a `limit` passes: large enough never to bind.
    static let unboundedHeight = 10_000_000

    /// The arguments after the executable for building `transform` from `input` into
    /// `output`.
    static func arguments(for transform: ImageTransform, input: String, output: String) -> [String] {
        let saveOptions: String
        if case .webp(let quality) = transform.format {
            saveOptions = "Q=\(quality),keep=none"
        } else {
            saveOptions = "keep=none"
        }
        var arguments = ["thumbnail", input, output + "[" + saveOptions + "]", String(transform.width)]
        switch transform {
        case .limit:
            arguments += ["--height", String(unboundedHeight), "--size", "down"]
        case .fill(_, let height, _):
            arguments += ["--height", String(height), "--crop", "centre"]
        }
        arguments += ["--fail-on", "truncated", "--export-profile", "srgb", "--vips-cache-max=0"]
        return arguments
    }

    /// The child's whole environment: nothing is inherited, so the server's
    /// secrets (`SECRET_KEY_BASE`, `MONGO_URL`, API keys) never reach a
    /// process decoding hostile input. One thread per child (N children
    /// run at once), loaders libvips marks untrusted (ImageMagick, PDF,
    /// SVG) refused, scratch files under the root.
    static func environment(temporaryDirectory: String) -> [String: String] {
        [
            "VIPS_CONCURRENCY": "1", "VIPS_BLOCK_UNTRUSTED": "1", "TMPDIR": temporaryDirectory,
            "LANG": "C",
        ]
    }

    /// The first regular, executable file named `vips` in the absolute
    /// directories of `path` (a `PATH` value), or `nil`. Relative and empty
    /// entries are skipped.
    static func find(onPath path: String) -> String? {
        for directory in path.split(separator: ":") where directory.hasPrefix("/") {
            let candidate = String(directory) + (directory.hasSuffix("/") ? "vips" : "/vips")
            var status = stat()
            guard stat(candidate, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG,
                access(candidate, X_OK) == 0
            else { continue }
            return candidate
        }
        return nil
    }
}
