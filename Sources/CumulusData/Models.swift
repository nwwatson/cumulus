import CumulusCore
import Vapor

extension Application.Cumulus {
    /// The application's model types — every model whose `indexes`
    /// `cumulus db prepare` should create. Set it once in `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.models = [Post.self, Category.self, Tag.self]
    /// ```
    ///
    /// Rails analogue: none needed in Rails, which finds `ActiveRecord`
    /// subclasses by loading `app/models` at runtime. Swift has no runtime
    /// class enumeration, so the app lists its models in one place (ADR
    /// 0013 §8); a model left out keeps working but gets no indexes.
    /// Defaults to empty, and `db prepare` says so.
    public var models: [any Model.Type] {
        get { application.storage[ModelsKey.self] ?? [] }
        nonmutating set { application.storage[ModelsKey.self] = newValue }
    }
}

private struct ModelsKey: StorageKey {
    typealias Value = [any Model.Type]
}
