import CumulusCore

extension AttachmentStore {
    /// Stores `file` (when not `nil`) on `model`'s `field`, runs `save`, and
    /// only then removes the file it replaced (ADR 0069 decision 9).
    ///
    /// Rails analogue: `post.featured_image.attach(params[:featured_image])`
    /// followed by `post.save`, in Rails 6's order: the new file is kept
    /// only if the save succeeds, and the replaced one is purged after it.
    /// Where it differs: there is no callback, so this one call does what
    /// `has_one_attached` hooks into `save`; delete purges explicitly with
    /// ``AttachmentStore/purge(_:)-(Attachment?)``.
    ///
    /// ```swift
    /// do {
    ///     try await req.attachments.attach(draft.featuredImage, to: \.featuredImage, of: &post) {
    ///         try await $0.save(on: req.db)
    ///     }
    /// } catch let failed as ValidationFailed<Post> {
    ///     return .invalid(render(AdminPostsEdit(post: post, errors: failed.errors.fullMessages)))
    /// }
    /// ```
    ///
    /// - A `nil` file (the input left empty) runs `save` and touches
    ///   nothing: the stored image stays.
    /// - A refused file (``AttachmentRefused``: not a JPEG, PNG, GIF or WebP,
    ///   empty, or over 40 megapixels) throws `ValidationFailed<M>` with one
    ///   message on `field`, "must be a JPEG, PNG, GIF or WebP image" or "has
    ///   too many pixels (the limit is 40 megapixels)", and `save` does not
    ///   run, so the form re-renders with a 422.
    /// - A storage failure (``AttachmentError``) is rethrown before `save`
    ///   runs, so no document refers to a file never written.
    /// - If `save` throws, the new file is removed, `field` gets its old
    ///   value back, and the error is rethrown: the old file stays, and no
    ///   orphan is left.
    /// - If `save` returns, the replaced file, if any, is purged.
    public func attach<M: Model>(
        _ file: UploadedFile?, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
        accepting: AcceptedTypes = .images, save: (inout M) async throws -> Void
    ) async throws {
        guard let file else {
            try await save(&model)
            return
        }
        let stored: Attachment
        do {
            stored = try await store(file, accepting: accepting)
        } catch let refused as AttachmentRefused {
            var errors = ValidationErrors<M>()
            errors.add(field, refused.fieldMessage)
            throw ValidationFailed(errors: errors)
        }
        let replaced = model[keyPath: field]
        model[keyPath: field] = stored
        do {
            try await save(&model)
        } catch {
            await purge(stored)
            model[keyPath: field] = replaced
            throw error
        }
        await purge(replaced)
    }
}
