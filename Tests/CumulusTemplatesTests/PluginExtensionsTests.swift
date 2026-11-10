import Foundation
import Testing

@testable import CumulusTemplates

/// Tripwire for the one duplicated list in the template pipeline.
///
/// A build-tool plugin cannot import package targets, so
/// `Plugins/CumulusTemplatePlugin/Plugin.swift` restates the template
/// extensions as a literal array. Nothing else fails when it drifts from
/// ``TemplateFormat``: a format added only to `TemplateFormat` is never
/// discovered (SwiftPM just reports an unhandled file), and one added only
/// to the plugin is compiled as HTML, because `TemplateFormat(viewPath:)`
/// falls back to `.html`. Neither is loud, so this reads the plugin's source
/// and pins the two lists together (#173, PR #176 review).
@Suite("Plugin extension list")
struct PluginExtensionsTests {
    /// `Plugins/CumulusTemplatePlugin/Plugin.swift`, found relative to this file.
    private static let pluginURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CumulusTemplatesTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // repository root
        .appendingPathComponent("Plugins/CumulusTemplatePlugin/Plugin.swift")

    /// The quoted strings in the plugin's `private static let extensions = [...]`.
    private static func pluginExtensions() throws -> [String] {
        let source = try String(contentsOf: pluginURL, encoding: .utf8)
        let marker = "private static let extensions = ["
        let start = try #require(
            source.range(of: marker),
            "Plugin.swift no longer declares `\(marker)…]` — update this tripwire")
        let tail = source[start.upperBound...]
        let end = try #require(tail.firstIndex(of: "]"), "unterminated extensions array")
        return tail[..<end]
            .split(separator: "\"", omittingEmptySubsequences: false)
            .enumerated()
            .filter { $0.offset % 2 == 1 }  // the text between each pair of quotes
            .map { String($0.element) }
    }

    @Test("the plugin discovers exactly the formats TemplateFormat knows")
    func pluginListMatchesTemplateFormat() throws {
        let plugin = try Self.pluginExtensions()
        let compiler = TemplateFormat.allCases.map(\.rawValue)

        #expect(Set(plugin) == Set(compiler))
        #expect(plugin.count == Set(plugin).count, "duplicate extension in Plugin.swift")
    }
}
