import CumulusCore
import CumulusTesting
import CumulusView
import Foundation
import Testing

@testable import CumulusFixtures

/// The fixture's upload form, compiled by the real template plugin,
/// rendered and read back with `RenderedForm` (#527, ADR 0085). No app, no
/// Mongo.
@Suite("Profile form round trip")
struct ProfileFormRoundTripTests {
    static let html = ProfilesEdit(profile: nil, errors: [])
        .renderedHTML(context: RenderContext(csrfToken: "test"))

    @Test("the upload form is read, its file input decoding as left empty")
    func uploadFormRoundTrips() throws {
        let form = try RenderedForm(Self.html, id: "profile_form")
        let draft = try form.decode(ProfilesController.Draft.self)
        #expect(draft.name == "")
        #expect(draft.avatar == nil)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["_method"] == "patch")
        #expect(form["authenticity_token"] == "test")
    }

    @Test("a misspelt file input is listed as unset")
    func misspeltFileInput() throws {
        let misspelt = Self.html.replacingOccurrences(of: #"name="avatar""#, with: #"name="avatr""#)
        #expect(misspelt != Self.html)
        let form = try RenderedForm(misspelt, id: "profile_form")
        let draft = try form.decode(ProfilesController.Draft.self)
        #expect(form.unsetFields(of: draft) == ["avatar"])
    }

    @Test("a file input without the multipart enctype is refused")
    func missingEnctype() {
        let plain = Self.html.replacingOccurrences(of: #" enctype="multipart/form-data""#, with: "")
        #expect(plain != Self.html)
        #expect(throws: RenderedFormError.fileInputWithoutMultipart(name: "avatar")) {
            try RenderedForm(plain, id: "profile_form")
        }
    }
}
