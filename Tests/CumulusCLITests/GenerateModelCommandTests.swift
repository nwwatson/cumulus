import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g model` (ADR 0033).
@Suite("cumulus g model")
struct GenerateModelCommandTests {
    /// ADR 0033's sample command, after `g model`.
    static let sampleArguments = [
        "Post", "title:string", "body:text", "published_at:datetime?", "slug:string:unique",
    ]

    @Test("parses the name, the field specs, --directory, --force and --skip")
    func parsesTheCommand() throws {
        let plain = try #require(
            CumulusCLI.parseAsRoot(["g", "model"] + Self.sampleArguments) as? GenerateModel)
        #expect(plain.name == "Post")
        #expect(plain.fields == Array(Self.sampleArguments.dropFirst()))
        #expect(plain.directory == ".")
        #expect(try plain.write.policy() == .refuse)

        let forced = try #require(
            CumulusCLI.parseAsRoot(["generate", "model", "Tag", "--directory", "app", "--force"])
                as? GenerateModel)
        #expect(forced.fields.isEmpty)
        #expect(forced.directory == "app")
        #expect(try forced.write.policy() == .force)

        let skipped = try #require(CumulusCLI.parseAsRoot(["g", "model", "Tag", "--skip"]) as? GenerateModel)
        #expect(try skipped.write.policy() == .skip)
    }

    @Test("writes ADR 0033's sample model into an app, matching the golden")
    func writesTheSampleModel() throws {
        try GeneratorTestSupport.withApp { app in
            let command = try #require(
                CumulusCLI.parseAsRoot(["g", "model"] + Self.sampleArguments + ["--directory", app.path])
                    as? GenerateModel)
            let (names, fields) = try command.parsed()
            let files = GenerateModel.files(names, fields: fields)
            try command.run()
            for file in files {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
            let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
            let stdout = GeneratedFileWriter.report(
                outcomes, steps: GenerateModel.steps(names, fields: fields))
            try GeneratorTestSupport.expectGolden("model-post", files: files, stdout: stdout)
        }
    }

    @Test("prints the models and db prepare steps only when the model has an index")
    func printsStepsOnlyWithAnIndex() throws {
        let names = try GeneratorNames.model("Post")
        let indexed = GenerateModel.steps(names, fields: [try FieldSpec.parse("slug:string:unique")])
        #expect(indexed == [GenerateModel.modelsStep(names), GenerateModel.prepareStep])
        #expect(GenerateModel.modelsStep(names).contains("add Post.self to `app.cumulus.models`"))
        let referenced = GenerateModel.steps(names, fields: [try FieldSpec.parse("author:references")])
        #expect(referenced.count == 2)
        #expect(GenerateModel.steps(names, fields: [try FieldSpec.parse("title")]).isEmpty)
        #expect(GeneratedFileWriter.report([], steps: []).isEmpty)
    }

    @Test("a model with no fields omits indexes and validations")
    func noFields() throws {
        let source = ModelEmitter.model(try GeneratorNames.model("Tag"), fields: [])
        #expect(!source.contains("indexes"))
        #expect(!source.contains("validations"))
        #expect(source.contains("self.init(id: ObjectID(), createdAt: now, updatedAt: now)"))
    }

    @Test("a reference is always indexed; index adds nothing to it; unique makes it unique")
    func referenceIndexes() throws {
        #expect(ModelEmitter.indexes([try FieldSpec.parse("author:references")]) == [#"Index(\.authorID)"#])
        #expect(
            ModelEmitter.indexes([try FieldSpec.parse("author:references:index")]) == [#"Index(\.authorID)"#])
        #expect(
            ModelEmitter.indexes([try FieldSpec.parse("author:references:unique")])
                == [#"Index(\.authorID, unique: true)"#])
        #expect(ModelEmitter.indexes([try FieldSpec.parse("rank:int:index")]) == [#"Index(\.rank)"#])
    }

    @Test(
        "an optional unique field gets a sparse unique index; nothing else is sparse",
        arguments: [
            ("code:string?:unique", #"Index(\.code, unique: true, sparse: true)"#),
            ("slug:string:unique", #"Index(\.slug, unique: true)"#),
            ("owner:references?:unique", #"Index(\.ownerID, unique: true, sparse: true)"#),
            ("owner:references?", #"Index(\.ownerID)"#),
            ("code:string?:index", #"Index(\.code)"#),
        ])
    func sparseUniqueIndexes(spec: String, index: String) throws {
        #expect(ModelEmitter.indexes([try FieldSpec.parse(spec)]) == [index])
    }

    @Test("refuses a model the fresh app already declares (Author), writing nothing")
    func refusesTheTemplatesAuthor() throws {
        try GeneratorTestSupport.withApp { app in
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand(["g", "model", "Author", "name", "--directory", app.path])
                Issue.record("the generator wrote a second Author into a fresh app")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                #expect(CumulusCLI.message(for: error).hasSuffix(": app/models/Author.swift"))
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)
        }
    }

    @Test("refuses a directory that is not an application, writing nothing")
    func refusesANonApplication() throws {
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let command = try #require(
                CumulusCLI.parseAsRoot(["g", "model", "Post", "title", "--directory", directory.path])
                    as? GenerateModel)
            #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
                try command.run()
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }
}
