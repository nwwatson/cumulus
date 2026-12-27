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
/// `--force` overwrites it (ADR 0033 decision 2), where Rails prompts —
/// except `app/models/Current.swift`, created only when missing and kept
/// under every policy (ADR 0035); and passwords are Vapor's bcrypt rather
/// than `has_secure_password`.
struct GenerateAuth: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "auth",
        abstract: "Generate sign-in, sign-out and first-user setup into the application.",
        discussion: "An existing app/models/Current.swift is kept, even with --force."
    )

    @Argument(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
    }

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        let generator = AuthGenerator(app: app)
        let outcomes = try generator.generate(policy: write.policy())
        let manifest =
            (try? String(contentsOf: app.appendingPathComponent("Package.swift"), encoding: .utf8)) ?? ""
        let configure =
            (try? String(
                contentsOf: app.appendingPathComponent("app/config/configure.swift"), encoding: .utf8))
            ?? ""
        print(generator.report(outcomes: outcomes, manifest: manifest, configure: configure))
    }
}
