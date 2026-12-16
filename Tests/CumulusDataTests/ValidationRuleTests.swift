import Foundation
import Testing

@testable import CumulusData

// The rules and the error value of #204 (ADR 0026 decisions 2 to 4 and 6,
// ADR 0030) without a database: the pure rules through `passes`, the error
// value, and the duplicate-key parser on literal server messages.

@Model("rule_posts")
private struct RulePost {
    var id: ObjectID
    var title: String = ""
    var subtitle: String?
    var tags: [String] = []
    var publishedAt: Date?
}

@Embedded
private struct SEO {
    var title: String = ""
    var slug: String = ""
}

@Model("error_posts")
private struct ErrorPost {
    var id: ObjectID
    var title: String = ""
    var slug: String = ""
    var position: Int = 0
    var seo: SEO = SEO()

    static var indexes: [Index<ErrorPost>] {
        [
            Index(\.slug, unique: true), Index(\.seo.slug, unique: true),
            Index(\.title, \.slug, unique: true), Index(\.position),
        ]
    }
}

@Model("custom_message_posts")
private struct CustomMessagePost {
    var id: ObjectID
    var slug: String = ""

    static var indexes: [Index<CustomMessagePost>] { [Index(\.slug, unique: true)] }
    static var validations: [ValidationRule<CustomMessagePost>] {
        [.presence(\.slug, message: "is missing"), .unique(\.slug, message: "belongs to another post")]
    }
}

private enum Slug {
    static var format: Regex<Substring> { /[a-z0-9]+(?:-[a-z0-9]+)*/ }
}

private func titled(_ title: String) -> RulePost { RulePost(id: ObjectID(), title: title) }
private func subtitled(_ subtitle: String?) -> RulePost { RulePost(id: ObjectID(), subtitle: subtitle) }

/// What a pure rule says about `post`; a rule without a pure check fails the test.
private func passes(_ rule: ValidationRule<RulePost>, _ post: RulePost) throws -> Bool {
    let check = try #require(rule.passes)
    return check(post)
}

@Suite("Validation rules")
struct ValidationRuleTests {
    @Test("presence over String: any non-blank text passes")
    func presenceOverString() throws {
        let rule = ValidationRule<RulePost>.presence(\.title)
        #expect(rule.kind == .presence)
        #expect(rule.field == "title")
        #expect(rule.message == "can't be blank")
        #expect(try passes(rule, titled("x")))
        #expect(try !passes(rule, titled("")))
        #expect(try !passes(rule, titled(" \n\t")))
    }

    @Test("presence over String?: nil and blank fail")
    func presenceOverOptionalString() throws {
        let rule = ValidationRule<RulePost>.presence(\.subtitle)
        #expect(rule.field == "subtitle")
        #expect(rule.message == "can't be blank")
        #expect(try passes(rule, subtitled("x")))
        #expect(try !passes(rule, subtitled(nil)))
        #expect(try !passes(rule, subtitled("")))
        #expect(try !passes(rule, subtitled("  ")))
    }

    @Test("presence over another optional: nil fails")
    func presenceOverOptional() throws {
        let rule = ValidationRule<RulePost>.presence(\.publishedAt)
        #expect(rule.field == "publishedAt")
        #expect(rule.message == "can't be blank")
        #expect(try passes(rule, RulePost(id: ObjectID(), publishedAt: Date(timeIntervalSince1970: 0))))
        #expect(try !passes(rule, RulePost(id: ObjectID(), publishedAt: nil)))
    }

    @Test("presence over an array: empty fails")
    func presenceOverArray() throws {
        let rule = ValidationRule<RulePost>.presence(\.tags)
        #expect(rule.field == "tags")
        #expect(rule.message == "can't be blank")
        #expect(try passes(rule, RulePost(id: ObjectID(), tags: ["swift"])))
        #expect(try !passes(rule, RulePost(id: ObjectID(), tags: [])))
    }

