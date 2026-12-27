import Vapor

/// How `App routes` lays out ``Application/Cumulus-swift.struct/routeTable``:
/// one line per route, in registration order, fixed-width left-aligned
/// columns with two-space gutters, no header and no borders (so the output
/// stays grep-friendly).
///
/// Columns: method, path, `Controller#action` (a `Resources` or `Resource` row) or
/// `Controller (file:line)` (a `Root`/`Get` row, ADR 0010 §6 — Swift cannot
/// recover a method's name from a function value, so the declaration site
/// stands in), filters, and the param check (`String`, or `String, .slug`
/// when constrained). A non-GET row whose form-token check is off ends its
/// filters cell with `formToken: .skip`, spelled as the source spells it
/// (ADR 0033 decision 7); then a `Get(…, accepts:)` row with its types,
/// `accepts: [application/ld+json]` (ADR 0103), a row inside `Group(errors: .json)` with
/// `errors: .json`, a route declared `acceptingBody(upTo:)` with its limit,
/// `body: 16mb` (ADR 0081), and an upload route's row with its limit,
/// `uploads: 10mb` (ADR 0079 decision 2).
enum RouteTableFormat {
    static func lines(_ entries: [RouteEntry]) -> [String] {
        guard !entries.isEmpty else { return ["no routes registered"] }
        let rows = entries.map { entry -> [String] in
            let action =
                entry.action.map { "\(entry.controller)#\($0)" }
                ?? "\(entry.controller) (\(entry.file):\(entry.line))"
            let param =
                entry.parameter.map { parameter in
                    entry.constraint.map { "\(parameter), .\($0)" } ?? parameter
                } ?? ""
            let skipsFormToken = entry.method != .GET && !entry.checksFormToken
            // Statements, not one `+` chain: Swift 6.2 cannot type-check
            // the chain in reasonable time.
            var filters = entry.filters
            if skipsFormToken { filters.append("formToken: .skip") }
            if !entry.accepts.isEmpty {
                filters.append("accepts: [\(entry.accepts.joined(separator: ", "))]")
            }
            if entry.errorFormat == .json { filters.append("errors: .json") }
            if let limit = entry.bodyLimit { filters.append("body: \(byteCount(limit))") }
            if let limit = entry.uploadLimit { filters.append("uploads: \(byteCount(limit))") }
            return [entry.method.rawValue, entry.path, action, filters.joined(separator: ", "), param]
        }
        let widths = (0..<5).map { column in rows.map { $0[column].count }.max() ?? 0 }
        return rows.map { row in
            let line = row.enumerated().map { column, cell in
                cell + String(repeating: " ", count: widths[column] - cell.count)
            }.joined(separator: "  ")
            return String(line.reversed().drop { $0 == " " }.reversed())
        }
    }

    /// `10mb` or `512kb` when `bytes` is a whole number of MiB or KiB, as
    /// `ByteCount`'s literals spell it; the byte count otherwise.
    static func byteCount(_ bytes: Int) -> String {
        if bytes > 0, bytes % 1_048_576 == 0 { return "\(bytes / 1_048_576)mb" }
        if bytes > 0, bytes % 1_024 == 0 { return "\(bytes / 1_024)kb" }
        return String(bytes)
    }
}

/// `App routes` — prints the application's route table. Rails analogue:
/// `bin/rails routes`. Registered by ``Application/Cumulus-swift.struct/routes(_:)``,
/// replacing Vapor's stock `routes` command (method and path only).
struct RouteTableCommand: AsyncCommand {
    struct Signature: CommandSignature {
        init() {}
    }

    let help =
        "Print the application's route table: method, path, controller#action or declaration site, filters (and formToken: .skip, accepts: [<types>], errors: .json, body: <limit>, uploads: <limit>), param check."

    func run(using context: CommandContext, signature: Signature) async throws {
        for line in RouteTableFormat.lines(context.application.cumulus.routeTable) {
            context.console.print(line)
        }
    }
}
