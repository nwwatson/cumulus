import Testing

@testable import CumulusView

/// `RenderContext`'s asset members (M1, ADR 0011 decision 1), its flash
/// (M2, ADR 0029 decision 2) and its CSRF members (M2, ADR 0028 decision 4,
/// ADR 0032 decision 4).
@Suite("RenderContext")
struct RenderContextTests {
    @Test("the empty context serves every asset under its logical name")
    func emptyContextServesTheLogicalName() {
        #expect(RenderContext().assetPath("x.css") == "/assets/x.css")
    }

    @Test("a mapped logical path returns the manifest's served path")
    func mappedPathReturnsTheServedPath() {
        let context = RenderContext(assetPaths: ["x.css": "/assets/x-0123456789abcdef.css"])
        #expect(context.assetPath("x.css") == "/assets/x-0123456789abcdef.css")
    }

    @Test("an unmapped logical path falls back to /assets/<path>")
    func unmappedPathFallsBack() {
        let context = RenderContext(assetPaths: ["x.css": "/assets/x-0123456789abcdef.css"])
        #expect(context.assetPath("nested/y.js") == "/assets/nested/y.js")
    }

    @Test("importmapTags is empty by default")
    func importmapTagsIsEmptyByDefault() {
        #expect(RenderContext().importmapTags == SafeHTML(trusted: ""))
    }

    @Test("flash is empty by default")
    func flashIsEmptyByDefault() {
        #expect(RenderContext().flash == FlashMessages())
        #expect(RenderContext().flash.notice == nil)
        #expect(RenderContext().flash.alert == nil)
    }

    @Test("a context built with flash returns it")
    func aContextBuiltWithFlashReturnsIt() {
        let flash = FlashMessages(notice: "Saved.", alert: "Careful.")
        #expect(RenderContext(flash: flash).flash == flash)
    }

    @Test("csrfTokenField is the hidden authenticity_token input, with autocomplete off")
    func csrfTokenFieldIsTheHiddenInput() {
        #expect(
            RenderContext(csrfToken: "tok").csrfTokenField
                == SafeHTML(
                    trusted:
                        #"<input type="hidden" name="authenticity_token" value="tok" autocomplete="off">"#))
    }

    @Test("csrfMetaTags are the csrf-param and csrf-token meta tags Turbo reads")
    func csrfMetaTagsAreTheTwoTags() {
        #expect(
            RenderContext(csrfToken: "tok").csrfMetaTags
                == SafeHTML(
                    trusted: #"<meta name="csrf-param" content="authenticity_token">"# + "\n"
                        + #"<meta name="csrf-token" content="tok">"#))
    }

    @Test("the token is HTML-escaped in both members")
    func csrfTokenIsEscaped() {
        let context = RenderContext(csrfToken: #"a"<&'b"#)
        let escaped = "a&quot;&lt;&amp;&#39;b"
        for member in [context.csrfTokenField.value, context.csrfMetaTags.value] {
            #expect(member.contains(escaped))
            #expect(!member.contains(#"a"<&'b"#))
        }
    }

    @Test("with no token, or an empty one, both members are empty")
    func noTokenGivesEmptyMembers() {
        for context in [RenderContext(), RenderContext(csrfToken: nil), RenderContext(csrfToken: "")] {
            #expect(context.csrfTokenField == SafeHTML(trusted: ""))
            #expect(context.csrfMetaTags == SafeHTML(trusted: ""))
        }
    }
}
