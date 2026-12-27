import Foundation
import GuidesSite

// guides build [output]   write the site (default: guides/.build/site)
// guides extract          write the guides' code blocks to Samples/ and print
//                         their modules, for CUMULUS_GUIDES
// guides failing <bin>    compile the blocks that are meant to fail, against the
//                         products in <bin> (swift build --show-bin-path)
// guides commands <guide> print the guide's generator commands
// guides apply <guide> <app>
//                         turn a generated app into the guide's finished one
// guides explain <log>    print a build or lint log's errors at their lines in
//                         the guides
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let arguments = CommandLine.arguments.dropFirst()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

do {
    let site = try Site(root: root)
    let rest = Array(arguments.dropFirst())
    switch (arguments.first, rest.first) {
    case ("build", let output):
        let directory = output.map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".build/site")
        try site.write(to: directory)
        print("Guides written to \(directory.path)")
    case ("extract", nil):
        print(try site.extract().joined(separator: ","))
    case ("failing", let bin?):
        let count = try site.checkFailing(bin: URL(fileURLWithPath: bin))
        print("Blocks that are meant to fail: \(count), each with its error")
    case ("commands", let slug?):
        for command in try site.generatorCommands(in: slug) { print(command) }
    case ("apply", let slug?) where rest.count == 2:
        try site.apply(slug, to: URL(fileURLWithPath: rest[1]))
    case ("explain", let log?):
        let text = try String(contentsOf: URL(fileURLWithPath: log), encoding: .utf8)
        for error in site.guideErrors(in: text) { print("guides/\(error)") }
    default:
        fail(
            """
            usage: guides build [output] | guides extract | guides failing <bin> | guides explain <log>
                   guides commands <guide> | guides apply <guide> <app>
            """)
    }
} catch let error as GuideErrors {
    fail(error.errors.map { "guides/\($0)" }.joined(separator: "\n"))
} catch {
    fail("\(error)")
}
