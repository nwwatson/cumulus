/// Writes `app/jobs/<Name>Job.swift` and its test for `cumulus g job`
/// (ADR 0040 §10). Rails analogue: the `job.rb` and `job_test.rb` templates
/// of `bin/rails generate job`, with the struct's fields standing in for
/// `perform`'s positional arguments.
enum JobEmitter {
    /// `app/jobs/SendNewsletterJob.swift`.
    static func path(_ type: String) -> String { "app/jobs/\(type).swift" }

    /// `Tests/AppTests/SendNewsletterJobTests.swift`.
    static func testPath(_ type: String) -> String { "Tests/AppTests/\(type)Tests.swift" }

    /// The job file: a `Job` struct with one stored field per spec and an
    /// empty `perform`. `CumulusQueue` is always imported (without it `Job`
    /// resolves to the standard library's), `CumulusData` for a reference
    /// and `Foundation` for a `datetime`.
    static func job(_ type: String, fields: [FieldSpec]) -> String {
        var lines = imports(fields, always: ["CumulusQueue"]) + [""]
        lines += SwiftLayout.docComment(
            "A background job. Rails analogue: `app/jobs/\(GeneratorNames.underscore(type)).rb`, from "
                + "`bin/rails generate job`. Enqueue it with `try await req.queue.enqueue(\(type)(…))`. "
                + "Delivery is at-least-once, so `perform` must be idempotent.",
            indent: 0)
        lines.append("struct \(type): Job {")
        for field in fields { lines.append("    var \(field.name): \(field.swiftType)") }
        if !fields.isEmpty { lines.append("") }
        lines += [
            "    func perform(_ job: JobContext) async throws {",
            "        // Do the work here: `job.db` is the database, `job.now` the claim instant.",
            "    }",
            "}",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// The test file: enqueues the job with a sample value for every field,
    /// drains the queue and expects it empty. It fails with "not registered"
    /// until the job is listed in `app.cumulus.queue.jobs`.
    static func tests(_ type: String, fields: [FieldSpec]) -> String {
        var lines = imports(
            fields, always: ["CumulusQueue", "CumulusTesting", "Testing", "Vapor", "VaporTesting"])
        lines += ["", "@testable import App", ""]
        lines += SwiftLayout.docComment(
            "Enqueues `\(type)` and drains the queue. It boots through `configure`, so it needs the test "
                + "database (`CUMULUS_TEST_MONGO_URL`), and fails with \"not registered\" until the job is "
                + "listed in `app.cumulus.queue.jobs`. Rails analogue: "
                + "`test/jobs/\(GeneratorNames.underscore(type))_test.rb`.",
            indent: 0)
        lines += [
            "@Suite(\"\(type)\")",
            "struct \(type)Tests {",
            "    @Test(\"is registered and performs\")",
            "    func performs() async throws {",
            "        try await withApp(configure: configure) { app in",
        ]
        let job = SwiftExpression.call(
            "\(type)(", fields.map { .text("\($0.name): \(sample($0))") }, ")")
        lines += SwiftLayout.layout(
            .call("try await app.cumulus.queue.enqueue(", [job], ")"), indent: 12)
        lines.append("            try await app.cumulus.queue.performEnqueued()")
        let expectation = "            #expect(try await app.cumulus.queue.enqueued(\(type).self).isEmpty)"
        if expectation.count <= SwiftLayout.lineLength {
            lines.append(expectation)
        } else {
            // A long name: bind the pending jobs first, so the call can break.
            lines += SwiftLayout.layout(
                .call("let pending = try await app.cumulus.queue.enqueued(", [.text("\(type).self")], ")"),
                indent: 12)
            lines.append("            #expect(pending.isEmpty)")
        }
        lines += [
            "        }",
            "    }",
            "}",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// The imports, sorted, with `always` and what the fields need.
    private static func imports(_ fields: [FieldSpec], always: [String]) -> [String] {
        var modules = Set(always)
        if fields.contains(where: { $0.type == .references }) { modules.insert("CumulusData") }
        if fields.contains(where: { $0.type == .datetime }) { modules.insert("Foundation") }
        return modules.sorted().map { "import \($0)" }
    }

    /// The value the test gives a field.
    static func sample(_ field: FieldSpec) -> String {
        switch field.type {
        case .string, .text: "\"value\""
        case .int: "1"
        case .double: "1.5"
        case .bool: "true"
        case .datetime: "Date(timeIntervalSince1970: 0)"
        case .references: "ObjectID()"
        }
    }
}
