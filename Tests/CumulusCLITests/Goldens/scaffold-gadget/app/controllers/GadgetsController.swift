import CumulusCore
import CumulusData
import Vapor

/// Lists, shows, creates, edits and deletes gadgets. Rails analogue:
/// `GadgetsController` from `bin/rails generate scaffold`.
struct GadgetsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(GadgetsIndex(gadgets: try await Gadget.all(on: req.db)))
    }

    func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        render(GadgetsShow(gadget: try await Gadget.find(\.id, id, on: req.db)))
    }

    func new(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(GadgetsNew(gadget: Gadget(), errors: []))
    }

    func create(_ req: Request) async throws -> FormOutcome {
        var gadget = Gadget()
        gadget.apply(try req.form(Gadget.Draft.self))
        do {
            try await gadget.create(on: req.db)
        } catch let failed as ValidationFailed<Gadget> {
            return .invalid(render(GadgetsNew(gadget: gadget, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.gadgets.path(gadget.id), notice: "Gadget was successfully created.")
    }

    func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        render(GadgetsEdit(gadget: try await Gadget.find(\.id, id, on: req.db), errors: []))
    }

    func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        var gadget = try await Gadget.find(\.id, id, on: req.db)
        gadget.apply(try req.form(Gadget.Draft.self))
        do {
            try await gadget.save(on: req.db)
        } catch let failed as ValidationFailed<Gadget> {
            return .invalid(render(GadgetsEdit(gadget: gadget, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.gadgets.path(gadget.id), notice: "Gadget was successfully updated.")
    }

    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        try await Gadget.find(\.id, id, on: req.db).delete(on: req.db)
        return .redirect(to: Routes.gadgets.path(), notice: "Gadget was successfully destroyed.")
    }
}
