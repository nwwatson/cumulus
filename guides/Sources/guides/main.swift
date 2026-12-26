import Foundation
import GuidesSite

// guides build [output]   write the site (default: guides/.build/site)
// guides explain <log>    name the guides that show the lines a build log
//                         reports errors on
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let arguments = CommandLine.arguments.dropFirst()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

do {
    let site = try Site(root: root)
    switch (arguments.first, arguments.dropFirst().first) {
    case ("build", let output):
        let directory = output.map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".build/site")
        try site.write(to: directory)
        print("Guides written to \(directory.path)")
    case ("explain", let log?):
        let text = try String(contentsOf: URL(fileURLWithPath: log), encoding: .utf8)
        for note in site.guidesShowing(errorsIn: text) { print("guide: guides/\(note)") }
    default:
        fail("usage: guides build [output] | guides explain <log>")
    }
} catch {
    fail("\(error)")
}
