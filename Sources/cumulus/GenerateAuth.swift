import ArgumentParser
import Foundation

/// `cumulus g auth [directory] [--force]`: generates `User`, `Session`,
/// sign-in, sign-out and first-user setup into a Cumulus app, prints a
/// `create` line per file, then the lines to add by hand (ADR 0029 §5).
///
/// Rails analogue: `bin/rails generate authentication`. The divergences:
/// it edits no existing file — routes, models and the secrets call are
/// printed, because Swift source has no safe place to insert them; it
/// refuses to overwrite any file unless `--force` is given, and then prints
/// `force` for each file it replaced; and passwords are Vapor's bcrypt
/// rather than `has_secure_password`.
struct GenerateAuth: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "auth",
        abstract: "Generate sign-in, sign-out and first-user setup into the application."
    )

    @Argument(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @Flag(help: "Overwrite files that already exist.")
    var force = false

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        for written in try AuthGenerator(app: app).generate(force: force) {
            print(written.line)
        }
        let manifest =
            (try? String(contentsOf: app.appendingPathComponent("Package.swift"), encoding: .utf8)) ?? ""
        print(AuthGenerator.instructions(manifest: manifest))
    }
}
