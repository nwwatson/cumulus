import Foundation

/// Finding and invoking the Tailwind standalone CLI for `cumulus dev`.
/// Rails analogue: `tailwindcss-rails`' `bin/rails tailwindcss:watch`, the
/// `css:` line of `Procfile.dev` — the same standalone binary, no Node.
///
/// Nothing here installs or pins the binary: it is found or it is not, and
/// `cumulus dev` carries on without it when it is not.
struct Tailwind {
    /// The Tailwind v4 entry stylesheet `cumulus new` generates. v4 is
    /// CSS-first, so this file *is* the configuration; there is no
    /// `tailwind.config.js`.
    static let entryPath = "app/assets/tailwind/application.css"

    /// Where the compiled stylesheet goes (the tailwindcss-rails location,
    /// ADR 0011 decision 3). The generated layout links it as
    /// `context.assetPath("tailwind.css")`, the asset middleware serves
    /// `app/assets/builds/` as a load path, and the generated `.gitignore`
    /// ignores the file.
    static let outputPath = "app/assets/builds/tailwind.css"

    /// The app's entry stylesheet, or `nil` when the app has none.
    static func configuration(in app: URL) -> URL? {
        let entry = app.appendingPathComponent(entryPath)
        return FileManager.default.fileExists(atPath: entry.path) ? entry : nil
    }

    static func output(in app: URL) -> URL {
        app.appendingPathComponent(outputPath)
    }

    /// `bin/tailwindcss` inside the app first, then each directory of
    /// `path` (a `PATH`-style, `:`-separated list), keeping the first
    /// executable file. Resolved by hand so absence is a clean `nil` rather
    /// than `/usr/bin/env`'s exit 127.
    static func locate(in app: URL, path: String) -> URL? {
        let candidates =
            [app.appendingPathComponent("bin/tailwindcss")]
            + path.split(separator: ":").map {
                URL(fileURLWithPath: String($0)).appendingPathComponent("tailwindcss")
            }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The watch command line, executable first. `--watch=always` keeps
    /// watching when stdin is not a terminal, as for a supervised child.
    static func command(binary: URL, input: URL, output: URL) -> [String] {
        [binary.path, "-i", input.path, "-o", output.path, "--watch=always"]
    }
}
