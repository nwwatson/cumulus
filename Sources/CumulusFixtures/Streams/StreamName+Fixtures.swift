import CumulusCore

/// The fixture's one broadcast stream (#440, ADR 0071). Rails analogue: the
/// string a dummy app passes to `turbo_stream_from` and `broadcast_*_to`.
extension StreamName {
    /// The reminder edit page's updates, sent by ``RefreshReminderJob``.
    static let reminders = StreamName("reminders")
}
