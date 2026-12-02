import Foundation

/// UserDefaults provides synchronized reads; UI and model guards can read this
/// snapshot without reaching into the MainActor-isolated refresh coordinator.
enum AppFeatureSnapshot {
    static let inboxCacheKey = "kadr.features.ios.inbox"
    static var inboxEnabled: Bool {
        UserDefaults.standard.object(forKey: inboxCacheKey) as? Bool ?? true
    }
}
