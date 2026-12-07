import ArgumentParser
import Foundation

/// `cumulus g auth [directory] [--force | --skip]`: generates `User`,
/// `Session`, sign-in, sign-out and first-user setup into a Cumulus app,
/// prints a status line per file (`create`, `identical`, `skip`, `force`),
/// then the lines to add by hand (ADR 0029 §5).
///
/// Rails analogue: `bin/rails generate authentication`. The divergences:
/// it edits no existing file — routes, models and the secrets call are
/// printed, because Swift source has no safe place to insert them; a file
/// that exists with other bytes refuses the run unless `--skip` keeps it or
/// `--force` overwrites it (ADR 0033 decision 2), where Rails prompts; and
/// passwords are Vapor's bcrypt rather than `has_secure_password`.
struct GenerateAuth: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "auth",
        abstract: "Generate sign-in, sign-out and first-user setup into the application."
    )

    @Argument(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
    }

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        for outcome in try AuthGenerator(app: app).generate(policy: write.policy()) {
            print(outcome.line)
        }
        let manifest =
            (try? String(contentsOf: app.appendingPathComponent("Package.swift"), encoding: .utf8)) ?? ""
        print(AuthGenerator.instructions(manifest: manifest))
    }
}
