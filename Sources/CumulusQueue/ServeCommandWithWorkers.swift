import Vapor

/// `App serve`, then the queue's worker and recurring scheduler (ADR 0040
/// §6, §7). Installed in place of Vapor's `serve` — and as the default
/// command when `serve` was, so a bare `App` runs it too — by the queue's
/// install, once `jobs` or `recurring` is set or a framework job is registered.
///
/// Wrapping the command, rather than reading the process's arguments at
/// boot, is how the queue tells `serve` from every other command: `db
/// prepare`, `db seed`, `routes` and `assets build` never run it, a test app
/// never runs a command at all, and the worker and scheduler start only
/// after the server has bound, so a failed bind starts nothing. Help, completion and options
/// (`--port`, `--hostname`) are the wrapped command's.
struct ServeCommandWithWorkers: AnyAsyncCommand {
    /// The command this replaces: Vapor's `ServeCommand`, as registered.
    let serve: any AnyAsyncCommand

    var help: String {
        serve.help
    }

    func run(using context: inout CommandContext) async throws {
        try await serve.run(using: &context)
        let application = context.application
        application.cumulus.queue.worker = QueueWorker.start(application: application)
        application.cumulus.queue.scheduler = RecurringScheduler.start(application: application)
    }

    func outputAutoComplete(using context: inout CommandContext) throws {
        try serve.outputAutoComplete(using: &context)
    }

    func outputHelp(using context: inout CommandContext) throws {
        try serve.outputHelp(using: &context)
    }

    func renderCompletionFunctions(using context: CommandContext, shell: Shell) -> String {
        serve.renderCompletionFunctions(using: context, shell: shell)
    }
}
