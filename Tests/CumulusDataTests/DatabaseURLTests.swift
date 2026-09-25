import MongoKitten
import Testing
import Vapor

@testable import CumulusData

/// One row of the environment-resolution table (#103): what boot connects
/// to, given the environment and the process's variables.
struct ResolutionCase: Sendable, CustomTestStringConvertible {
    let environment: Environment
    let variables: [String: String]
    let expected: Result<(url: String, source: DatabaseURL.Source), DatabaseError>

    var testDescription: String {
        "\(environment.name) with \(variables.keys.sorted())"
    }
}

/// `MONGO_URL` / development default / `CUMULUS_TEST_MONGO_URL` resolution
/// and the URL redaction every log line and error message goes through. No
/// MongoDB needed: these are pure functions.
@Suite("Database URL resolution")
struct DatabaseURLTests {
    static let resolutionTable: [ResolutionCase] = [
        ResolutionCase(
            environment: .production, variables: [:],
            expected: .failure(.missingURL(variable: "MONGO_URL", environment: "production"))),
        ResolutionCase(
            environment: .production, variables: ["MONGO_URL": "mongodb://db:27017/prose"],
            expected: .success((url: "mongodb://db:27017/prose", source: .variable("MONGO_URL")))),
        ResolutionCase(
            environment: .custom(name: "staging"), variables: [:],
            expected: .failure(.missingURL(variable: "MONGO_URL", environment: "staging"))),
        ResolutionCase(
            environment: .development, variables: [:],
            expected: .success(
                (url: "mongodb://localhost:27017/hello_development", source: .developmentDefault))),
        ResolutionCase(
            environment: .development, variables: ["MONGO_URL": "mongodb://db:27017/prose"],
            expected: .success((url: "mongodb://db:27017/prose", source: .variable("MONGO_URL")))),
        ResolutionCase(
            environment: .testing, variables: [:],
            expected: .success((url: "mongodb://localhost:27017/hello_test", source: .testingDefault))),
        ResolutionCase(
            environment: .testing,
            variables: ["CUMULUS_TEST_MONGO_URL": "mongodb://localhost:27017/cumulus_test"],
            expected: .success(
                (
                    url: "mongodb://localhost:27017/cumulus_test",
                    source: .variable("CUMULUS_TEST_MONGO_URL")
                ))),
        // A developer's `.env` must not point tests at development data.
        ResolutionCase(
            environment: .testing, variables: ["MONGO_URL": "mongodb://db:27017/prose"],
            expected: .success((url: "mongodb://localhost:27017/hello_test", source: .testingDefault))),
    ]

    @Test("resolves per environment", arguments: resolutionTable)
    func resolvesPerEnvironment(row: ResolutionCase) throws {
        let resolve = {
            try DatabaseURL.resolve(
                environment: row.environment, variables: row.variables, appName: "hello")
        }
        switch row.expected {
        case .success(let expected):
            let resolved = try resolve()
            #expect(resolved.url == expected.url)
            #expect(resolved.source == expected.source)
        case .failure(let expected):
            let error = #expect(throws: DatabaseError.self) { try resolve() }
            #expect(error == expected)
            #expect(error?.description.contains("MONGO_URL") == true)
        }
    }

    @Test(
        "database name table",
        arguments: [("hello", "hello"), ("My-App", "my_app"), ("prose_swift", "prose_swift")])
    func databaseNameTable(appName: String, expected: String) {
        #expect(DatabaseURL.databaseName(for: appName) == expected)
    }

    @Test(
        "redacts credentials",
        arguments: [
            ("mongodb://user:s3cret@db:27017/prose", "mongodb://db:27017/prose", "s3cret"),
            (
                "mongodb+srv://u:p4ss@cluster0.x.mongodb.net/prose?retryWrites=true",
                "mongodb+srv://cluster0.x.mongodb.net/prose", "p4ss"
            ),
            ("mongodb://a:27017,b:27018/x", "mongodb://a:27017,b:27018/x", "@"),
        ]
    )
    func redactsCredentials(url: String, expected: String, secret: String) throws {
        let redacted = DatabaseURL.redacted(try ConnectionSettings(url))
        #expect(redacted == expected)
        #expect(!redacted.contains(secret))
    }

    @Test("invalid URL names the problem, not the secret")
    func invalidURLNamesTheProblemNotTheSecret() {
        let scheme = #expect(throws: DatabaseError.self) {
            try DatabaseURL.settings(from: "postgres://u:s3cret@h/x")
        }
        guard case .invalidURL = scheme else {
            Issue.record("expected .invalidURL, got \(String(describing: scheme))")
            return
        }
        #expect(scheme?.description.contains("s3cret") == false)

        let noDatabase = #expect(throws: DatabaseError.self) {
            try DatabaseURL.settings(from: "mongodb://localhost:27017")
        }
        guard case .invalidURL(let reason) = noDatabase else {
            Issue.record("expected .invalidURL, got \(String(describing: noDatabase))")
            return
        }
        #expect(reason.contains("database name"))
    }
}
