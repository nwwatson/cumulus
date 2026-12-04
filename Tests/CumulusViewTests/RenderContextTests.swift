import Testing

@testable import CumulusView

/// `RenderContext`'s asset members (M1, ADR 0011 decision 1) and its flash
/// (M2, ADR 0029 decision 2).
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
}
