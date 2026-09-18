import Testing

@testable import CumulusTemplates

/// The `#sourceLocation(file:)` spelling the build tool passes (#10): the view
/// path with `/` → `.`, so no two views share a `#fileID`.
@Suite("Pragma file names")
struct PragmaFileNameTests {
    @Test(
        "directory separators become dots",
        arguments: [
            ("posts/show.html", "posts.show.html"),
            ("admin/posts/show.html", "admin.posts.show.html"),
            ("home.html", "home.html"),
        ]
    )
    func directorySeparatorsBecomeDots(viewPath: String, expected: String) {
        #expect(PragmaFileName.derive(fromViewPath: viewPath) == expected)
    }

    @Test("two views with one basename derive distinct names")
    func twoViewsWithOneBasenameDeriveDistinctNames() {
        #expect(
            PragmaFileName.derive(fromViewPath: "posts/show.html")
                != PragmaFileName.derive(fromViewPath: "users/show.html")
        )
    }
}
