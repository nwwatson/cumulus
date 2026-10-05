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

    @Test func underscoresCamelCase() {
        #expect("PostsController".underscored == "posts_controller")
        #expect("SiteSettingsController".underscored == "site_settings_controller")
        #expect("Posts".underscored == "posts")
        #expect("posts".underscored == "posts")
        // No acronym rule (Rails has one; nothing in Prose pulls it): every
        // capital starts a word.
        #expect("HTMLPage".underscored == "h_t_m_l_page")
    }
}
