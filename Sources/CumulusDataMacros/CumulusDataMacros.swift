import SwiftCompilerPlugin
import SwiftSyntaxMacros

/// The compiler plugin behind CumulusData's `@Model` and `@Embedded`
/// (ADR 0013). Apps never import this module; `CumulusData` declares the
/// macros and points them here.
@main
struct CumulusDataMacros: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [ModelMacro.self, EmbeddedMacro.self]
}
