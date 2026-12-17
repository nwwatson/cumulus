import Foundation
import Testing

@testable import CumulusCore

/// The `vips thumbnail` command line and the child's environment (#438, ADR
/// 0084 decisions G3, G4 and G8). Pure: no process runs and no vips is
/// needed.
@Suite("vips command")
struct VipsCommandTests {
    private let input = "/r/public/01/23/0123456789abcdef0123456789abcdef/original.jpg"
    private let output = "/r/public/01/23/0123456789abcdef0123456789abcdef/x.0123456789abcdef.tmp.webp"

    @Test("limit: width, an unbounded height, never upscaled")
    func limitArguments() {
        let arguments = VipsCommand.arguments(
            for: .limit(width: 768, format: .webp(quality: 80)), input: input, output: output)
        #expect(
            arguments == [
                "thumbnail", input, output + "[Q=80,keep=none]", "768", "--height", "10000000", "--size",
                "down",
                "--fail-on", "truncated", "--export-profile", "srgb", "--vips-cache-max=0",
            ])
        let png = VipsCommand.arguments(
            for: .limit(width: 1072, format: .mailSafe), input: input, output: "/o.png")
        #expect(
            png == [
                "thumbnail", input, "/o.png[keep=none]", "1072", "--height", "10000000", "--size", "down",
                "--fail-on", "truncated", "--export-profile", "srgb", "--vips-cache-max=0",
            ])
    }

    @Test("fill: both sides, cropped from the centre")
    func fillArguments() {
        let arguments = VipsCommand.arguments(
            for: .fill(width: 400, height: 225, format: .original), input: input,
            output: "/o.gif")
        #expect(
            arguments == [
                "thumbnail", input, "/o.gif[keep=none]", "400", "--height", "225", "--crop", "centre",
                "--fail-on", "truncated", "--export-profile", "srgb", "--vips-cache-max=0",
            ])
        let avatar = VipsCommand.arguments(
            for: .fill(width: 96, height: 96, format: .webp(quality: 75)), input: input,
            output: output)
        #expect(avatar[2] == output + "[Q=75,keep=none]")
        #expect(avatar[3...5] == ["96", "--height", "96"])
    }

    @Test("Q= only for a WebP quality; the metadata option on every output type")
    func saveOptionsFollowTheOutputType() {
        for type in ImageType.allCases {
            let original = VipsCommand.arguments(
                for: .limit(width: 10, format: .original), input: input, output: "/o")
            #expect(original[2] == "/o[keep=none]", "\(type)")
            let webp = VipsCommand.arguments(
                for: .limit(width: 10, format: .webp(quality: 60)), input: input, output: "/o")
            #expect(webp[2] == "/o[Q=60,keep=none]", "\(type)")
        }
    }

    @Test("the child's environment is exactly the four fixed keys")
    func environmentIsFixed() {
        #expect(
            VipsCommand.environment(temporaryDirectory: "/r/tmp/") == [
                "VIPS_CONCURRENCY": "1", "VIPS_BLOCK_UNTRUSTED": "1", "TMPDIR": "/r/tmp/", "LANG": "C",
            ])
    }

    @Test("vips is the first regular, executable file of that name on PATH")
    func findsVipsOnPath() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-vips-path-\(UUID().uuidString)"
        ).path
        defer { try? FileManager.default.removeItem(atPath: base) }
        let manager = FileManager.default
        for directory in ["dir", "plain", "first", "second"] {
            try manager.createDirectory(atPath: "\(base)/\(directory)", withIntermediateDirectories: true)
        }
        // A directory named vips, and a file that is not executable: skipped.
        try manager.createDirectory(atPath: "\(base)/dir/vips", withIntermediateDirectories: true)
        #expect(manager.createFile(atPath: "\(base)/plain/vips", contents: Data("x".utf8)))
        for directory in ["first", "second"] {
            #expect(
                manager.createFile(
                    atPath: "\(base)/\(directory)/vips", contents: Data("#!/bin/sh\n".utf8),
                    attributes: [.posixPermissions: 0o755]))
        }
        let path = "relative:\(base)/missing::\(base)/dir:\(base)/plain:\(base)/first:\(base)/second"
        #expect(VipsCommand.find(onPath: path) == "\(base)/first/vips")
        #expect(VipsCommand.find(onPath: "\(base)/dir:\(base)/plain") == nil)
        #expect(VipsCommand.find(onPath: "") == nil)
    }
}
