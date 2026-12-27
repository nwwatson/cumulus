import CumulusCore
import CumulusView

@testable import App

/// `page` as HTML, the way a request renders it, for tests that need no
/// route. Every generated form test renders through here.
///
/// A layout or a component that reads a `RequestLocal` nothing has set stops
/// the whole test run. If yours reads one, such as the site's name, set it
/// below; a filter sets it in a real request. The generators never overwrite
/// this file.
///
/// Rails analogue: assigning `Current` attributes in `setup`.
func renderedPage(_ page: some Template) -> String {
    RequestScope.run {
        // Current.siteName.value = "Test site"
        return page.renderedHTML(context: RenderContext(csrfToken: "test"))
    }
}
