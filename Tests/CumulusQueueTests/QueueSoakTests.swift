import ConsoleKit
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// #305: the claim (ADR 0040 §4) at volume. Eight serving apps on one
// scratch database stand in for eight processes; every job inserts a row
// whose `_id` it carries, so a second run of a job — or a second copy of
// it — is a duplicate-key error the job counts instead of throwing. The
// `explain` case reads the claim's plan with 100,000 failed jobs stored.
//
// The suite is gated twice: on a reachable server, and on
// `CUMULUS_QUEUE_SOAK=1`, which `bin/check`'s soak step sets. The plain
// `swift test` run reports it skipped, with the reason, because eight apps
// draining 2,000 jobs load the machine while other suites run in parallel
// (#322 records a queue test that is timing-sensitive under load).

/// What the ``SoakJob``s of one token did.
private struct SoakTally: Sendable {
    var runs = 0
    var duplicates = 0
    /// How many runs saw each attempt number.
    var attempts: [Int: Int] = [:]
    /// The applications whose workers ran a job.
    var applications: Set<ObjectIdentifier> = []
}

private let tallies = Mutex<[String: SoakTally]>([:])

private func tally(_ token: String) -> SoakTally {
    tallies.withLock { $0[token] ?? SoakTally() }
}

/// The collection every ``SoakJob`` inserts its row into.
private let soakRows = "soak_rows"

/// A write error the soak job did not expect.
private struct SoakInsertFailed: Error, CustomStringConvertible {
    var description: String
}

/// Inserts `{ _id: key }` into `soak_rows`. A duplicate key — the job, or
/// a copy of it, already ran — is counted and the job returns normally, so
/// it is not retried and the count stays visible; any other write error
/// throws.
struct SoakJob: Job {
    var token: String
    var key: ObjectID

    func perform(_ job: JobContext) async throws {
        let reply = try await job.db.mongo[soakRows].insert(["_id": key])
        let errors = reply.writeErrors ?? []
        let duplicate = errors.contains { $0.code == 11000 }
        if let other = errors.first(where: { $0.code != 11000 }) {
            throw SoakInsertFailed(description: "soak insert failed: \(other.code) \(other.message)")
        }
        let application = ObjectIdentifier(job.application)
        tallies.withLock { all in
            var entry = all[token] ?? SoakTally()
            if duplicate { entry.duplicates += 1 }
            entry.runs += 1
            entry.attempts[job.attempt, default: 0] += 1
            entry.applications.insert(application)
            all[token] = entry
        }
    }
}

/// Runs `App db prepare` in-process on `app`, returning what it printed.
private func prepare(_ app: Application) async throws -> [String] {
    let group = try #require(app.asyncCommands.commands["db"])
    let console = CapturingConsole()
    var context = CommandContext(console: console, input: CommandInput(arguments: ["App", "prepare"]))
    context.application = app
    try await group.run(using: &context)
    return console.lines
}

/// The `explain` of the claim `JobStore.claim(at:)` sends at `now`: the same
/// filter, sort and update, as a raw `findAndModify`. `explain` modifies
/// nothing. This is a hand copy of `JobStore.claim(at:)`'s query, and that
/// method's doc comment names this test: change the two together.
private func explainClaim(at now: Date, on db: Database) async throws -> Document {
    let findAndModify: Document = [
        "findAndModify": JobRecord.collection,
        "query": ["availableAt": ["$lte": now] as Document] as Document,
        "sort": ["availableAt": 1] as Document,
        "update": [
            "$set": [
                "state": JobRecord.State.running.rawValue,
                "availableAt": now.addingTimeInterval(JobStore.lease),
                "claim": ObjectID(),
            ] as Document,
            "$inc": ["attempts": 1] as Document,
        ] as Document,
        "new": true,
    ]
    let connection = try await db.mongo.pool.next(for: .writable)
    let reply = try await connection.executeEncodable(
        ["explain": findAndModify, "verbosity": "executionStats"] as Document,
        namespace: db.mongo.commandNamespace, sessionId: connection.implicitSessionId)
    let document = try reply.getDocument()
    try #require(number(document["ok"]) == 1, "explain failed: \(document)")
    return document
}