    @Test("length max: at the bound passes, one over fails, blank passes")
    func lengthMax() throws {
        let required = ValidationRule<RulePost>.length(\.title, max: 160)
        #expect(required.kind == .length)
        #expect(required.field == "title")
        #expect(required.message == "is too long (maximum is 160 characters)")
        #expect(try passes(required, titled(String(repeating: "x", count: 160))))
        #expect(try !passes(required, titled(String(repeating: "x", count: 161))))
        #expect(try passes(required, titled("")))
        #expect(try passes(required, titled(String(repeating: " ", count: 161))))

        let optional = ValidationRule<RulePost>.length(\.subtitle, max: 2)
        #expect(optional.field == "subtitle")
        #expect(optional.message == "is too long (maximum is 2 characters)")
        #expect(try passes(optional, subtitled("xx")))
        #expect(try !passes(optional, subtitled("xxx")))
        #expect(try passes(optional, subtitled(nil)))
        #expect(try passes(optional, subtitled("")))
        #expect(try passes(optional, subtitled("   ")))

        let one = ValidationRule<RulePost>.length(\.title, max: 1)
        #expect(one.message == "is too long (maximum is 1 character)")
    }

    @Test("length min: at the bound passes, one under fails, blank passes")
    func lengthMin() throws {
        let required = ValidationRule<RulePost>.length(\.title, min: 12)
        #expect(required.kind == .length)
        #expect(required.field == "title")
        #expect(required.message == "is too short (minimum is 12 characters)")
        #expect(try passes(required, titled(String(repeating: "x", count: 12))))
        #expect(try !passes(required, titled(String(repeating: "x", count: 11))))
        #expect(try passes(required, titled("")))
        #expect(try passes(required, titled(" ")))

        let optional = ValidationRule<RulePost>.length(\.subtitle, min: 2)
        #expect(optional.field == "subtitle")
        #expect(try passes(optional, subtitled("xx")))
        #expect(try !passes(optional, subtitled("x")))
        #expect(try passes(optional, subtitled(nil)))
        #expect(try passes(optional, subtitled("")))
        #expect(try passes(optional, subtitled(" ")))

        let one = ValidationRule<RulePost>.length(\.title, min: 1)
        #expect(one.message == "is too short (minimum is 1 character)")
    }

    @Test("length counts Characters, so a family emoji is one (ADR 0030 decision 7)")
    func lengthCountsCharacters() throws {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        #expect(try passes(.length(\.title, max: 1), titled(family)))
        #expect(try !passes(.length(\.title, min: 2), titled(family)))
    }

    @Test("format: the whole string must match, blank passes")
    func format() throws {
        let required = ValidationRule<RulePost>.format(\.title, Slug.format)
        #expect(required.kind == .format)
        #expect(required.field == "title")
        #expect(required.message == "is invalid")
        for good in ["a", "hello-world-2", "", "  "] {
            #expect(try passes(required, titled(good)), "\(good)")
        }
        for bad in ["Hello", "a--b", "-a", "a-", "a\n"] {
            #expect(try !passes(required, titled(bad)), "\(bad)")
        }

        let optional = ValidationRule<RulePost>.format(\.subtitle, /[a-z]+/)
        #expect(optional.field == "subtitle")
        #expect(try passes(optional, subtitled("abc")))
        #expect(try !passes(optional, subtitled("ABC")))
        #expect(try passes(optional, subtitled(nil)))
        #expect(try passes(optional, subtitled("")))
        #expect(try passes(optional, subtitled("  ")))
    }

    @Test("message: replaces the default")
    func messageReplacesTheDefault() {
        let rules: [ValidationRule<RulePost>] = [
            .presence(\.title, message: "mine"),
            .presence(\.subtitle, message: "mine"),
            .presence(\.publishedAt, message: "mine"),
            .presence(\.tags, message: "mine"),
            .length(\.title, max: 3, message: "mine"),
            .length(\.subtitle, max: 3, message: "mine"),
            .length(\.title, min: 3, message: "mine"),
            .length(\.subtitle, min: 3, message: "mine"),
            .format(\.title, Slug.format, message: "mine"),
            .format(\.subtitle, Slug.format, message: "mine"),
            .unique(\.title, message: "mine"),
            .unique(\.subtitle, message: "mine"),
        ]
        for rule in rules {
            #expect(rule.message == "mine", "\(rule.kind)")
        }
    }

