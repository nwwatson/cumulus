import CumulusCore
import CumulusData
import CumulusView
import Testing

@testable import CumulusFixtures

/// The end-to-end proof of the build plugin (#10) grown into the full
/// fixture (#11): the templates under `Sources/CumulusFixtures/views/` were
/// discovered, compiled by `cumulus-template-compiler`, linked into the
/// module and render here — on macOS and Linux CI every run.
@Suite("Fixture templates")
struct FixtureTemplateTests {
    @Test("home page renders through its layout and component")
    func homePageRendersThroughItsLayoutAndComponent() {
        let html = RequestScope.run {
            Current.site.value = LoadSiteContext.site
            return PagesHome(
                note: Note(id: ObjectID(), title: "Ada", body: "Loves lace.", author: Author(name: "Ada"))
            ).renderedHTML()
        }
        #expect(
            html
                == "\n<!DOCTYPE html>\n<html>\n  <head>\n    <title>Ada - Cumulus Fixture</title>\n"
                + "    <link rel=\"stylesheet\" href=\"/assets/fixture.css\">\n  </head>\n  <body><main>\n\n"
                + "<h1>Welcome</h1>\n\n<p>Hello, Ada!</p>\n\n<p>Loves lace.</p>\n</main></body>\n</html>\n"
        )
        #expect(html.contains("<title>Ada - Cumulus Fixture</title>"))
        #expect(html.contains("<p>Hello, Ada!</p>"))
    }

    @Test("interpolation is escaped by the runtime")
    func interpolationIsEscapedByTheRuntime() {
        let html = RequestScope.run {
            Current.site.value = LoadSiteContext.site
            return PagesHome(note: Note(id: ObjectID(), title: "A<b", body: "x", author: Author(name: "A")))
                .renderedHTML()
        }
        #expect(html.contains("<title>A&lt;b - Cumulus Fixture</title>"))
        #expect(html.contains("<p>Hello, A&lt;b!</p>"))
    }

    /// The golden harness never passes a directory path, so this is the first
    /// test that proves `components/` names the bare type under the real
    /// views-root rule.
    @Test("component is reachable by its bare name")
    func componentIsReachableByItsBareName() {
        #expect(Greeting(name: "x").renderedHTML() == "\n<p>Hello, x!</p>\n")
    }

    /// The golden harness compiles `layouts/` companions by their
    /// fixture-relative path; this proves `views/layouts/public.html` names
    /// `Layouts.Public` under the real plugin and views-root rule, with no
    /// alias in the module (#47, ADR 0007).
    @Test("layout is reachable inside the Layouts namespace")
    func layoutIsReachableInsideTheLayoutsNamespace() {
        let html = RequestScope.run {
            Current.site.value = LoadSiteContext.site
            return Layouts.Public(title: "t").renderedHTML()
        }
        #expect(html.contains("<title>t - Cumulus Fixture</title>"))
    }

    /// The layout reads its stylesheet through `context.assetPath`; given a
    /// fixture manifest's paths it links the digested name (#116, ADR 0011).
    @Test("layout renders the fixture manifest's asset path")
    func layoutRendersTheFixtureManifestPath() {
        let html = RequestScope.run {
            Current.site.value = LoadSiteContext.site
            return Layouts.Public(title: "t").renderedHTML(
                context: RenderContext(assetPaths: ["fixture.css": "/assets/fixture-0123456789abcdef.css"]))
        }
        #expect(html.contains("<link rel=\"stylesheet\" href=\"/assets/fixture-0123456789abcdef.css\">"))
    }

    /// Two views with the same file name in different directories — the shape
    /// of every Rails-style app — must build in one target. SwiftPM requires
    /// unique basenames among a module's sources, so the plugin names each
    /// generated file for its type, not its view path (plugin output naming,
    /// #170, ADR 0020).
    @Test("same-basename views compile to distinct types")
    func sameBasenameViewsCompileToDistinctTypes() {
        let note = Note(id: ObjectID(), title: "Ada", body: "x", author: Author(name: "Lovelace"))
        let author = Author(name: "Lovelace")
        #expect(NotesShow(note: note).renderedHTML() == "\n<p>Ada</p>\n")
        #expect(AuthorsShow(author: author).renderedHTML() == "\n<p>Lovelace</p>\n")
        #expect(NotesIndex(notes: [note]).renderedHTML() == "\n<ul>\n\n<li>Ada</li>\n\n</ul>\n")
        #expect(AuthorsIndex(authors: [author]).renderedHTML() == "\n<ul>\n\n<li>Lovelace</li>\n\n</ul>\n")
    }

    /// `views/feeds/notes.rss` compiled through the real plugin to an
    /// `XMLTemplate` (#173, ADR 0012): the prolog is byte 0, every
    /// directive-only line is gone, and interpolations take the XML escaper.
    @Test("feed renders through the plugin")
    func feedRendersThroughThePlugin() {
        let note = Note(
            id: ObjectID(), title: "A <b>bold</b> note", body: "Fish & chips", author: Author(name: "Ada"))
        let xml = FeedsNotes(siteName: "Fixture", baseURL: "https://example.com", notes: [note]).renderedXML()
        #expect(
            xml
                == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                + "<rss version=\"2.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\n"
                + "  <channel>\n"
                + "    <title>Fixture</title>\n"
                + "    <link>https://example.com/</link>\n"
                + "    <item>\n"
                + "      <title>A &lt;b&gt;bold&lt;/b&gt; note</title>\n"
                + "      <description>Fish &amp; chips</description>\n"
                + "      <dc:creator>Ada</dc:creator>\n"
                + "      <guid>https://example.com/notes/A &lt;b&gt;bold&lt;/b&gt; note</guid>\n"
                + "    </item>\n"
                + "  </channel>\n"
                + "</rss>\n"
        )
        #expect(FeedsNotes.mediaType == .rss)
    }

    /// `views/sitemaps/notes.xml` is an `XMLTemplate` with the `.xml` media
    /// type; the `@if` inside the loop trims like the loop itself (#173).
    @Test("sitemap renders through the plugin")
    func sitemapRendersThroughThePlugin() {
        let notes = [
            Note(id: ObjectID(), title: "Ada", body: "x", pinned: true, author: Author(name: "Ada")),
            Note(id: ObjectID(), title: "Grace", body: "y", author: Author(name: "Grace")),
        ]
        #expect(
            SitemapsNotes(baseURL: "https://example.com", notes: notes).renderedXML()
                == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                + "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
                + "  <url>\n"
                + "    <loc>https://example.com/notes/Ada</loc>\n"
                + "    <priority>1.0</priority>\n"
                + "  </url>\n"
                + "  <url>\n"
                + "    <loc>https://example.com/notes/Grace</loc>\n"
                + "  </url>\n"
                + "</urlset>\n"
        )
        #expect(SitemapsNotes.mediaType == .xml)
    }

    /// `views/robots/index.txt` is a `TextTemplate`: both branches render
    /// byte-exactly — the author's blank line kept, the final newline kept,
    /// and the URL's `&` verbatim, not escaped (#173, ADR 0012).
    @Test("robots renders both branches")
    func robotsRendersBothBranches() {
        let sitemapURL = "https://example.com/sitemap.xml?a=1&b=2"
        #expect(
            RobotsIndex(blockCrawlers: true, sitemapURL: sitemapURL).renderedText()
                == "User-agent: *\nDisallow: /\n\nSitemap: https://example.com/sitemap.xml?a=1&b=2\n"
        )
        #expect(
            RobotsIndex(blockCrawlers: false, sitemapURL: sitemapURL).renderedText()
                == "User-agent: *\nAllow: /\nDisallow: /admin/\n\nSitemap: https://example.com/sitemap.xml?a=1&b=2\n"
        )
    }
}
