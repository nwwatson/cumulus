import Foundation

/// The files `cumulus g scaffold` shares with `cumulus g auth`, read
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

    /// The path of the helper both generators' form tests render through.
    static let renderedPagePath = "Tests/AppTests/RenderedPage.swift"

    /// `Tests/AppTests/RenderedPage.swift`, created only when missing: an app
    /// whose layout reads a `RequestLocal` sets it there (#660).
    static func renderedPage() throws -> GeneratedFile {
        GeneratedFile(
            path: renderedPagePath,
            contents: try Data(
                contentsOf: AuthGenerator.templateRoot().appendingPathComponent(renderedPagePath)),
            createIfMissing: true)
    }

    /// The namespace enum for `names.namespace`: AuthTemplate's
    /// `app/controllers/admin/Admin.swift` with `Admin` replaced by the
    /// namespace's type name and `admin` by the namespace in words, in one
    /// pass so inserted text is never scanned again (`Superadmin` keeps its
    /// `admin`). For `admin` that changes nothing, so the bytes are
    /// AuthTemplate's. `nil` without a namespace.
    static func namespaceEnum(_ names: GeneratorNames) throws -> GeneratedFile? {
        guard let path = names.namespaceEnumPath, let type = names.namespace,
            let words = names.namespaceWords
        else { return nil }
        let source = try String(
            contentsOf: AuthGenerator.templateRoot().appendingPathComponent(
                "app/controllers/admin/Admin.swift"),
            encoding: .utf8)
        let text = source.components(separatedBy: "Admin")
            .map { $0.replacingOccurrences(of: "admin", with: words) }
            .joined(separator: type)
        return GeneratedFile(path: path, text: text)
    }
}
