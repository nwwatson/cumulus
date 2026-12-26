import CumulusAssets
import CumulusTesting
import CumulusView
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194). Names no other file in the target uses.

extension StreamName {
    fileprivate static let alpha = StreamName("alpha")
    fileprivate static let beta = StreamName("beta")
    fileprivate static let gamma = StreamName("gamma")
}

/// A page that subscribes to `alpha` and `beta`, as a controller and its
/// template do.
private struct StreamPage: Template {
    let updates: StreamSubscription

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<main>")
        TurboStreamSource(subscription: updates).render(into: &buffer, context: context)
        buffer.raw("</main>")
    }
}

private struct StreamPageController: Controller {
    func show(_ req: Request) async throws -> Rendered<StreamPage> {
        render(StreamPage(updates: try BroadcastRoutes.streams.subscription(to: .alpha, .beta, on: req)))
    }
}

/// Sends every request to sign in, as `RequireAuthentication` does for a
/// signed-out browser.
private struct RefuseStreams: BeforeFilter {
    func before(_ req: Request) async throws {
        throw Abort.redirect(to: "/sign-in")
    }
}

private enum BroadcastRoutes: RouteDefinition {
    static let live = Namespace("live")
    static let streams = Broadcasts("streams", in: live)
    static let guarded = Broadcasts("guarded", in: live)
    /// The same last segment under another namespace: its tokens must not
    /// open `/live/streams`.
    static let elsewhere = Broadcasts("streams", in: Namespace("other"))
    static let page = Get("page", StreamPageController.show)

    static var body: some RouteContent {
        page
        streams
        Group(before: RefuseStreams()) {
            guarded
        }
        elsewhere
    }
}

/// A token for another purpose, carrying the same payload shape.
private struct OtherPurposeToken: SignedMessage {
    static let purpose = "not a turbo stream"
    static let lifetime: Duration = .seconds(86_400)
    let names: [String]
}

/// Writes what a broadcast's context gives a template: the form token
/// field, the importmap tags and an asset path.
private struct ContextProbe: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("[")
        buffer.text(context.csrfTokenField)
        buffer.raw("|")
        buffer.text(context.importmapTags)
        buffer.raw("]")
        buffer.text(context.assetPath("app.css"))
    }
}

// MARK: Support

/// Runs `test` against ``BroadcastRoutes`` with secrets configured.
private func withStreamApp(_ test: (Application) async throws -> Void) async throws {
    try await withCookieApp(routes: BroadcastRoutes.self, test)
}

/// A signed `s` value for `names`, for `route` (by default `/live/streams`).
private func token(
    _ app: Application, _ names: [String], for route: Broadcasts = BroadcastRoutes.streams, now: Date = .now
) throws -> String {
    try StreamSubscriptionToken(names: names).sign(with: app.cumulus.secrets, for: route, now: now)
}

/// What an in-memory stream request answered.
struct StreamResponse: Sendable {
    var status: HTTPResponseStatus
    var headers: HTTPHeaders
    var body: String

    var parsed: SSEParse { SSEParse(body) }
}

/// Sends `GET path` to `app` in memory and returns what it answered. A
/// stream's body is collected whole, so the request returns only once the
/// stream ends.
func streamRequest(_ app: Application, _ path: String) async throws -> StreamResponse {
    var captured = StreamResponse(status: .internalServerError, headers: [:], body: "")
    try await app.testing().test(.GET, path) { response in
        captured = StreamResponse(
            status: response.status, headers: response.headers, body: response.body.string)
    }
    return captured
}

/// Opens one in-memory stream per path, waits until each has subscribed,
/// runs `whileOpen`, closes the broker, and returns each response in path
/// order. No port and no sleep (ADR 0071 decision 10).
func openStreams(
    _ app: Application, _ paths: [String], whileOpen: () async throws -> Void
) async throws -> [StreamResponse] {
    let streams = app.cumulus.streams
    let before = streams.subscriberCount
    let tasks = paths.map { path in Task { try await streamRequest(app, path) } }
    while streams.subscriberCount < before + paths.count { await Task.yield() }
    try await whileOpen()
    streams.close()
    var responses: [StreamResponse] = []
    for task in tasks { responses.append(try await task.value) }
    return responses
}

/// A server-sent event body read back: its `retry`, each event's data (its
/// `data:` lines joined with LF) and how many comment lines it had. Lines
/// it does not know are kept in `unknown`.
struct SSEParse: Sendable {
    var retry: String?
    var events: [String] = []
    var comments = 0
    var unknown: [String] = []

