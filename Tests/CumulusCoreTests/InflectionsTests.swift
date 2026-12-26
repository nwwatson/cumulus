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

    /// Expected values are ActiveSupport 8.1.4.1's `parameterize` output.
    @Test(
        "accented letters are spelled in ASCII, as Rails does",
        arguments: [
            ("Café au lait", "cafe-au-lait"),
            ("Cafe\u{301}", "cafe"),
            ("CRÈME BRÛLÉE", "creme-brulee"),
            ("Straße ẞ", "strasse-ss"),
            ("Łódź Ørsted Æon", "lodz-orsted-aeon"),
            ("İstanbul", "istanbul"),
            ("ñandú", "nandu"),
            ("5×5", "5x5"),
            ("aŉ", "a-n"),
            ("^très|Jolie-- ", "tres-jolie"),
            ("it’s café", "it-s-cafe"),
            ("e\u{301}\u{302}x", "e-x"),
            ("Tiếng Việt", "ti-ng-vi-t"),
            ("日本 Tokyo", "tokyo"),
            ("日本語", ""),
            ("Привет мир", ""),
            ("½ ② ﬁ", ""),
            ("👩‍👩‍👧 family", "family"),
            ("K\u{212A}", "kk"),
        ])
    func parameterizesAccentedLetters(_ title: String, _ slug: String) {
        #expect(title.parameterized == slug)
    }

    /// Rails gives `snake_case-tips`, which Prose's own slug format refuses
    /// (ADR 0096).
    @Test func parameterizesUnderscoreAsASeparator() {
        #expect("snake_case tips".parameterized == "snake-case-tips")
        #expect("__init__".parameterized == "init")
    }

    @Test func transliterationTableIsWholeAndASCII() {
        #expect(Transliteration.table.count == 195)
        #expect(Transliteration.table.keys.allSatisfy { !$0.isASCII })
        #expect(Transliteration.table.values.allSatisfy { $0.allSatisfy(\.isASCII) })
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