/// One stage of a plan: its name and, for an index scan, the index.
private struct PlanStage: Equatable, CustomStringConvertible {
    var stage: String
    var indexName: String?

    var description: String { indexName.map { "\(stage)(\($0))" } ?? stage }
}

/// The winning plan's stages, root first. Walks `queryPlan` when the server
/// wraps the plan in one, then `inputStage` and `inputStages`.
private func winningStages(_ explain: Document) -> [PlanStage] {
    guard let planner = explain["queryPlanner"] as? Document,
        let winning = planner["winningPlan"] as? Document
    else { return [] }
    var stages: [PlanStage] = []
    func walk(_ node: Document) {
        if let inner = node["queryPlan"] as? Document {
            walk(inner)
            return
        }
        if let stage = node["stage"] as? String {
            stages.append(PlanStage(stage: stage, indexName: node["indexName"] as? String))
        }
        if let input = node["inputStage"] as? Document {
            walk(input)
        }
        if let inputs = node["inputStages"] as? Document {
            for case let input as Document in inputs.values {
                walk(input)
            }
        }
    }
    walk(winning)
    return stages
}

/// A number the server answered in any width: BSON's 32-bit and 64-bit
/// integers decode as `Int32` and `Int`, a double as `Double`.
private func number(_ value: Primitive?) -> Int? {
    switch value {
    case let value as Int32: Int(value)
    case let value as Int: value
    case let value as Double: Int(value)
    default: nil
    }
}

private func executionStat(_ name: String, _ explain: Document) -> Int? {
    number((explain["executionStats"] as? Document)?[name])
}

@Suite(
    "Queue soak",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .enabled(
        if: ProcessInfo.processInfo.environment["CUMULUS_QUEUE_SOAK"] == "1",
        "set CUMULUS_QUEUE_SOAK=1 to run the volume tests (bin/check does; ≈15 s)"),
    .tags(.soak),
    .timeLimit(.minutes(2))
)
struct QueueSoakTests {
    @Test("2,000 jobs, 8 workers at concurrency 4: every job runs exactly once and none is left")
    func soakEveryJobRunsExactlyOnce() async throws {
        let token = newToken()
        let count = 2_000
        try await withServingApps(
            8, jobs: [SoakJob.self], configure: { $0.cumulus.queue.concurrency = 4 }
        ) { apps, db in
            // Every job is stored before any worker starts, so all eight
            // begin against a full queue.
            let queue = apps[0].app.cumulus.queue
            for _ in 0..<count {
                try await queue.enqueue(SoakJob(token: token, key: ObjectID()), on: db)
            }
            #expect(try await JobRecord.count(on: db) == count)

            for served in apps { try await served.app.startup() }
            // A duplicate ends the wait early: the drain may never finish
            // when a claim is broken.
            try await eventually(within: .seconds(90), "the queue drained") {
                if tally(token).duplicates > 0 { return true }
                return try await JobRecord.count(on: db) == 0
            }

            let result = tally(token)
            #expect(result.duplicates == 0)
            #expect(result.runs == count)
            #expect(result.attempts == [1: count])
            #expect(try await db.mongo[soakRows].count() == count)
            // Ready, running and failed at once: nothing is left.
            #expect(try await JobRecord.count(on: db) == 0)
            // The positive control: all eight workers took part.
            #expect(result.applications == Set(apps.map { ObjectIdentifier($0.app) }))
            for (index, served) in apps.enumerated() {
                let loud = served.logs.entries.filter { $0.level >= .warning }
                #expect(loud.isEmpty, "app \(index) logged \(loud.map(\.message))")
            }
        }
    }

