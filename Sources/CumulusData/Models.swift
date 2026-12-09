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

    /// Models the framework itself owns — `cumulus_jobs` (ADR 0040 §3) —
    /// which `db prepare` prepares with the app's own ``models``. A
    /// framework target adds to it with ``registerFrameworkModel(_:)`` when
    /// the app turns that subsystem on; the app never lists them, and
    /// ``models`` never contains them. Defaults to empty.
    package var frameworkModels: [any Model.Type] {
        application.storage[FrameworkModelsKey.self] ?? []
    }

    /// Adds `model` to ``frameworkModels`` unless it is already there, so a
    /// subsystem configured twice registers its collection once.
    package func registerFrameworkModel(_ model: any Model.Type) {
        var current = frameworkModels
        guard !current.contains(where: { ObjectIdentifier($0) == ObjectIdentifier(model) }) else { return }
        current.append(model)
        application.storage[FrameworkModelsKey.self] = current
    }
}

private struct ModelsKey: StorageKey {
    typealias Value = [any Model.Type]
}

private struct FrameworkModelsKey: StorageKey {
    typealias Value = [any Model.Type]
}
