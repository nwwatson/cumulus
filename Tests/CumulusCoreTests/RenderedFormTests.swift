import CumulusCore
import CumulusTesting
import Foundation
import Testing

/// `RenderedForm` (ADR 0028 decision 2) against literal HTML: what a browser
/// would submit from one form of a rendered page, and the decoder `req.form`
/// uses. No app, no Mongo.
@Suite("RenderedForm")
struct RenderedFormTests {
    /// The entry list as `name=value` lines, values as scanned.
    static func entries(_ html: String, id: String = "f") throws -> [String] {
        try RenderedForm(html, id: id).entries.map { "\($0.name)=\($0.value)" }
    }

    // MARK: Entries

    /// `(html, expected)`: the page holds a form with `id="f"`.
    static let entryCases: [(html: String, expected: [String])] = [
        // One form among three with the same names.
        (
            [
                #"<form id="a"><input name="t" value="1"></form><form id="f"><input name="t" value="2"></form>"#,
                #"<form id="c"><input name="t" value="3"></form>"#,
            ].joined(),
            ["t=2"]
        ),
        // `form="…"` before and after the form, inside another form, and
        // inside the target naming another form.
        (
            [
                #"<input name="before" form="f" value="b"><form id="f"><input name="in" value="i">"#,
                #"<input name="away" form="g" value="x"></form>"#,
                #"<form id="g"><input name="borrowed" form="f" value="y"></form>"#,
                #"<input name="after" form="f" value="a"><input name="loose" value="z">"#,
            ].joined(),
            ["before=b", "in=i", "borrowed=y", "after=a"]
        ),
        // Disabled controls and a disabled option; readonly is kept.
        (
            [
                #"<form id="f"><input name="a" value="1" disabled><input name="b" value="2" readonly>"#,
                #"<select name="s" disabled><option>x</option></select>"#,
                "<textarea name=\"t\" disabled>x</textarea>",
                #"<select name="o"><option disabled>no</option><option>yes</option></select></form>"#,
            ].joined(),
            ["b=2", "o=yes"]
        ),
        // Checkboxes and radios.
        (
            [
                #"<form id="f"><input type="checkbox" name="u" value="1">"#,
                #"<input type="checkbox" name="c" value="1" checked><input type="checkbox" name="v" checked>"#,
                #"<input type="hidden" name="h" value="0"><input type="checkbox" name="h" value="1" checked>"#,
                #"<input type="radio" name="r" value="a"><input type="radio" name="r" value="b" checked>"#,
                "</form>",
            ].joined(),
            ["c=1", "v=on", "h=0", "h=1", "r=b"]
        ),
        // Selects.
        (
            [
                #"<form id="f"><select name="none"><option value="1">One</option><option value="2">Two</option></select>"#,
                #"<select name="one"><option value="1">One</option><option value="2" selected>Two</option></select>"#,
                #"<select name="two"><option value="1" selected>One</option><option value="2" selected>2</option>"#,
                #"<option value="3">3</option></select>"#,
                "<select name=\"text\"><option>\n  Plain \t text\n</option></select>",
                #"<select name="empty"></select>"#,
                #"<select name="m" multiple><option value="1">1</option></select>"#,
                #"<select name="mm" multiple><option value="1" selected>1</option><option value="2">2</option>"#,
                #"<option value="3" selected>3</option></select></form>"#,
            ].joined(),
            ["none=1", "one=2", "two=2", "text=Plain text", "mm=1", "mm=3"]
        ),
        // No entry: nameless, buttons, submit.
        (
            [
                #"<form id="f"><input value="x"><input name="" value="y"><button name="b" value="1">B</button>"#,
                #"<input type="submit" name="s" value="S"><input type="image" name="i">"#,
                #"<input type="reset" name="r"><input type="button" name="bb"></form>"#,
            ].joined(),
            []
        ),
        // Attribute spellings.
        (
            [
                #"<FORM ID="f"><input name='single' value='s'><input name=unquoted value=u>"#,
                #"<INPUT NAME="upper" VALUE="U"><input name="gt" value="a>b">"#,
                #"<input name="dup" value="first" value="second"><input name="closed" value="c"/>"#,
                #"<input type=checkbox name="bare" checked></FORM>"#,
            ].joined(),
            ["single=s", "unquoted=u", "upper=U", "gt=a>b", "dup=first", "closed=c", "bare=on"]
        ),
        // Markup that is not markup.
        (
            [
                #"<form id="f"><!-- <input name="comment"> --><script>let s = '<input name="script">'</script>"#,
                #"<style>/* <input name="style"> */</style><title><input name="title"></title>"#,
                #"<input name="real" value="r"></form>"#,
            ].joined(),
            ["real=r"]
        ),
    ]

