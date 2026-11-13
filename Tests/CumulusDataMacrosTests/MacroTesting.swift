import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

@testable import CumulusDataMacros

/// Swift Testing's `assertMacroExpansion`: `SwiftSyntaxMacrosTestSupport`
/// reports through XCTest, so this bridges the generic support's failure
/// handler into `Issue.record`. A failure lands at the calling line with the
/// tool's `-`/`+` diff of expected against actual expansion.
///
/// `compilerAddsConformance` mirrors what swiftc passes as `conformingTo`: the
/// macro's own protocol, unless the struct already declares it (`false`).
func expandsTo(
    _ source: String, _ expected: String, diagnostics: [DiagnosticSpec] = [],
    compilerAddsConformance: Bool = true,
    fileID: StaticString = #fileID, filePath: StaticString = #filePath,
    line: UInt = #line, column: UInt = #column
) {
    assertMacroExpansion(
        source, expandedSource: expected, diagnostics: diagnostics,
        macroSpecs: [
            "Model": MacroSpec(
                type: ModelMacro.self, conformances: compilerAddsConformance ? ["Model"] : []),
            "Embedded": MacroSpec(
                type: EmbeddedMacro.self, conformances: compilerAddsConformance ? ["Embedded"] : []),
        ],
        indentationWidth: .spaces(4),
        failureHandler: { spec in
            Issue.record(
                Comment(rawValue: spec.message),
                sourceLocation: SourceLocation(
                    fileID: spec.location.fileID, filePath: spec.location.filePath,
                    line: spec.location.line, column: spec.location.column))
        },
        fileID: fileID, filePath: filePath, line: line, column: column)
}
