import CumulusTesting
import CumulusView
import Testing

@testable import App

/// Each auth form, rendered and read back as a browser would submit it
/// (ADR 0028 decision 2): a misspelt field name fails `decode` here, not in
/// production. No database.
@Suite("Auth forms")
struct AuthFormTests {
    private let context = RenderContext(csrfToken: "test")

    @Test("the sign-in form decodes as User.Login")
    func signInFormRoundTrips() throws {
        let html = AdminSessionsNew(email: "ada@example.com").renderedHTML(context: context)
        let form = try RenderedForm(html, id: "session_form")
        let login = try form.decode(User.Login.self)
        #expect(login.email == "ada@example.com")
        #expect(login.password == "")
        #expect(form.unsetFields(of: login).isEmpty)
        #expect(form["authenticity_token"] == "test")
    }

    @Test("the setup form decodes as User.Setup, and never echoes a password")
    func setupFormRoundTrips() throws {
        var user = User(displayName: "Ada Lovelace", email: "ada@example.com", role: .admin)
        user.password = "Correct-Horse-9"
        user.passwordConfirmation = "Correct-Horse-9"
        let html = AdminSetupNew(user: user, errors: []).renderedHTML(context: context)
        let form = try RenderedForm(html, id: "setup_form")
        let setup = try form.decode(User.Setup.self)
        #expect(setup.displayName == user.displayName)
        #expect(setup.email == user.email)
        #expect(setup.password == "")
        #expect(setup.passwordConfirmation == "")
        #expect(form.unsetFields(of: setup).isEmpty)
        #expect(form["authenticity_token"] == "test")
    }

    @Test("the setup form shows its errors in the error box")
    func setupFormShowsErrors() {
        let user = User(displayName: "", email: "", role: .admin)
        let html = AdminSetupNew(user: user, errors: ["Display name can't be blank"])
            .renderedHTML(context: context)
        #expect(html.contains("<ul> <li>Display name can&#39;t be blank</li> </ul>"))
    }

    @Test("the sign-out form deletes the session")
    func signOutFormRoundTrips() throws {
        let user = User(displayName: "Ada Lovelace", email: "ada@example.com", role: .admin)
        let html = AdminDashboardShow(user: user).renderedHTML(context: context)
        let form = try RenderedForm(html, id: "sign_out_form")
        #expect(form["_method"] == "delete")
        #expect(form["authenticity_token"] == "test")
    }
}
