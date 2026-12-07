import CumulusCore
import CumulusData
import Foundation

extension Post {
    /// What the post form sends. Rails analogue:
    /// `params.expect(post: [:title, :body, :published_at])`.
    struct Draft: Decodable, Sendable {
        var title: String
        var body: String
        var publishedAt: Date?
    }

    /// Copies every field of `draft`. A field the form leaves out is reset
    /// (ADR 0027 decision 3). Rails analogue: `assign_attributes(post_params)`.
    mutating func apply(_ draft: Draft) {
        self.title = draft.title
        self.body = draft.body
        self.publishedAt = draft.publishedAt
    }
}