    @Test("unique and custom have no pure check; unique records its field")
    func uniqueAndCustomHaveNoPureCheck() {
        let unique = ValidationRule<RulePost>.unique(\.title)
        #expect(unique.kind == .unique)
        #expect(unique.passes == nil)
        #expect(unique.field == "title")
        #expect(unique.message == "has already been taken")

        let optional = ValidationRule<RulePost>.unique(\.subtitle)
        #expect(optional.kind == .unique)
        #expect(optional.passes == nil)
        #expect(optional.field == "subtitle")
        #expect(optional.message == "has already been taken")

        let custom = ValidationRule<RulePost>.custom { _, _, _ in }
        #expect(custom.kind == .custom)
        #expect(custom.passes == nil)
        #expect(custom.field == nil)
        #expect(custom.message == nil)
    }
}

@Suite("Validation errors")
struct ValidationErrorsTests {
    @Test(
        "a field path humanizes as Rails' full messages do",
        arguments: [
            ("title", "Title"),
            ("metaDescription", "Meta description"),
            ("seo.title", "Seo title"),
            ("_id", "Id"),
            ("bodyHTML", "Body html"),
            ("HTMLBody", "Html body"),
            ("authorID", "Author id"),
            ("snake_case", "Snake case"),
        ])
    func humanizes(path: String, expected: String) {
        #expect(ValidationErrors<ErrorPost>.humanized(FieldPath(path)) == expected)
    }

    @Test("errors read back by KeyPath, in the order they were added")
    func errorsReadBackByKeyPath() {
        var errors = ValidationErrors<ErrorPost>()
        #expect(errors.isEmpty)
        errors.add(\.title, "can't be blank")
        errors.add(\.title, "is too short")
        #expect(!errors.isEmpty)
        #expect(errors[\.title] == ["can't be blank", "is too short"])
        #expect(errors[\.slug] == [])
    }

    @Test("a base error has no prefix and belongs to no field")
    func baseErrors() {
        var errors = ValidationErrors<ErrorPost>()
        errors.add(base: "The post is locked")
        #expect(!errors.isEmpty)
        #expect(errors.fullMessages == ["The post is locked"])
        #expect(errors[\.title] == [])
        #expect(errors[\.slug] == [])
    }

