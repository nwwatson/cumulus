import CumulusCore

extension AttachmentStore {
    /// Stores `file` (when not `nil`), runs `save`, writes `model`'s `field`
    /// by itself, and only then removes the file that write replaced (ADR
    /// 0069 decision 9, ADR 0094).
    ///
    /// Rails analogue: `post.featured_image.attach(params[:featured_image])`
    /// followed by `post.save`, in Rails 6's order: the new file is kept
    /// only if the save succeeds, and the replaced one is purged after it.
    /// Where it differs: there is no callback, so this one call does what
    /// `has_one_attached` hooks into `save`; delete purges explicitly with
    /// ``AttachmentStore/purge(_:)-(Attachment?)``. Active Storage keeps the
    /// attachment in its own table; here it is a field of the document, so
    /// the model lists it in `readonlyFields` and `save` never writes it.
    ///
    /// ```swift
    /// do {
    ///     try await req.attachments.attach(
    ///         draft.featuredImage, to: \.featuredImage, of: &post, on: req.db
    ///     ) {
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
    /// - Once `save` returns, `field` is written in one step that returns
    ///   what it replaced, and that file is purged. Two uploads at once each
    ///   purge the one they displaced.
    /// - If the document is gone by then, the new file is removed, `field`
    ///   gets its old value back, and ``ModelNotFound`` is thrown.
    /// - If that write fails any other way (``UpdateFailed`` when the server
    ///   refused it, or a driver error), the new file stays: a write whose
    ///   reply was lost may have reached the server, and an orphan is better
    ///   than a document whose image is gone. What `save` wrote is stored.
    ///
    /// Throws, before anything is stored, when `field` is not in the model's
    /// `readonlyFields`. A registered model is checked at boot.
    public func attach<M: Model>(
        _ file: UploadedFile?, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
        on db: Database, accepting: AcceptedTypes = .images, save: (inout M) async throws -> Void
    ) async throws {
        _ = try M.attachmentPath(field)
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
        try await attach(stored, to: field, of: &model, on: db, save: save)
    }

    /// Attaches an image already in storage, as
    /// ``attach(_:to:of:on:accepting:save:)`` attaches an upload: runs
    /// `save`, writes `field` by itself, then purges what it replaced (ADR
    /// 0094 §4). Rails analogue: `post.featured_image.attach(blob)`.
    ///
    /// ```swift
    /// let image = try await req.attachments.store(bytes, filename: name, accepting: .images)
    /// try await req.attachments.attach(image, to: \.featuredImage, of: &post, on: req.db) {
    ///     try await $0.save(on: req.db)
    /// }
    /// ```
    ///
    /// The call owns `image` from here on: it is purged when `save` throws
    /// or the document is gone. Give it an image no other document refers
    /// to.
    public func attach<M: Model>(
        _ image: Attachment, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
        on db: Database, save: (inout M) async throws -> Void
    ) async throws {
        _ = try M.attachmentPath(field)
        let before = model[keyPath: field]
        model[keyPath: field] = image
        do {
            try await save(&model)
        } catch {
            await purge(image)
            model[keyPath: field] = before
            throw error
        }
        let swap = try await model.swapAttachment(field, to: image, on: db)
        guard swap.found else {
            await purge(image)
            model[keyPath: field] = before
            throw ModelNotFound<M>(id: model.id)
        }
        // After a `create`, the document already held `image`.
        if swap.replaced?.key != image.key { await purge(swap.replaced) }
    }

    /// Clears `model`'s `field` in the stored document, then removes the
    /// file it held (ADR 0094 §4). Rails analogue:
    /// `site.email_header_logo.purge`.
    ///
    /// ```swift
    /// try await req.attachments.purge(\.email.headerLogo, of: &site, on: req.db)
    /// ```
    ///
    /// The file removed is the stored one, which may be newer than the one
    /// `model` carries. `field` is `nil` on `model` afterwards. Does nothing
    /// more when the document is gone or has no image. Like `updateAll`, it
    /// runs no validations or hooks and leaves `updatedAt` alone. Throws when
    /// `field` is not in the model's `readonlyFields`.
    public func purge<M: Model>(
        _ field: WritableKeyPath<M, Attachment?>, of model: inout M, on db: Database
    ) async throws {
        _ = try M.attachmentPath(field)
        let swap = try await model.swapAttachment(field, to: nil, on: db)
        model[keyPath: field] = nil
        await purge(swap.replaced)
    }
}
