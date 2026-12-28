import CumulusCore
import MongoKitten

extension Model {
    /// Why this model cannot be registered: a KeyPath in `readonlyFields`
    /// `save` cannot leave alone, or an `Attachment?` field the list leaves
    /// out (ADR 0062, ADR 0094). `nil` when it can. Never traps.
    static var registrationProblem: String? {
        readonlyFieldsProblem ?? unlistedAttachmentProblem
    }

    /// The message for the first `Attachment?` field, embedded ones
    /// included, that `readonlyFields` does not cover, or `nil`. The field's
    /// real type is compared, so a type alias cannot hide one.
    private static var unlistedAttachmentProblem: String? {
        for keyPath in fieldKeyPaths where type(of: keyPath).valueType == CumulusCore.Attachment?.self {
            guard let path = fieldPath(keyPath)?.string else { continue }
            if let problem = attachmentProblem(at: path) { return problem }
        }
        return nil
    }

    /// Why `attach` and `purge` cannot write the attachment at `path`, or
    /// `nil` when `readonlyFields` names it or an embedded value around it.
    private static func attachmentProblem(at path: String) -> String? {
        let listed = resolvedReadonlyFields
        if let problem = listed.problem { return problem }
        if listed.names.contains(where: { path == $0 || path.hasPrefix($0 + ".") }) { return nil }
        return
            "\(Self.self).readonlyFields: \(path) is an Attachment and is not listed; add \\.\(path), or a stale save can write back an image whose file is gone (ADR 0094)"
    }

    /// The stored path of the attachment field `keyPath`; throws, before
    /// anything is stored or written, when `readonlyFields` does not cover
    /// it (ADR 0112). Registered models were checked at boot; this is the check for one
    /// left out of `app.cumulus.models`.
    static func attachmentPath(_ keyPath: KeyPath<Self, CumulusCore.Attachment?>) throws -> String {
        let path = try Condition<Self>.queryPath(keyPath)
        if let problem = attachmentProblem(at: path) { throw InvalidReadonlyFields(message: problem) }
        return path
    }

    /// Writes `attachment` (`nil` unsets) at `keyPath` of the stored
    /// document with this `_id`, and returns what the write replaced: one
    /// `findAndModify`, so of two concurrent swaps each gets the value it
    /// displaced (ADR 0094 §3). `found` is `false`, and nothing is written,
    /// when no document has the `_id`. Throws ``UpdateFailed`` when the
    /// server refuses the write.
    func swapAttachment(
        _ keyPath: KeyPath<Self, CumulusCore.Attachment?>, to attachment: CumulusCore.Attachment?,
        on db: Database
    ) async throws -> (found: Bool, replaced: CumulusCore.Attachment?) {
        let update = try FieldUpdate<Self>.updateDocument([.set(keyPath, to: attachment)])
        let reply = try await db.run { mongo in
            let command = mongo[Self.collection].findOneAndUpdate(
                where: ["_id": id], to: update, returnValue: .original
            ).command
            // Not the builder's `execute()`: its reply type drops `code` and
            // `errmsg`, so a refused write (`ok: 0`) would read as no document.
            return try await mongo.pool.next(for: .writable).executeCodable(
                command, decodeAs: SwapReply.self, namespace: mongo.commandNamespace, sessionId: nil,
                logMetadata: mongo.logMetadata, traceLabel: "FindAndModify<\(Self.collection)>")
        }
        guard reply.ok == 1 else {
            throw UpdateFailed<Self>(
                id: id, code: reply.code ?? 0, message: reply.errmsg ?? "the server refused the update")
        }
        guard let before = reply.value else { return (false, nil) }
        var value: Primitive? = before
        for key in try Self.attachmentPath(keyPath).split(separator: ".") {
            value = (value as? Document)?[String(key)]
        }
        // The swap is already written, so a value that is not an attachment
        // is reported as none replaced rather than thrown: there is no file
        // to name.
        let replaced = (value as? Document).flatMap {
            try? BSONDecoder().decode(CumulusCore.Attachment.self, from: $0)
        }
        return (true, replaced)
    }
}

/// The reply to `swapAttachment`'s `findAndModify`, with the refusal the
/// driver's `FindAndModifyReply` leaves out.
private struct SwapReply: Decodable {
    let ok: Int
    let value: Document?
    let code: Int?
    let errmsg: String?
}
