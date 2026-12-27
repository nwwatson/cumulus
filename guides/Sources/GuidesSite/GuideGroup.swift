/// The site's groups and the order of the guides in them (ADR 0110). The order
/// also decides each guide's "Previous" and "Next" links.
///
/// Rails analogue: the Rails Guides' `documents.yaml`. The divergence is that
/// this holds only the order: a guide's title and description are in its
/// Markdown.
struct GuideGroup {
    let name: String
    /// The guides' file names, without `.md`. One with no file yet is left out
    /// of the site.
    let slugs: [String]

    init(_ name: String, _ slugs: [String]) {
        self.name = name
        self.slugs = slugs
    }

    static let all = [
        GuideGroup("Start here", ["getting-started", "installing-cumulus"]),
        GuideGroup(
            "Models",
            [
                "models-basics", "queries", "validations-and-callbacks", "writes",
                "indexes-migrations-and-seeds",
            ]),
        GuideGroup(
            "Views",
            ["the-template-language", "layouts-and-components", "forms", "non-html-templates", "rich-text"]),
        GuideGroup("Controllers", ["routing", "controllers", "sessions-and-sign-in", "turbo"]),
        GuideGroup("Adding features", ["assets", "jobs", "mail", "attachments"]),
        GuideGroup(
            "Shipping your app", ["testing", "security", "the-command-line", "configuring", "deploying"]),
    ]
}

/// A group with the guides that are written.
struct GroupedGuides {
    let name: String
    let guides: [Guide]
}
