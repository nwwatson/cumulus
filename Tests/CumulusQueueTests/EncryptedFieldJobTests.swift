import CumulusCore
import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import Testing
import Vapor

// ADR 0073 decision 8's `encryptedFieldInJob`: a job decrypts and encrypts an
// `EncryptedString` with `job.application.cumulus.secrets` — no `Request`
// anywhere. Lives here, not in CumulusDataTests, because that target does
// not depend on CumulusQueue. Runs in its own scratch database (`withQueue`).

@Model("encrypted_job_probes")
private struct SecretHolder {
    var id: ObjectID
    var signingSecret: EncryptedString
}

/// Loads the holder, decrypts its secret, and saves a new secret derived
/// from the old plaintext — what a delivery job or a regenerate job does.
private struct RotateSecretJob: Job {
    var holderID: ObjectID

    func perform(_ job: JobContext) async throws {
        guard var holder = try await SecretHolder.where(\.id == holderID).first(on: job.db) else { return }
        let secrets = job.application.cumulus.secrets
        let old = try holder.decrypt(\.signingSecret, with: secrets)
        holder.signingSecret = try EncryptedString(
            old + "-rotated", for: \SecretHolder.signingSecret, of: holder.id, with: secrets)
        try await holder.save(on: job.db)
    }
}

@Suite(
    "Encrypted field in a job",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct EncryptedFieldJobTests {
    @Test("a job decrypts and re-encrypts with JobContext.application's secrets")
    func encryptedFieldInJob() async throws {
        try await withQueue(jobs: [RotateSecretJob.self]) { app, db in
            try app.cumulus.secrets.configureEncryption()
            let secrets = app.cumulus.secrets
            let id = ObjectID()
            var holder = SecretHolder(
                id: id,
                signingSecret: try EncryptedString(
                    "job-secret", for: \SecretHolder.signingSecret, of: id, with: secrets))
            try await holder.create(on: db)

            try await app.cumulus.queue.enqueue(RotateSecretJob(holderID: id))
            try await app.cumulus.queue.performEnqueued()

            let stored = try await SecretHolder.find(\.id, id, on: db)
            #expect(try stored.decrypt(\.signingSecret, with: secrets) == "job-secret-rotated")
        }
    }
}
