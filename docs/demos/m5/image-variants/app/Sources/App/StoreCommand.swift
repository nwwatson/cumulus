import CumulusCore
import Foundation
import Vapor

/// `App probe-store <file> [--copies N]` stores the file N times (default 1)
/// through `app.cumulus.attachments.store(_:filename:accepting:)`, as an
/// upload would, and prints for each copy one `stored <key> <original URL>`
/// line and one `variant <case> <URL>` line per registered variant. A
/// refused file prints `refused: <reason>` and exits 1.
struct StoreCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "file", help: "the file to store")
        var file: String

        @Option(name: "copies", help: "how many times to store it (default 1)")
        var copies: Int?

        init() {}
    }

    var help: String { "Stores a file as a public attachment and prints its variant URLs (#438 probe)" }

    func run(using context: CommandContext, signature: Signature) async throws {
        let bytes = try Data(contentsOf: URL(fileURLWithPath: signature.file))
        let name = URL(fileURLWithPath: signature.file).lastPathComponent
        for _ in 0..<(signature.copies ?? 1) {
            let image: Attachment
            do {
                image = try await context.application.cumulus.attachments.store(
                    bytes, filename: name, accepting: .images)
            } catch let refused as AttachmentRefused {
                context.console.print("refused: \(refused)")
                throw refused
            }
            context.console.print("stored \(image.key) \(image.url)")
            for variant in ProbeVariant.allCases {
                context.console.print("variant \(variant.rawValue) \(image.url(variant))")
            }
        }
    }
}
