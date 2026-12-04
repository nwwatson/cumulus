import Testing

@testable import CumulusView

/// One case per row of the spec-correspondence table in `HTMLTokenizer`'s
/// doc comment, including the end of input in every state.
@Suite("HTMLSanitizer tokenizer")
struct HTMLTokenizerTests {
    /// A readable rendering of the token stream.
    static func tokens(_ input: String) -> [String] {
        var tokenizer = HTMLTokenizer(preprocessed: HTMLTokenizer.normalizingNewlines(Array(input.utf8)))
        var result: [String] = []
        while let token = tokenizer.next() {
            switch token {
            case .text(let range):
                result.append("text(" + String(decoding: tokenizer.bytes[range], as: UTF8.self) + ")")
            case .comment:
                result.append("comment")
            case .unterminatedTag(let name):
                result.append("eof-in-tag(" + String(decoding: name, as: UTF8.self) + ")")
            case .endTag(let name):
                result.append("end(" + String(decoding: name, as: UTF8.self) + ")")
            case .startTag(let name, let attributes, let selfClosing):
                var rendered = "start(" + String(decoding: name, as: UTF8.self)
                for attribute in attributes {
                    rendered += " " + String(decoding: attribute.name, as: UTF8.self)
                    rendered += "=[" + String(decoding: attribute.value, as: UTF8.self) + "]"
                }
                result.append(rendered + (selfClosing ? " /)" : ")"))
            }
        }
        return result
    }

    @Test("data: text, tags and references")
    func data() {
        #expect(Self.tokens("a &amp; b") == ["text(a &amp; b)"])
        #expect(Self.tokens("a<b>c</b>") == ["text(a)", "start(b)", "text(c)", "end(b)"])
    }

    @Test("tag open: what follows < decides")
    func tagOpen() {
        #expect(Self.tokens("<p>") == ["start(p)"])
        #expect(Self.tokens("a < b") == ["text(a < b)"])
        #expect(Self.tokens("<1>") == ["text(<1>)"])
        #expect(Self.tokens("<?xml x?>y") == ["comment", "text(y)"])
        #expect(Self.tokens("<!x>y") == ["comment", "text(y)"])
        #expect(Self.tokens("<") == ["text(<)"])
        #expect(Self.tokens("a<") == ["text(a<)"])
        // A combining mark after < is not a letter: the < is text, in bytes.
        #expect(Self.tokens("<\u{338}script>") == ["text(<\u{338}script>)"])
    }

    @Test("end tag open")
    func endTagOpen() {
        #expect(Self.tokens("</p>") == ["end(p)"])
        #expect(Self.tokens("a</>b") == ["text(a)", "text(b)"])
        #expect(Self.tokens("</ x>y") == ["comment", "text(y)"])
        #expect(Self.tokens("</1>y") == ["comment", "text(y)"])
        #expect(Self.tokens("</") == ["text(</)"])
        #expect(Self.tokens("</p") == ["eof-in-tag(p)"])
        #expect(Self.tokens("a</p title=\">x") == ["text(a)", "eof-in-tag(p)"])
        #expect(Self.tokens("</p title=\">\">x") == ["end(p)", "text(x)"])
    }

    @Test("tag name: delimiters, lowercasing, NUL, end of input")
    func tagName() {
        #expect(Self.tokens("<DiV>") == ["start(div)"])
        #expect(Self.tokens("<p\tclass=x>") == ["start(p class=[x])"])
        #expect(Self.tokens("<p\nclass=x>") == ["start(p class=[x])"])
        #expect(Self.tokens("<p\u{0C}class=x>") == ["start(p class=[x])"])
        #expect(Self.tokens("<br/>") == ["start(br /)"])
        #expect(Self.tokens("<sc\u{0}ript>") == ["start(sc\u{FFFD}ript)"])
        #expect(Self.tokens("<scr\u{338}ipt>") == ["start(scr\u{338}ipt)"])
        #expect(Self.tokens("a<div") == ["text(a)", "eof-in-tag(div)"])
    }

    @Test("attribute names: delimiters, a leading =, quotes and < inside names")
    func attributeNames() {
        #expect(Self.tokens("<a HREF=x>") == ["start(a href=[x])"])
        #expect(Self.tokens("<a =x>") == ["start(a =x=[])"])
        #expect(Self.tokens("<a \"b'c<d=1>") == ["start(a \"b'c<d=[1])"])
        #expect(Self.tokens("<a b c>") == ["start(a b=[] c=[])"])
        #expect(Self.tokens("<a b = 1>") == ["start(a b=[1])"])
        #expect(Self.tokens("<a b") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a b ") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a b=") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a b= ") == ["eof-in-tag(a)"])
    }