    @Test("builds the entry list a browser would submit", arguments: entryCases)
    func buildsTheEntryList(html: String, expected: [String]) throws {
        #expect(try Self.entries(html) == expected)
    }

    // MARK: Textareas

    @Test(
        "a textarea drops one leading newline and normalizes line breaks",
        arguments: [
            ("<textarea name=\"t\">\nabc</textarea>", "abc"),
            ("<textarea name=\"t\">\n\nabc</textarea>", "\nabc"),
            ("<textarea name=\"t\">abc</textarea>", "abc"),
            ("<textarea name=\"t\">\r\na\r\nb\rc</textarea>", "a\nb\nc"),
            (
                "<textarea name=\"t\"><b>bold</b> <input name=\"x\"></textarea>",
                "<b>bold</b> <input name=\"x\">"
            ),
            ("<textarea name=\"t\">a</b></TEXTAREA>", "a</b>"),
            ("<textarea name=\"t\">a</textareax></textarea >", "a</textareax>"),
        ])
    func textarea(html: String, expected: String) throws {
        let form = try RenderedForm("<form id=\"f\">\(html)</form>", id: "f")
        #expect(form.entries.map(\.name) == ["t"])
        #expect(Array(form.entries.first?.value.utf8 ?? "".utf8) == Array(expected.utf8))
    }

    @Test("a newline is sent as CRLF and decodes back to LF")
    func newlinesAsSent() throws {
        struct Draft: Decodable { var t: String }
        let form = try RenderedForm("<form id=\"f\"><textarea name=\"t\">\na\nb</textarea></form>", id: "f")
        #expect(form.urlEncodedBody == "t=a%0D%0Ab")
        #expect(Array(form["t"]?.utf8 ?? "".utf8) == Array("a\r\nb".utf8))
        #expect(Array(try form.decode(Draft.self).t.utf8) == Array("a\nb".utf8))
    }

    // MARK: References

    @Test(
        "the five references are decoded in attributes, textareas and option text",
        arguments: [
            #"<input name="v" value="&amp;&lt;&gt;&quot;&#39;">"#,
            "<textarea name=\"v\">&amp;&lt;&gt;&quot;&#39;</textarea>",
            "<select name=\"v\"><option>&amp;&lt;&gt;&quot;&#39;</option></select>",
        ])
    func references(html: String) throws {
        #expect(try Self.entries("<form id=\"f\">\(html)</form>") == [#"v=&<>"'"#])
    }

    @Test("references decode in one pass, and others are left as written")
    func referencesDecodeOnce() throws {
        #expect(
            try Self.entries(#"<form id="f"><input name="v" value="&amp;lt;&nbsp;&#x27;"></form>"#)
                == ["v=&lt;&nbsp;&#x27;"])
    }

    // MARK: Bytes

    @Test("a combining mark after a quote or a tag's end does not hide it")
    func scansBytes() throws {
        let form = try RenderedForm(
            "<form id=\"f\"><input name=\"a\" value=\"\u{301}x\"><textarea name=\"b\">\u{301}y</textarea></form>",
            id: "f")
        #expect(form.entries.map(\.name) == ["a", "b"])
        #expect(Array(form["a"]?.utf8 ?? "".utf8) == Array("\u{301}x".utf8))
        #expect(Array(form["b"]?.utf8 ?? "".utf8) == Array("\u{301}y".utf8))
    }

    @Test("a reference followed by a combining mark is decoded")
    func referenceBeforeCombiningMark() throws {
        let encoded = "a&amp;\u{301}b&lt;\u{301}c&gt;\u{301}d&quot;\u{301}e&#39;\u{301}f"
        let decoded = "a&\u{301}b<\u{301}c>\u{301}d\"\u{301}e'\u{301}f"
        let form = try RenderedForm(
            "<form id=\"f\"><input name=\"a\" value=\"\(encoded)\"><textarea name=\"b\">\(encoded)</textarea></form>",
            id: "f")
        #expect(Array(form["a"]?.utf8 ?? "".utf8) == Array(decoded.utf8))
        #expect(Array(form["b"]?.utf8 ?? "".utf8) == Array(decoded.utf8))
    }

    // MARK: Encoding

