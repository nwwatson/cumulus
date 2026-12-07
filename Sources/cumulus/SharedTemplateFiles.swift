import Foundation

/// The two files `cumulus g scaffold` shares with `cumulus g auth`, read
/// from the one `AuthTemplate` resource so the generators cannot drift
/// apart byte-wise (ADR 0033 decision 1). A scaffold run after `g auth`
/// finds both `identical`.
enum SharedTemplateFiles {
    /// The path of the error box both generators write.
    static let formErrorsPath = "app/views/components/form_errors.html"

    /// The bytes of `app/views/components/form_errors.html`.
    static func formErrors() throws -> Data {
        try Data(contentsOf: AuthGenerator.templateRoot().appendingPathComponent(formErrorsPath))
    }

    /// The namespace enum for `names.namespace`: AuthTemplate's
    /// `app/controllers/admin/Admin.swift` with `Admin` replaced by the
    /// namespace's type name and `admin` by its snake-case name. For
    /// `admin` that changes nothing, so the bytes are AuthTemplate's.
    /// `nil` without a namespace.
    static func namespaceEnum(_ names: GeneratorNames) throws -> GeneratedFile? {
        guard let path = names.namespaceEnumPath, let type = names.namespace,
            let snake = names.namespaceSnake
        else { return nil }
        let source = try String(
            contentsOf: AuthGenerator.templateRoot().appendingPathComponent(
                "app/controllers/admin/Admin.swift"),
            encoding: .utf8)
        let text =
            source
            .replacingOccurrences(of: "Admin", with: type)
            .replacingOccurrences(of: "admin", with: snake)
        return GeneratedFile(path: path, text: text)
    }
}
