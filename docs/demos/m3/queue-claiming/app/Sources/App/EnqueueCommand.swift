import CumulusCore
import CumulusQueue
import Vapor

/// `App enqueue soak <count> [--sleep-ms N] [--from K]` enqueues `count`
/// ``SoakJob``s keyed K, K+1, …; `App enqueue slow <seconds> [--from K]`
/// enqueues one ``SlowJob`` keyed K. Not `serve`, so it runs no worker.
struct EnqueueCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "kind", help: "soak or slow")
        var kind: String

        @Argument(name: "count", help: "soak: how many jobs; slow: how many seconds the job sleeps")
        var count: Int

        @Option(name: "sleep-ms", help: "soak: how long each job sleeps before inserting")
        var sleepMilliseconds: Int?

        @Option(name: "from", help: "the first job key (default 0)")
        var from: Int?

        init() {}
    }

    var help: String { "Enqueues the #305 probe's jobs" }

    struct UnknownKind: Error, CustomStringConvertible {
        var kind: String
        var description: String { "unknown kind \(kind): give soak or slow" }
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let queue = context.application.cumulus.queue
        let from = signature.from ?? 0
        let started = ContinuousClock.now
        switch signature.kind {
        case "soak":
            let sleep = signature.sleepMilliseconds ?? 0
            for n in from..<(from + signature.count) {
                try await queue.enqueue(SoakJob(n: n, sleepMilliseconds: sleep))
            }
            context.console.print(
                "enqueued \(signature.count) SoakJob (keys \(from)..<\(from + signature.count), sleep \(sleep) ms) in \(ContinuousClock.now - started)"
            )
        case "slow":
            try await queue.enqueue(SlowJob(n: from, seconds: signature.count))
            context.console.print("enqueued 1 SlowJob (key \(from), \(signature.count) s)")
        default:
            throw UnknownKind(kind: signature.kind)
        }
    }
}
