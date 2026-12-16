import Foundation
import Synchronization
import Testing
import Vapor

/// The bytes of `Fixtures/webhooks/<name>`, read from the source tree
/// (`Package.swift` excludes `Fixtures/` from the target). See the
/// directory's README for the command that made each file.
func webhookFixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/webhooks/\(name)")
    return try Data(contentsOf: url)
}

/// A fixture holding one line of text (a header or a base64 value), without
/// the trailing newline `base64` writes.
func webhookFixtureLine(_ name: String) throws -> String {
    String(decoding: try webhookFixture(name), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// SplitMix64: a seeded generator, so a property-test failure reproduces.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// One logged line: level, message, and the handler's and the call's
/// metadata merged.
struct WebhookLogLine: Sendable {
    let level: Logger.Level
    let message: String
    let metadata: [String: String]

    /// The message and every metadata key and value, for "never logged"
    /// checks.
    var allText: String {
        ([message] + metadata.flatMap { [$0.key, $0.value] }).joined(separator: "\n")
    }
}

/// Every line logged through a ``WebhookLogHandler``.
final class WebhookLogRecorder: Sendable {
    private let recorded = Mutex<[WebhookLogLine]>([])

    func append(_ line: WebhookLogLine) {
        recorded.withLock { $0.append(line) }
    }

    var lines: [WebhookLogLine] {
        recorded.withLock { $0 }
    }

    /// The `webhook refused` lines.
    var refusals: [WebhookLogLine] {
        lines.filter { $0.message == "webhook refused" }
    }

    func reset() {
        recorded.withLock { $0.removeAll() }
    }
}

/// A `LogHandler` that records level, message and merged metadata into a
/// ``WebhookLogRecorder``. (`CapturingLogHandler` records the message only.)
struct WebhookLogHandler: LogHandler {
    let recorder: WebhookLogRecorder
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        var merged = metadata
        if let provided = metadataProvider?.get() { merged.merge(provided) { _, new in new } }
        if let own = event.metadata { merged.merge(own) { _, new in new } }
        recorder.append(
            WebhookLogLine(
                level: event.level, message: event.message.description,
                metadata: merged.mapValues { $0.description }))
    }
}