    init(_ body: String) {
        var data: [String]?
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty {
                if let lines = data { events.append(lines.joined(separator: "\n")) }
                data = nil
            } else if line.hasPrefix(":") {
                comments += 1
            } else if line.hasPrefix("retry: ") {
                retry = String(line.dropFirst("retry: ".count))
            } else if line.hasPrefix("data: ") {
                data = (data ?? []) + [String(line.dropFirst("data: ".count))]
            } else {
                unknown.append(String(line))
            }
        }
    }

    /// Every event's data as one Turbo Stream body.
    func streams() throws -> RenderedTurboStreams {
        try RenderedTurboStreams(events.joined())
    }
}

// MARK: Tests

/// `Broadcasts`, the signed subscription and the in-process broker over the
/// in-memory wire (#440, ADR 0071).
@Suite("Broadcasts", .timeLimit(.minutes(1)))
struct BroadcastsTests {
    @Test("the stream source renders the route's path with an s token that verifies")
    func streamSourceRendersSignedPath() async throws {
        try await withStreamApp { app in
            let page = try await streamRequest(app, "/page")
            let prefix = #"<main><turbo-stream-source src="/live/streams?s="#
            let suffix = #""></turbo-stream-source></main>"#
            #expect(page.body.hasPrefix(prefix))
            #expect(page.body.hasSuffix(suffix))
            let token = String(page.body.dropFirst(prefix.count).dropLast(suffix.count))
            let signed = app.cumulus.secrets.verify(token, for: BroadcastRoutes.streams)
            #expect(signed?.names == ["alpha", "beta"])
            // Bound to its route: the same token does not verify for another.
            #expect(app.cumulus.secrets.verify(token, for: BroadcastRoutes.elsewhere) == nil)
        }
    }

    enum Tampering: String, CaseIterable, Sendable {
        case changedByte, truncated, expired, otherPurpose, missing
    }

    @Test(
        "a changed, truncated, expired, other-purpose or missing token answers 403 and subscribes nothing",
        arguments: Tampering.allCases)
    func tamperedStreamNameRefused(_ tampering: Tampering) async throws {
        try await withStreamApp { app in
            let valid = try token(app, ["alpha"])
            let query: String
            switch tampering {
            case .changedByte:
                var bytes = Array(valid.utf8)
                bytes[4] = bytes[4] == UInt8(ascii: "A") ? UInt8(ascii: "B") : UInt8(ascii: "A")
                query = "?s=" + String(decoding: bytes, as: UTF8.self)
            case .truncated:
                query = "?s=" + valid.dropLast(4)
            case .expired:
                query = "?s=" + (try token(app, ["alpha"], now: Date.now.addingTimeInterval(-86_401)))
            case .otherPurpose:
                query = "?s=" + (try OtherPurposeToken(names: ["alpha"]).sign(with: app.cumulus.secrets))
            case .missing:
                query = ""
            }
            let response = try await streamRequest(app, "/live/streams" + query)
            #expect(response.status == .forbidden)
            #expect(response.headers.first(name: "Content-Type") != "text/event-stream")
            #expect(app.cumulus.streams.subscriberCount == 0)
        }
    }

    @Test("a token signed for one Broadcasts route answers 403 at another, and opens its own")
    func tokenIsBoundToItsRoute() async throws {
        try await withStreamApp { app in
            let other = try token(app, ["alpha"], for: BroadcastRoutes.elsewhere)
            let live = try token(app, ["alpha"])
            let responses = try await openStreams(app, ["/other/streams?s=" + other]) {
                app.cumulus.streams.broadcast(to: .alpha, .append("a", text: "elsewhere"))
            }
            #expect(responses[0].status == .ok)
            #expect(try responses[0].parsed.streams().map(\.html) == ["elsewhere"])
            // `openStreams` closed the streams, so a token wrongly accepted
            // below answers 200 and ends at once instead of hanging the test.
            #expect(try await streamRequest(app, "/live/streams?s=" + other).status == .forbidden)
            #expect(try await streamRequest(app, "/other/streams?s=" + live).status == .forbidden)
            #expect(app.cumulus.streams.subscriberCount == 0)
        }
    }

