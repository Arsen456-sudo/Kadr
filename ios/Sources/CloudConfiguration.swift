import Foundation

struct CloudConfiguration: Decodable, Sendable {
    let enabled: Bool
    let apiURL: URL
    let supabaseURL: URL
    let publishableKey: String
    let appleSignInEnabled: Bool?
    static let current: CloudConfiguration? = {
        guard let url = Bundle.main.url(forResource: "CloudConfiguration", withExtension: "json"),
              let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(CloudConfiguration.self, from: data), value.enabled,
              value.apiURL.scheme == "https", value.supabaseURL.scheme == "https" else { return nil }
        return value
    }()
}
enum CloudFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let text): return text } }
}
