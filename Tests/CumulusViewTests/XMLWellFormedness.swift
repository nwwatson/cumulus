import Foundation

#if canImport(FoundationXML)
    import FoundationXML
#endif

/// Whether `xml` parses as a well-formed XML document.
///
/// Asserts on `parse()` only: the parser's error wording differs by platform,
/// and Linux's parser is lenient about control characters in attribute
/// values, so negative controls must put the bad character in element text.
/// `XMLParser` is not `Sendable`, so it is created and used inside this one
/// function.
func isWellFormedXML(_ xml: String) -> Bool {
    XMLParser(data: Data(xml.utf8)).parse()
}
