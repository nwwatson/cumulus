import Testing

@testable import CumulusCore

@Suite("Inflections")
struct InflectionsTests {
    @Test func parameterizesTitles() {
        #expect("Hello, World!".parameterized == "hello-world")
        #expect("  Swift 6 — Strict!  ".parameterized == "swift-6-strict")
        #expect("already-a-slug".parameterized == "already-a-slug")
        #expect("".parameterized == "")
    }

    @Test func ifEmptyFallsBack() {
        #expect("".ifEmpty(then: "fallback") == "fallback")
        #expect("value".ifEmpty(then: "fallback") == "value")
    }

    @Test func pluralizes() {
        #expect(Inflector.pluralize("post") == "posts")
        #expect(Inflector.pluralize("category") == "categories")
        #expect(Inflector.pluralize("box") == "boxes")
        #expect(Inflector.pluralize("status") == "statuses")
        #expect(Inflector.pluralize("day") == "days")
    }
}
