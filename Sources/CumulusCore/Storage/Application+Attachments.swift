import Vapor

extension Application.Cumulus {
    /// The application's attachment storage (ADR 0069, ADR 0082 decision 1):
    /// configured here in `configure`, and used from a job, which has no
    /// request. Rails analogue: `ActiveStorage::Blob.service`.
    ///
    /// ```swift
    /// try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/")
    /// ```
    public var attachments: AttachmentStore {
        AttachmentStore(application: application, request: nil)
    }
}

extension Request {
    /// The application's attachment storage, able to stream a private
    /// ``AttachmentStore/download(_:)`` through this request. Rails
    /// analogue: `ActiveStorage::Blob` and `send_blob_stream` in a
    /// controller. Not `req.storage`: Vapor already has one.
    public var attachments: AttachmentStore {
        AttachmentStore(application: application, request: self)
    }
}
