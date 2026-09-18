import CumulusView
import Testing

@testable import CumulusFixtures

/// The end-to-end proof of the build plugin (#10): the templates under
/// `Sources/CumulusFixtures/views/` were discovered, compiled by
/// `cumulus-template-compiler`, linked into the module and render here — on
/// macOS and Linux CI every run.
@Suite("Fixture templates")
struct FixtureTemplateTests {
    @Test("home page renders through its component")
    func homePageRendersThroughItsComponent() {
        #expect(
            PagesHome(name: "Ada").renderedHTML()
                == "\n<main class=\"home\">\n  <h1>Welcome</h1>\n  \n<p>Hello, Ada!</p>\n\n</main>\n"
        )
    }

    @Test("interpolation is escaped by the runtime")
    func interpolationIsEscapedByTheRuntime() {
        #expect(PagesHome(name: "A<b").renderedHTML().contains("<p>Hello, A&lt;b!</p>"))
    }

    /// The golden harness never passes a directory path, so this is the first
    /// test that proves `components/` names the bare type under the real
    /// views-root rule.
    @Test("component is reachable by its bare name")
    func componentIsReachableByItsBareName() {
        #expect(Greeting(name: "x").renderedHTML() == "\n<p>Hello, x!</p>\n")
    }
}
