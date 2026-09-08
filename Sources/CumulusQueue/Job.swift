/// A background job: a Codable payload plus behavior. Stored in MongoDB and
/// claimed atomically by workers (Solid Queue philosophy — no Redis).
/// Retry policy, scheduling, and recurring jobs arrive in M3.
public protocol Job: Codable, Sendable {
    static var queue: String { get }
    func perform() async throws
}

extension Job {
    public static var queue: String { "default" }
}
