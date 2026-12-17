// Compile-fail fixture for CompileFailTests (#537, ADR 0086): CumulusData
// re-exports the one CumulusCore name `Attachment` and nothing else of
// CumulusCore, so a file that imports only CumulusData names `Attachment`
// (and `Attachment?`) in a stored property, as a template prop does, but
// `PrivateAttachment` is not in scope. The control (the file without the
// marked line) must typecheck warning-free. It must not import Foundation,
// CumulusCore, CumulusView or Vapor.
import CumulusData

struct ImageProps {
    let image: Attachment
    let fallback: Attachment?
}

func export(_ file: PrivateAttachment) {}  // COMPILE-FAIL
