import Foundation

/// The signed name list a subscription carries in its `s` query value
/// (ADR 0071 decision 6, ADR 0041). Valid for a day: long enough for a tab
/// left open overnight to reconnect after a restart.
struct StreamSubscriptionToken: SignedMessage {
    // Never rename: renaming voids every subscription in open tabs.
    static let purpose = "cumulus turbo stream"
    static let lifetime: Duration = .seconds(86_400)

    /// The stream names, in the order the controller gave them.
    let names: [String]
}