    @Test("in a JSON error group, ValidationFailed is a 422 whose message is to_sentence (ADR 0070)")
    func validationFailedJSONMessage() {
        var errors = ValidationErrors<ErrorPost>()
        errors.add(\.title, "can't be blank")
        #expect(ValidationFailed(errors: errors).message == "Title can't be blank")
        #expect(ValidationFailed(errors: errors).status == .unprocessableEntity)
        errors.add(\.slug, "has already been taken")
        #expect(
            ValidationFailed(errors: errors).message == "Title can't be blank and Slug has already been taken"
        )
        errors.add(base: "The post is locked")
        #expect(
            ValidationFailed(errors: errors).message
                == "Title can't be blank, Slug has already been taken, and The post is locked")
    }

    @Test("in a JSON error group, ModelNotFound is a 404 naming the model only (ADR 0070)")
    func modelNotFoundJSONMessage() {
        let missing = ModelNotFound<ErrorPost>(id: ObjectID())
        #expect(missing.message == "ErrorPost not found")
        #expect(missing.status == .notFound)
    }

    @Test("fullMessages keeps insertion order, Rails' wording")
    func fullMessagesKeepOrder() {
        var errors = ValidationErrors<ErrorPost>()
        errors.add(\.title, "can't be blank")
        errors.add(\.slug, "has already been taken")
        #expect(errors.fullMessages == ["Title can't be blank", "Slug has already been taken"])
    }

    @Test("an embedded field reads back and humanizes")
    func embeddedField() {
        var errors = ValidationErrors<ErrorPost>()
        errors.add(\.seo.title, "can't be blank")
        #expect(errors[\.seo.title] == ["can't be blank"])
        #expect(errors[\.title] == [])
        #expect(errors.fullMessages == ["Seo title can't be blank"])
    }

    @Test("ValidationFailed describes itself as Rails' RecordInvalid does")
    func failedDescription() {
        var errors = ValidationErrors<ErrorPost>()
        errors.add(\.title, "can't be blank")
        errors.add(\.slug, "has already been taken")
        let failed = ValidationFailed(errors: errors)
        #expect(failed.errors == errors)
        #expect(
            failed.description == "Validation failed: Title can't be blank, Slug has already been taken")
    }

    // MARK: The duplicate-key parser (ADR 0026 decision 6, ADR 0030 decision 8)

    private static let e11000 = "E11000 duplicate key error collection: "
    private static let onUpdate = "Plan executor error during update :: caused by :: "

    private func failure(_ message: String, code: Int = 11000) -> ValidationErrors<ErrorPost>? {
        ErrorPost.duplicateKeyFailure(code: code, message: message, databaseName: "db")?.errors
    }

    @Test("the insert and update messages both map to the index's field")
    func mapsInsertAndUpdateMessages() {
        let message = Self.e11000 + #"db.error_posts index: slug_1 dup key: { slug: "a" }"#
        for text in [message, Self.onUpdate + message] {
            #expect(failure(text)?[\.slug] == ["has already been taken"], "\(text)")
            #expect(failure(text)?.fullMessages == ["Slug has already been taken"], "\(text)")
        }
    }

    @Test("an embedded index maps to its dotted field")
    func mapsEmbeddedIndex() {
        let errors = failure(Self.e11000 + #"db.error_posts index: seo.slug_1 dup key: { seo.slug: "s" }"#)
        #expect(errors?[\.seo.slug] == ["has already been taken"])
        #expect(errors?[\.slug] == [])
    }

    @Test(
        "any other index, database, collection or code is not mapped",
        arguments: [
            #"db.error_posts index: slug_1_title_1 dup key: { slug: "a", title: "t" }"#,
            #"db.error_posts index: title_1_slug_1 dup key: { title: "t", slug: "a" }"#,
            #"db.error_posts index: _id_ dup key: { _id: 1 }"#,
            #"other.error_posts index: slug_1 dup key: { slug: "a" }"#,
            #"db.other_posts index: slug_1 dup key: { slug: "a" }"#,
            #"db.error_posts index: position_1 dup key: { position: 1 }"#,
        ])
    func doesNotMap(tail: String) {
        #expect(failure(Self.e11000 + tail) == nil)
        #expect(failure(Self.onUpdate + Self.e11000 + tail) == nil)
    }

    @Test("a code other than 11000 is not mapped")
    func otherCodeIsNotMapped() {
        let message = Self.e11000 + #"db.error_posts index: slug_1 dup key: { slug: "a" }"#
        #expect(failure(message, code: 121) == nil)
    }

    @Test("a duplicated value cannot forge another index's message")
    func forgedValueIsNotMapped() {
        let forged = Self.e11000 + "db.error_posts index: slug_1 dup key: "
        let message = Self.e11000 + #"db.error_posts index: title_1_slug_1 dup key: { title: "\#(forged)" }"#
        #expect(failure(message) == nil)
        #expect(failure(Self.onUpdate + message) == nil)
    }

    @Test("the unique rule's message is used when there is one")
    func usesTheRulesMessage() {
        let failed = CustomMessagePost.duplicateKeyFailure(
            code: 11000,
            message: Self.e11000 + #"db.custom_message_posts index: slug_1 dup key: { slug: "a" }"#,
            databaseName: "db")
        #expect(failed?.errors[\.slug] == ["belongs to another post"])
    }
}