    @Test("attribute values: quoted, unquoted, backtick, missing, references")
    func attributeValues() {
        #expect(Self.tokens("<a b=\"1 > 2\">") == ["start(a b=[1 > 2])"])
        #expect(Self.tokens("<a b='\"'>") == ["start(a b=[\"])"])
        #expect(Self.tokens("<a b=`x`>") == ["start(a b=[`x`])"])
        #expect(Self.tokens("<a b=x\"y'z<w=v>") == ["start(a b=[x\"y'z<w=v])"])
        #expect(Self.tokens("<a b=>") == ["start(a b=[])"])
        #expect(Self.tokens("<a b=\"&amp;&colon;&copy=\">") == ["start(a b=[&:&copy=])"])
        #expect(Self.tokens("<a b=\"x") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a b='x") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a b=x") == ["eof-in-tag(a)"])
    }

    @Test("after a quoted value and in the self-closing state")
    func afterValueAndSelfClosing() {
        #expect(Self.tokens("<a b=\"1\"c=\"2\">") == ["start(a b=[1] c=[2])"])
        #expect(Self.tokens("<a b=\"1\"/>") == ["start(a b=[1] /)"])
        #expect(Self.tokens("<a / b>") == ["start(a b=[])"])
        #expect(Self.tokens("<a/b>") == ["start(a b=[])"])
        #expect(Self.tokens("<a b=\"1\"") == ["eof-in-tag(a)"])
        #expect(Self.tokens("<a /") == ["eof-in-tag(a)"])
    }

    @Test("bogus comments end at the first > or the end of input")
    func bogusComment() {
        #expect(Self.tokens("<?a-->b>c") == ["comment", "text(b>c)"])
        #expect(Self.tokens("<?abc") == ["comment"])
        #expect(Self.tokens("</!abc") == ["comment"])
    }

    @Test("markup declarations: --, DOCTYPE, CDATA, anything else")
    func markupDeclaration() {
        #expect(Self.tokens("<!DOCTYPE html>x") == ["comment", "text(x)"])
        #expect(Self.tokens("<![CDATA[<img>]]>x") == ["comment", "text(]]>x)"])
        #expect(Self.tokens("<!ELEMENT>x") == ["comment", "text(x)"])
        #expect(Self.tokens("<!") == ["comment"])
        #expect(Self.tokens("<!-") == ["comment"])
    }

    @Test("comments: --> and --!> end them, <!--> and <!---> are empty, EOF ends them")
    func comments() {
        #expect(Self.tokens("<!-- a -->b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!-- a --!>b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!-->b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!--->b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!---->b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!-- a --->b") == ["comment", "text(b)"])
        #expect(Self.tokens("<!-- <!-- a --> b -->") == ["comment", "text( b -->)"])
        #expect(Self.tokens("<!-- a -- >b") == ["comment"])
        #expect(Self.tokens("<!-- a") == ["comment"])
        #expect(Self.tokens("<!--") == ["comment"])
    }

    @Test("raw text is skipped to the first matching end tag, case-insensitively")
    func rawText() {
        var tokenizer = HTMLTokenizer(preprocessed: Array("<script>a</scripty></SCRIPT\t>b".utf8))
        #expect(tokenizer.next() == .startTag(name: Array("script".utf8), attributes: [], selfClosing: false))
        tokenizer.skipRawText(endingAt: Array("script".utf8))
        #expect(tokenizer.next() == .endTag(name: Array("script".utf8)))
        #expect(tokenizer.next() == .text(29..<30))

        var unterminated = HTMLTokenizer(preprocessed: Array("<style>a</style".utf8))
        _ = unterminated.next()
        unterminated.skipRawText(endingAt: Array("style".utf8))
        #expect(unterminated.next() == nil)

        var plaintext = HTMLTokenizer(preprocessed: Array("<plaintext></plaintext><b>".utf8))
        _ = plaintext.next()
        plaintext.skipToEnd()
        #expect(plaintext.next() == nil)
    }

    @Test("CRLF and lone CR become LF")
    func newlines() {
        #expect(
            HTMLTokenizer.normalizingNewlines(Array("a\r\nb\rc\n\rd\r".utf8)) == Array("a\nb\nc\n\nd\n".utf8))
    }
}