    @Test("the keepalive is 15 s by default, and streams.keepaliveInterval reaches the route's stream")
    func keepaliveIntervalReachesStream() async throws {
        #expect(ServerSentEvents.defaultKeepaliveInterval == .seconds(15))
        // The in-memory body is read only once the stream ends, so there is
        // no keepalive to wait on while it is open. Under load a fixed 100 ms
        // window can pass before the keepalive task first runs (#589), so
        // each round opens a stream on a fresh app (closing the broker is
        // final) for a longer window, until one carries a keepalive. Every
        // window, and all of them together (8.5 s), stay under the 15 s
        // default, so a keepalive in any round can only come from the 5 ms
        // setting.
        var response: StreamResponse?
        for window: Duration in [
            .milliseconds(100), .milliseconds(400), .milliseconds(1600), .milliseconds(6400),
        ] {
            try await withStreamApp { app in
                #expect(app.cumulus.streams.keepaliveInterval == .seconds(15))
                app.cumulus.streams.keepaliveInterval = .milliseconds(5)
                let responses = try await openStreams(app, ["/live/streams?s=" + (try token(app, ["alpha"]))])
                {
                    try await Task.sleep(for: window)
                }
                response = responses[0]
            }
            if let response, response.parsed.comments >= 1 { break }
        }
        let last = try #require(response)
        #expect(last.status == .ok)
        #expect(last.parsed.comments >= 1)
        #expect(last.body.contains("\n\n:\n\n"))
    }

