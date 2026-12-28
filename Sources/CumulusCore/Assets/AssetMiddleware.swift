import CumulusAssets
import Foundation
import Vapor

/// Owns the `/assets/` prefix (ADR 0011 decision 3) and never falls through
/// to `FileMiddleware`: a path under it that cannot be served is this
/// middleware's 404, and it logs the name.
///
/// Rails analogue: Propshaft's `Server` in development and the precompiled
/// `public/assets/` a production web server serves.
///
/// - Production (a manifest was loaded at boot): serves only the manifest's
///   digested names from `public/assets/`, with
///   `Cache-Control: public, max-age=31536000, immutable`. A browser that
///   accepts gzip gets the compressed copy the build wrote (ADR 0115).
/// - Development and testing: serves logical paths from the first load path
///   that has the file, `Cache-Control: no-cache` (revalidated with the
///   ETag). The load paths are re-read per request so edits show up without
///   a restart.
struct AssetMiddleware: AsyncMiddleware {
    static let prefix = "/assets/"

    /// Written as a literal: `HTTPHeaders.CacheControl.serialize()` orders
    /// its directives through dictionary iteration, which is not stable.
    static let immutable = "public, max-age=31536000, immutable"

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let rawPath = request.url.path
        guard rawPath.hasPrefix(Self.prefix) else { return try await next.respond(to: request) }

        // Decoded the way FileMiddleware decodes; refused before any
        // filesystem access when it is empty or could leave the directory.
        let name = String((rawPath.removingPercentEncoding ?? rawPath).dropFirst(Self.prefix.count))
        guard !name.isEmpty, !name.hasPrefix("/"),
            !name.split(separator: "/", omittingEmptySubsequences: false).contains("..")
        else { return Response(status: .notFound) }

        let workingDirectory = request.application.directory.workingDirectory
        if let state = request.application.cumulus.assets.state {
            guard state.servedNames.contains(name) else {
                return notFound(
                    "asset \"\(name)\" is not in the manifest — run App assets build", request: request)
            }
            let path = workingDirectory + AssetManifest.directory + "/" + name
            let hasCopy = state.compressedNames.contains(name)
            let response: Response
            // A range counts the bytes of the file itself, so it gets those.
            if hasCopy, Self.acceptsGzip(request.headers), !request.headers.contains(name: .range) {
                response = try await request.fileio.asyncStreamFile(
                    at: path + AssetCompression.suffix,
                    mediaType: .fileExtension((name as NSString).pathExtension))
                response.headers.replaceOrAdd(name: .contentEncoding, value: "gzip")
                // An app that turned on Vapor's compression must not
                // compress the copy again.
                response.headers.responseCompression = .disable
            } else {
                response = try await request.fileio.asyncStreamFile(at: path)
            }
            if hasCopy { response.headers.replaceOrAdd(name: .vary, value: "Accept-Encoding") }
            response.headers.replaceOrAdd(name: .cacheControl, value: Self.immutable)
            return response
        }

        let roots = AssetLoadPaths.roots(in: URL(fileURLWithPath: workingDirectory))
        for root in roots {
            let path = root.url.appendingPathComponent(name).path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                !isDirectory.boolValue
            else { continue }
            let response = try await request.fileio.asyncStreamFile(at: path)
            response.headers.cacheControl = .init(noCache: true)
            return response
        }
        let searched =
            roots.isEmpty
            ? "none — no app/assets/*, app/javascript or vendor/javascript directory under \(workingDirectory)"
            : roots.map(\.relativePath).joined(separator: ", ")
        return notFound(
            "asset \"\(name)\" not found in any asset load path (searched: \(searched))", request: request)
    }

    /// Whether `Accept-Encoding` names gzip, or `*`, and does not refuse it
    /// with `q=0`. A quality it cannot read counts as a refusal.
    static func acceptsGzip(_ headers: HTTPHeaders) -> Bool {
        var gzip: Bool?
        var any = false
        for coding in headers[canonicalForm: "Accept-Encoding"] {
            let parts = coding.split(separator: ";").map {
                $0.trimmingCharacters(in: .whitespaces).lowercased()
            }
            guard let name = parts.first else { continue }
            let accepted = parts.dropFirst().allSatisfy {
                !$0.hasPrefix("q=") || (Double($0.dropFirst(2)) ?? 0) > 0
            }
            switch name {
            case "gzip", "x-gzip": gzip = accepted
            case "*": any = accepted
            default: break
            }
        }
        return gzip ?? any
    }

    private func notFound(_ message: String, request: Request) -> Response {
        request.logger.warning("\(message)")
        var headers = HTTPHeaders()
        headers.contentType = .plainText
        return Response(status: .notFound, headers: headers, body: .init(string: message))
    }
}
