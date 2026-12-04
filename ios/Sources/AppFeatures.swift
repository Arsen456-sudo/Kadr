import Foundation

/// Public availability flags; only database administrators can change them.
@MainActor
final class AppFeatures {
    static let shared = AppFeatures()
    private var publishedInboxEnabled: Bool
    private var loop: Task<Void, Never>?
    private var refreshing = false

    private init() {
        publishedInboxEnabled = AppFeatureSnapshot.inboxEnabled
    }
    func setActive(_ active: Bool) {
        if !active { loop?.cancel(); loop = nil; return }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }
    func refresh() async {
        guard !refreshing, let base = CloudConfiguration.current?.apiURL else { return }
        refreshing = true; defer { refreshing = false }
        Task { await AppGovernance.shared.refresh() }
        do {
            var components = URLComponents(url: base.appending(path: "features"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "platform", value: "ios")]
            var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue("ios", forHTTPHeaderField: "X-Kadr-Platform")
            request.setValue("Kadr-iOS", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            struct Configuration: Decodable { let platform: String; let inboxEnabled: Bool }
            let value = try JSONDecoder().decode(Configuration.self, from: data)
            guard value.platform == "ios" else { return }
            UserDefaults.standard.set(value.inboxEnabled, forKey: AppFeatureSnapshot.inboxCacheKey)
            if publishedInboxEnabled != value.inboxEnabled {
                publishedInboxEnabled = value.inboxEnabled
                NotificationCenter.default.post(name: .kadrFeaturesDidChange, object: self)
            }
        } catch { /* Retain the last known configuration when offline. */ }
    }
}

extension Notification.Name {
    static let kadrFeaturesDidChange = Notification.Name("Kadr.featuresDidChange")
}
