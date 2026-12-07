import ArgumentParser
import Testing

@testable import cumulus_cli

/// ADR 0033 "Field specs": `name[:type[?]][:modifier]`.
@Suite("Field specs")
struct FieldSpecTests {
    @Test(
        "each type maps to its Swift type, required and optional",
        arguments: [
            ("string", "String"), ("text", "String"), ("int", "Int"), ("double", "Double"), ("bool", "Bool"),
            ("datetime", "Date"), ("references", "ObjectID"),
        ])
    func typesMapToSwiftTypes(type: String, swift: String) throws {
        let required = try FieldSpec.parse("x:\(type)")
        #expect(required.swiftType == swift)
        #expect(!required.isOptional)
        guard type != "bool" else { return }
        let optional = try FieldSpec.parse("x:\(type)?")
        #expect(optional.swiftType == swift + "?")
        #expect(optional.isOptional)
    }

    @Test("a bare name is a string")
    func bareNameIsAString() throws {
        #expect(
            try FieldSpec.parse("title")
                == FieldSpec(
                    typedName: "title", name: "title", type: .string, isOptional: false, modifier: nil))
    }

    @Test("names are camelCased; a camelCase name is kept; a reference gains ID")
    func names() throws {
        #expect(try FieldSpec.parse("published_at:datetime?").name == "publishedAt")
        #expect(try FieldSpec.parse("bodyHTML:text").name == "bodyHTML")
        let category = try FieldSpec.parse("category:references")
        #expect(category.name == "categoryID")
        #expect(category.typedName == "category")
    }

    @Test("unique and index parse; any other modifier is refused")
    func modifiers() throws {
        #expect(try FieldSpec.parse("slug:string:unique").modifier == .unique)
        #expect(try FieldSpec.parse("rank:int:index").modifier == .index)
        #expect(throws: FieldSpecError.unknownModifier(spec: "slug:string:uniq", modifier: "uniq")) {
            try FieldSpec.parse("slug:string:uniq")
        }
        // The second part is always the type.
        #expect(throws: FieldSpecError.unknownType(spec: "slug:unique", type: "unique")) {
            try FieldSpec.parse("slug:unique")
        }
    }

    @Test("only a required String gets .presence")
    func presence() throws {
        #expect(try FieldSpec.parse("title").requiresPresence)
        #expect(try FieldSpec.parse("body:text").requiresPresence)
        #expect(!(try FieldSpec.parse("subtitle:text?").requiresPresence))
        #expect(!(try FieldSpec.parse("count:int").requiresPresence))
    }

    @Test(
        "an unknown type is a usage error naming the accepted types",
        arguments: ["model", "scaffold"], ["status:Post.Status", "published_at:date?", "x:uuid"])
    func unknownTypeIsAUsageError(generator: String, spec: String) {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", generator, "Post", spec])
            Issue.record("\(spec) was accepted")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            let message = CumulusCLI.message(for: error)
            for type in FieldType.accepted {
                #expect(message.contains(type), "\(message)")
            }
            if spec.contains(":date?") {
                #expect(message.contains("use datetime"), "\(message)")
            }
            if spec.contains("Post.Status") {
                #expect(message.contains("enums are written by hand"), "\(message)")
            }
        }
    }

    @Test(
        "refuses names that are not lower-case-first identifiers, reserved names and keywords",
        arguments: ["id", "createdAt", "created_at", "updatedAt", "class", "Title", "_x", "1x", "a-b", ""])
    func refusedNames(name: String) {
        #expect(throws: FieldSpecError.self) { try FieldSpec.parse("\(name):string") }
    }

    @Test("refuses bool?, a duplicate Swift name and four parts")
    func refusedSpecs() {
        #expect(throws: FieldSpecError.optionalBool("featured:bool?")) {
            try FieldSpec.parse("featured:bool?")
        }
        #expect(throws: FieldSpecError.duplicateName("title")) {
            try FieldSpec.parse(all: ["title:string", "title:text"])
        }
        #expect(throws: FieldSpecError.duplicateName("categoryID")) {
            try FieldSpec.parse(all: ["category:references", "categoryID:string"])
        }
        #expect(throws: FieldSpecError.tooManyParts("a:string:unique:x")) {
            try FieldSpec.parse("a:string:unique:x")
        }
    }

    @Test("the bool? message says a checkbox cannot send nil")
    func optionalBoolMessage() {
        #expect(
            FieldSpecError.optionalBool("f:bool?").description.contains(
                "a checkbox cannot send nil; use bool"))
    }
}