    @Test("record() with no names traps, as subscription(to:) does")
    func recordWithNoNamesTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            _ = app.cumulus.streams.record()
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("a stream recording needs at least one StreamName"))
        #else
            _ = result
        #endif
    }

    @Test("the group's refusing filter answers first, and nothing subscribes")
    func streamRouteRunsFilters() async throws {
        try await withStreamApp { app in
            let response = try await streamRequest(app, "/live/guarded?s=" + (try token(app, ["alpha"])))
            #expect(response.status == .seeOther)
            #expect(response.headers.first(name: .location) == "/sign-in")
            #expect(app.cumulus.streams.subscriberCount == 0)
        }
    }

    @Test("two subscribers on two names each receive only their own stream")
    func broadcastReachesOnlyItsStream() async throws {
        try await withStreamApp { app in
            let alpha = "/live/streams?s=" + (try token(app, ["alpha"]))
            let beta = "/live/streams?s=" + (try token(app, ["beta"]))
            let responses = try await openStreams(app, [alpha, beta]) {
                app.cumulus.streams.broadcast(to: .alpha, .append("a", text: "for alpha"))
                app.cumulus.streams.broadcast(to: .beta, .replace("b", ContextProbe()))
                app.cumulus.streams.broadcast(to: .gamma, .append("g", text: "for nobody"))
            }
            for response in responses {
                #expect(response.status == .ok)
                #expect(response.headers.first(name: "Content-Type") == "text/event-stream")
                #expect(response.headers.first(name: "Cache-Control") == "no-cache")
                #expect(response.headers.first(name: "X-Accel-Buffering") == "no")
                #expect(response.parsed.retry == "2000")
                #expect(response.parsed.unknown.isEmpty)
            }
            let heardAlpha = try responses[0].parsed.streams()
            #expect(heardAlpha.map(\.target) == ["a"])
            #expect(heardAlpha[0].html == "for alpha")
            // Both requests ended normally; neither left a subscriber behind
            // (the in-memory half of `closedSubscriberUnsubscribes`).
            #expect(app.cumulus.streams.subscriberCount == 0)
            let heardBeta = try responses[1].parsed.streams()
            #expect(heardBeta.map(\.action) == ["replace"])
            #expect(heardBeta.map(\.target) == ["b"])
        }
    }

    @Test("one connection signed for several names hears each of them")
    func oneConnectionHearsSeveralNames() async throws {
        try await withStreamApp { app in
            let both = "/live/streams?s=" + (try token(app, ["alpha", "beta"]))
            let responses = try await openStreams(app, [both]) {
                app.cumulus.streams.broadcast(to: .alpha, .append("a", text: "1"))
                app.cumulus.streams.broadcast(to: .gamma, .append("g", text: "2"))
                app.cumulus.streams.broadcast(to: .beta, .append("b", text: "3"))
            }
            #expect(try responses[0].parsed.streams().map(\.target) == ["a", "b"])
        }
    }

    @Test("concurrent broadcasts reach every subscriber in one order, each task's in its own order")
    func broadcastOrderIsPreserved() async throws {
        try await withStreamApp { app in
            let path = "/live/streams?s=" + (try token(app, ["alpha"]))
            let tasks = 4
            let each = 50
            let responses = try await openStreams(app, [path, path]) {
                let streams = app.cumulus.streams
                await withTaskGroup(of: Void.self) { group in
                    for task in 0..<tasks {
                        group.addTask {
                            for i in 0..<each {
                                streams.broadcast(to: .alpha, .append("t", text: "\(task)-\(i)"))
                            }
                        }
                    }
                }
            }
            let first = try responses[0].parsed.streams().map(\.html)
            let second = try responses[1].parsed.streams().map(\.html)
            #expect(first.count == tasks * each)
            #expect(first == second)
            for task in 0..<tasks {
                let own = first.filter { $0.hasPrefix("\(task)-") }
                #expect(own == (0..<each).map { "\(task)-\($0)" })
            }
        }
    }

    @Test("a broadcast renders with production asset paths, and no form token or importmap")
    func broadcastContextHasNoTokenOrImportmap() async throws {
        try await withJavaScriptRoot { root in
            _ = try AssetBuild.run(appRoot: root, path: "")
            try await withAssetsApp(
                .production(), root: root,
                configure: { app in try app.cumulus.assets.configure(importmap: jsImportmap) }
            ) { app in
                try await app.asyncBoot()
                // The importmap is configured and resolved: a page would get it.
                #expect(app.cumulus.assets.state?.importmapTags.value.isEmpty == false)
                let recording = app.cumulus.streams.record(.alpha)
                app.cumulus.streams.broadcast(to: .alpha, .replace("f", ContextProbe()))
                let streams = try recording.received()
                #expect(streams.count == 1)
                #expect(streams[0].html == "[|]/assets/\(AssetFixture.digested)")
            }
        }
    }

    @Test("a broadcast carries a remove, read back from a recording")
    func broadcastCarriesARemove() async throws {
        try await withStreamApp { app in
            let recording = app.cumulus.streams.record(.alpha)
            app.cumulus.streams.broadcast(to: .alpha, .remove("gone"), .append("a", text: "x"))
            let streams = try recording.received()
            #expect(streams.map(\.action) == ["remove", "append"])
            #expect(streams.map(\.target) == ["gone", "a"])
            #expect(streams.map(\.html) == ["", "x"])
        }
    }

    @Test("after close a valid subscribe gets 200, the retry preamble and an end; shutdown ends open streams")
    func subscribeAfterCloseGetsRetryAndEnd() async throws {
        try await withStreamApp { app in
            app.cumulus.streams.close()
            let response = try await streamRequest(app, "/live/streams?s=" + (try token(app, ["alpha"])))
            #expect(response.status == .ok)
            #expect(response.headers.first(name: "Content-Type") == "text/event-stream")
            #expect(response.body == "retry: 2000\n\n")
            #expect(app.cumulus.streams.subscriberCount == 0)
        }

        // An app with no queue: Core's own shutdown handler ends the stream.
        let app = try await Application.make(.testingApp)
        do {
            try app.cumulus.secrets.configure(reading: nil)
            try app.cumulus.routes(BroadcastRoutes.self)
            let path = "/live/streams?s=" + (try token(app, ["alpha"]))
            let open = Task { try await streamRequest(app, path) }
            while app.cumulus.streams.subscriberCount < 1 { await Task.yield() }
            app.cumulus.streams.broadcast(to: .alpha, .append("a", text: "before shutdown"))
            try await app.asyncShutdown()
            let response = try await open.value
            #expect(response.status == .ok)
            #expect(try response.parsed.streams().map(\.html) == ["before shutdown"])
        } catch {
            if !app.didShutdown { try? await app.asyncShutdown() }
            throw error
        }
    }

    @Test("the route table lists the stream route as a Broadcasts row with its filters")
    func routeTableRow() async throws {
        try await withStreamApp { app in
            let rows = app.cumulus.routeTable.filter { $0.controller == "Broadcasts" }
            #expect(rows.map(\.path) == ["/live/streams", "/live/guarded", "/other/streams"])
            #expect(rows.allSatisfy { $0.method == .GET && $0.action == nil && $0.parameter == nil })
            #expect(rows.map(\.filters) == [[], ["RefuseStreams"], []])
            #expect(rows.allSatisfy { $0.file == "CumulusCoreTests/BroadcastsTests.swift" })
        }
    }
}
