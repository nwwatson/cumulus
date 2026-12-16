// Compile-fail fixture for CompileFailTests (#437, ADR 0069 decision 3):
// a `PrivateAttachment` has no `url`, so serving a private file publicly is
// a compile error, not a review finding. The line marked `COMPILE-FAIL` is
// the one error; the test also typechecks this file with that line
// removed, which must succeed warning-free, so a public `Attachment`'s
// `url` beside it still compiles. Excluded from the CumulusDataTests
// target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests: the harness's
// fixture directory is hard-coded here.
import CumulusCore

func links(image: Attachment, export: PrivateAttachment) -> [String] {
    var links = [image.url.description]
    links.append(export.url.description)  // COMPILE-FAIL
    links.append(export.filename)
    return links
}