    @Test("the body is percent-encoded as a browser writes it, and decodes back")
    func encoding() throws {
        struct Draft: Decodable, Equatable { var v: String }
        let value = "a b&c=d+e%f\u{e9}*-._~"
        let html = #"<form id="f"><input name="v" value="a b&amp;c=d+e%f"# + "\u{e9}" + #"*-._~"></form>"#
        let form = try RenderedForm(html, id: "f")
        #expect(form.urlEncodedBody == "v=a+b%26c%3Dd%2Be%25f%C3%A9*-._%7E")
        #expect(try form.decode(Draft.self) == Draft(v: value))
    }

    // MARK: Subscript

    @Test("the subscript reads the last submitted value, or nil")
    func subscriptReadsTheLastValue() throws {
        let form = try RenderedForm(
            #"<form id="f"><input type="hidden" name="_method" value="patch">"#
                + #"<input type="hidden" name="b" value="0"><input type="checkbox" name="b" value="1" checked>"#
                + #"<input type="checkbox" name="u" value="1"></form>"#,
            id: "f")
        #expect(form["_method"] == "patch")
        #expect(form["b"] == "1")
        #expect(form["u"] == nil)
        #expect(form["absent"] == nil)
    }

    // MARK: Errors

    @Test(
        "refuses what it cannot read, naming the construct",
        arguments: [
            (#"<form id="g"></form>"#, RenderedFormError.formNotFound(id: "f")),
            (#"<form id="f"></form><form id="f"></form>"#, .duplicateForm(id: "f")),
            (#"<form id="g"><form id="f"></form>"#, .nestedForm),
            (#"<form id="f"><input name="a">"#, .unterminated(element: "form")),
            (#"<form id="f"><textarea name="t">abc"#, .unterminated(element: "textarea")),
            (#"<form id="f"><select name="s"><option>a</option>"#, .unterminated(element: "select")),
            (#"<form id="f"><input name="a" value="x"#, .unterminated(element: "input")),
            (
                #"<form id="f"><fieldset disabled><input name="a"></fieldset></form>"#,
                .unsupported("<fieldset disabled>")
            ),
            (
                #"<form id="f"><select name="s"><optgroup disabled><option>a</option></optgroup></select></form>"#,
                .unsupported("<optgroup disabled>")
            ),
            (#"<form id="f" enctype="text/plain"></form>"#, .unsupported(#"enctype="text/plain""#)),
            (
                #"<form id="f" enctype="text/plain"><input type="file" name="upload"></form>"#,
                .unsupported(#"enctype="text/plain""#)
            ),
            (
                #"<form id="f"><input type="file" name="upload"></form>"#,
                .fileInputWithoutMultipart(name: "upload")
            ),
            (
                #"<form id="f" enctype="application/x-www-form-urlencoded"><input type="file" name="upload"></form>"#,
                .fileInputWithoutMultipart(name: "upload")
            ),
            (
                #"<input type="file" name="early" form="f"><form id="f"></form>"#,
                .fileInputWithoutMultipart(name: "early")
            ),
            (
                #"<form id="f"><input type="file" name="a"><input type="file" name="b"></form>"#,
                .fileInputWithoutMultipart(name: "a")
            ),
            (
                #"<form id="f"><select name="s" size="3"><option value="1">1</option></select></form>"#,
                .unsupported(#"<select size="3">"#)
            ),
            (
                #"<form id="f"><select name="s" size="3"><option value="1">1</option>"#
                    + #"<option value="2" selected>2</option></select></form>"#,
                .unsupported(#"<select size="3">"#)
            ),
            (
                #"<form id="f"><select name="s" size="2"><option value="1">1</option></select></form>"#,
                .unsupported(#"<select size="2">"#)
            ),
            (
                #"<form id="f"><select name="s" size=" 3"><option value="1">1</option></select></form>"#,
                .unsupported(#"<select size=" 3">"#)
            ),
            (
                #"<form id="f"><select name="s" size="3px"><option value="1">1</option></select></form>"#,
                .unsupported(#"<select size="3px">"#)
            ),
            (
                #"<form id="f"><select name="s" size="3.5"><option value="1">1</option></select></form>"#,
                .unsupported(#"<select size="3.5">"#)
            ),
        ])
    func refuses(html: String, error: RenderedFormError) {
        #expect(throws: error) { try RenderedForm(html, id: "f") }
    }

    @Test("an explicit urlencoded enctype and a disabled or nameless file input are read")
    func acceptsWhatItModels() throws {
        let html =
            #"<form id="f" enctype="Application/X-WWW-Form-URLEncoded"><input type="file" name="a" disabled>"#
            + #"<input type="file"><input name="b" value="1"></form>"#
        #expect(try Self.entries(html) == ["b=1"])
    }

    @Test("a file input that names another form is not this form's")
    func ignoresAFileInputOfAnotherForm() throws {
        let html = #"<form id="f"><input type="file" name="a" form="g"></form><form id="g"></form>"#
        #expect(try Self.entries(html) == [])
    }

    @Test("a multipart form submits its text fields only")
    func multipartSubmitsTextOnly() throws {
        let html =
            #"<form id="f" enctype="Multipart/Form-Data"><input name="b" value="1">"#
            + #"<input type="file" name="upload"><input type="file" name="many" multiple></form>"#
        #expect(try Self.entries(html) == ["b=1"])
        #expect(try RenderedForm(html, id: "f")["upload"] == nil)
        #expect(try Self.entries(#"<form id="f" enctype="multipart/form-data"></form>"#) == [])
        // The file input comes before the form, so the enctype is not yet known.
        #expect(
            try Self.entries(
                #"<input type="file" name="early" form="f"><form id="f" enctype="multipart/form-data"></form>"#
            )
                == [])
    }

    struct Upload: Decodable {
        var title: String
        var image: UploadedFile?
    }

    struct RequiredUpload: Decodable {
        var image: UploadedFile
    }

    static let uploadForm =
        #"<form id="f" enctype="multipart/form-data"><input name="title" value="T">"#
        + #"<input type="file" name="image"></form>"#

    @Test("a file input decodes as an input left empty")
    func fileInputDecodesEmpty() throws {
        let form = try RenderedForm(Self.uploadForm, id: "f")
        #expect(try form.decode(Upload.self).image == nil)
        #expect(throws: FormError.missing(field: "image")) { try form.decode(RequiredUpload.self) }
        let twice = try RenderedForm(
            #"<form id="f" enctype="multipart/form-data"><input name="title" value="T">"#
                + #"<input type="file" name="image"><input type="file" name="image"></form>"#,
            id: "f")
        #expect(try twice.decode(Upload.self).image == nil)
    }

    /// The only case that fails if `decode` stops handing the file inputs'
    /// names to `FormDecoder` as `files:`.
    @Test("a text field and a file input under one name is invalid, as on the server")
    func textAndFileUnderOneNameIsInvalid() throws {
        struct Clash: Decodable { var image: String? }
        let form = try RenderedForm(
            #"<form id="f" enctype="multipart/form-data"><input name="image" value="x">"#
                + #"<input type="file" name="image"></form>"#,
            id: "f")
        #expect(throws: FormError.invalid(field: "image")) { try form.decode(Clash.self) }
    }

    @Test("unsetFields counts a file input's name as sent")
    func unsetFieldsCountsFileInputs() throws {
        let form = try RenderedForm(Self.uploadForm, id: "f")
        let draft = try form.decode(Upload.self)
        #expect(form.unsetFields(of: draft) == [])
        let misspelt = try RenderedForm(
            Self.uploadForm.replacingOccurrences(of: "\"image\"", with: "\"imag\""), id: "f")
        #expect(try misspelt.decode(Upload.self).image == nil)
        #expect(misspelt.unsetFields(of: draft) == ["image"])
    }

    @Test(
        "a list box the form does not submit is not refused",
        arguments: [
            #"<form id="f"><select name="s" size="3" disabled><option value="1">1</option></select></form>"#,
            #"<form id="g"><select name="s" size="3"><option value="1">1</option></select></form><form id="f"></form>"#,
        ])
    func ignoresListBoxesItDoesNotSubmit(html: String) throws {
        #expect(try Self.entries(html) == [])
    }

    @Test(
        "a select whose size is 1 or not a number keeps the first-option fallback",
        arguments: ["1", "-3", "", "abc"])
    func dropDownSizeKeepsTheFallback(size: String) throws {
        let html =
            #"<form id="f"><select name="s" size="\#(size)"><option value="1">1</option><option value="2">2</option>"#
            + "</select></form>"
        #expect(try Self.entries(html) == ["s=1"])
    }

    @Test(
        "a multiple select with a size submits only its selected options",
        arguments: [
            (
                #"<option value="1" selected>1</option><option value="2">2</option><option value="3" selected>3</option>"#,
                ["s=1", "s=3"]
            ),
            (#"<option value="1">1</option><option value="2">2</option>"#, []),
        ])
    func multipleListBoxIsModelled(options: String, expected: [String]) throws {
        let html = #"<form id="f"><select name="s" multiple size="5">"# + options + "</select></form>"
        #expect(try Self.entries(html) == expected)
    }

    @Test(
        "each error describes its own construct",
        arguments: [
            (RenderedFormError.formNotFound(id: "post_form"), #"No <form> on the page has id="post_form"."#),
            (.duplicateForm(id: "post_form"), #"More than one <form> on the page has id="post_form"."#),
            (.nestedForm, "A <form> starts inside another <form>."),
            (.unterminated(element: "textarea"), "The page ends inside a <textarea>."),
            (
                .unsupported("<fieldset disabled>"),
                "RenderedForm does not model <fieldset disabled>, so it cannot say what a browser would submit."
            ),
            (
                .fileInputWithoutMultipart(name: "upload"),
                #"The file input "upload" is in a form without enctype="multipart/form-data", so a browser would send only the file's name."#
            ),
        ])
    func describes(error: RenderedFormError, description: String) {
        #expect(error.description == description)
    }

    // MARK: The decoder `req.form` uses

    struct Draft: Decodable, Equatable {
        var title: String
        var subtitle: String?
        var price: Decimal?
        var at: Date?
    }

    @Test("a blank optional is nil and a datetime-local value reads with or without seconds")
    func decodesLikeReqForm() throws {
        let withSeconds = try RenderedForm(
            #"<form id="f"><input name="title" value="T"><input name="subtitle" value="">"#
                + #"<input type="datetime-local" step="1" name="at" value="2026-12-04T10:30:15"></form>"#,
            id: "f")
        #expect(
            try withSeconds.decode(Draft.self)
                == Draft(
                    title: "T", subtitle: nil, price: nil, at: Date(timeIntervalSince1970: 1_796_380_215)))
        let withoutSeconds = try RenderedForm(
            #"<form id="f"><input name="title" value="T"><input name="at" value="2026-12-04T10:30"></form>"#,
            id: "f")
        #expect(try withoutSeconds.decode(Draft.self).at == Date(timeIntervalSince1970: 1_796_380_200))
    }

    @Test("a date input's value reads as midnight UTC (ADR 0058)")
    func decodesADateInput() throws {
        let form = try RenderedForm(
            #"<form id="f"><input name="title" value="T"><input type="date" name="at" value="2026-12-04"></form>"#,
            id: "f")
        #expect(try form.decode(Draft.self).at == Date(timeIntervalSince1970: 1_796_342_400))
    }

    /// Vapor's own decoder reads `12abc` as 12; `FormDecoder` refuses it. So
    /// this fails if `decode` ever stops going through `FormDecoder`.
    @Test("a Decimal is read strictly, and a missing field is named")
    func throwsLikeReqForm() throws {
        let strict = try RenderedForm(
            #"<form id="f"><input name="title" value="T"><input name="price" value="12abc"></form>"#, id: "f")
        #expect(throws: FormError.invalid(field: "price")) { try strict.decode(Draft.self) }
        let missing = try RenderedForm(#"<form id="f"><input name="titel" value="T"></form>"#, id: "f")
        #expect(throws: FormError.missing(field: "title")) { try missing.decode(Draft.self) }
    }

    // MARK: unsetFields

    struct Identifier: Decodable, Equatable { var hex: String }

    struct Unset {
        var title: String
        var subtitle: String?
        var at: Date?
        var parent: Identifier?
        var featured: Bool
        var pinned: Bool?
        var count: Int?
    }

    @Test("unsetFields lists nil optionals and false Bools, in declaration order")
    func unsetFieldsListsNilAndFalse() throws {
        let form = try RenderedForm(#"<form id="f"></form>"#, id: "f")
        let empty = Unset(
            title: "", subtitle: nil, at: nil, parent: nil, featured: false, pinned: nil, count: nil)
        #expect(form.unsetFields(of: empty) == ["subtitle", "at", "parent", "featured", "pinned", "count"])
        let set = Unset(
            title: "", subtitle: "", at: .now, parent: Identifier(hex: "a"), featured: true, pinned: false,
            count: 0)
        #expect(form.unsetFields(of: set) == [])
        struct Nothing {}
        #expect(form.unsetFields(of: Nothing()) == [])
    }
}