    @Test(
        "with 100,000 failed jobs stored the claim plans an index scan of availableAt_1, no collection scan")
    func claimUsesTheSparseIndexAmongFailedJobs() async throws {
        try await withQueue(jobs: [SoakJob.self]) { app, db async throws in
            app.cumulus.models = []
            #expect(try await prepare(app).last == "created 1 index")

            // 100,000 failed jobs: parked, so without `availableAt` or a
            // claim, and absent from the sparse index. The server makes
            // them (`$documents` into `$merge`, one round trip): sending
            // them from a debug-built client took over four minutes.
            let now = t0
            let payload: Document = ["token": "explain", "key": ObjectID()]
            let failed = 100_000
            let failedJob: Document = [
                "name": SoakJob.name, "payload": payload, "state": JobRecord.State.failed.rawValue,
                "attempts": 5, "lastError": "soak insert failed",
                "enqueuedAt": now.addingTimeInterval(-3_600),
                "failedAt": now.addingTimeInterval(-60),
            ]
            let range: Document = ["$range": [Int32(0), Int32(failed)] as Document]
            let generate: Document = [
                "$documents": ["$map": ["input": range, "in": failedJob] as Document] as Document
            ]
            let merge: Document = ["$merge": ["into": JobRecord.collection] as Document]
            let command: Document = [
                "aggregate": Int32(1), "pipeline": [generate, merge] as Document, "cursor": [:] as Document,
            ]
            let connection = try await db.mongo.pool.next(for: .writable)
            try await connection.executeEncodable(
                command, namespace: db.mongo.commandNamespace, sessionId: connection.implicitSessionId
            ).assertOK()
            // 10 ready jobs, due, and 5 running ones whose leases end in 60 s.
            let store = JobStore(db: db)
            var ready: Set<ObjectID> = []
            for index in 0..<10 {
                let id = ObjectID()
                ready.insert(id)
                try await store.insert(
                    JobRecord(
                        id: id, name: SoakJob.name, payload: payload, state: .ready,
                        availableAt: now.addingTimeInterval(TimeInterval(-60 + index)), attempts: 0,
                        enqueuedAt: now.addingTimeInterval(-60)))
            }
            for _ in 0..<5 {
                try await store.insert(
                    JobRecord(
                        id: ObjectID(), name: SoakJob.name, payload: payload, state: .running,
                        availableAt: now.addingTimeInterval(JobStore.lease), attempts: 1, claim: ObjectID(),
                        enqueuedAt: now.addingTimeInterval(-60)))
            }
            #expect(try await JobRecord.count(on: db) == failed + 15)

            let indexed = try await explainClaim(at: now, on: db)
            let stages = winningStages(indexed)
            #expect(!stages.isEmpty, "no stages read from \(indexed)")
            #expect(!stages.contains { $0.stage == "COLLSCAN" }, "plan: \(stages)")
            #expect(
                stages.contains(PlanStage(stage: "IXSCAN", indexName: "availableAt_1")), "plan: \(stages)")
            let docsExamined = try #require(executionStat("totalDocsExamined", indexed))
            let keysExamined = try #require(executionStat("totalKeysExamined", indexed))
            #expect(docsExamined <= 1)
            #expect(keysExamined <= 1)

            // The negative control: without the index the same walker sees
            // a collection scan over every stored job.
            try await db.mongo[JobRecord.collection].dropIndex(.name("availableAt_1"))
            let scanned = try await explainClaim(at: now, on: db)
            #expect(
                winningStages(scanned).contains { $0.stage == "COLLSCAN" }, "plan: \(winningStages(scanned))")
            #expect(try #require(executionStat("totalDocsExamined", scanned)) >= failed)

            // `explain` changed nothing, and the real claim agrees: it takes
            // a ready job.
            #expect(try await prepare(app).last == "created 1 index")
            let claimed = try #require(try await store.claim(at: now))
            #expect(ready.contains(claimed.id))
        }
    }
}
