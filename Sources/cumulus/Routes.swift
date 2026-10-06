import ArgumentParser
import Foundation

/// `cumulus routes [directory]` — prints the app's route table. Rails
/// analogue: `bin/rails routes`. The work happens inside the app binary
/// (`App routes`), the only process that knows the app's routes; this command
/// builds the app and runs it, stdio inherited, so the table and swiftc's
/// diagnostics reach the terminal as they are. The app boots `configure`, so
/// it needs whatever `configure` needs (the database), as `cumulus db
/// prepare` does.
struct Routes: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print the application's route table.",
        discussion: """
            One line per route in registration order: method, path, controller#action (or the \
            controller and declaration site for Root and Get), filters, and the param check. Builds \
            the app first and exits non-zero if it does not compile.
            """
    )

    /// The app's root, resolved as `cumulus dev` resolves it.
    @Argument(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        let builder = Builder(app: app)
        // swiftc's output has already reached the terminal.
        guard try builder.build().succeeded else { throw ExitCode.failure }
        let binary = try builder.binaryPath()

        let process = Process()
        process.executableURL = binary
        process.arguments = Self.appArguments
        process.currentDirectoryURL = app
        let status = try runToCompletion(process)
        if process.terminationReason == .uncaughtSignal { throw ExitCode.failure }
        if status != 0 { throw ExitCode(status) }
    }

    /// What `cumulus routes` passes to `App`: the subcommand, nothing added.
    static let appArguments = ["routes"]
}
