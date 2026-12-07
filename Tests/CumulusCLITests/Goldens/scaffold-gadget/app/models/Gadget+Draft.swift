import CumulusCore
import CumulusData
import Foundation

extension Gadget {
    /// What the gadget form sends. Rails analogue:
    /// `params.expect(gadget: [:name])`.
    struct Draft: Decodable, Sendable {
        var name: String
    }

    /// Copies every field of `draft`. A field the form leaves out is reset
    /// (ADR 0027 decision 3). Rails analogue:
    /// `assign_attributes(gadget_params)`.
    mutating func apply(_ draft: Draft) {
        self.name = draft.name
    }
}
