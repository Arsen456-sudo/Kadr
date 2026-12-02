import Foundation
import Security

struct CloudSession: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let userID: UUID
}
actor CloudAuth {
    static let shared = CloudAuth()
    private var session: CloudSession?
    private var refreshTask: Task<CloudSession, Error>?
    private var sessionGeneration = UUID()
    private let service = "app.kadr.cloud.session"
    init() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.kadr.cloud.session", kSecAttrAccount as String: "session", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data { session = try? JSONDecoder().decode(CloudSession.self, from: data) }
    }
    var userID: UUID? { session?.userID }
    func accessToken() async throws -> String {
        guard let session else { return "" }
        if session.expiresAt.timeIntervalSinceNow > 60 { return session.accessToken }
        if let refreshTask {
            let generation = sessionGeneration
            let next = try await refreshTask.value
            guard generation == sessionGeneration else { throw CancellationError() }
            return next.accessToken
        }
        let generation = sessionGeneration
        let task = Task { try await self.authenticate("token?grant_type=refresh_token", body: ["refresh_token": session.refreshToken]) }
        refreshTask = task; defer { if generation == sessionGeneration { refreshTask = nil } }
        let next = try await task.value
        guard generation == sessionGeneration else { throw CancellationError() }
        try save(next); return next.accessToken
    }
    func requestCode(email: String) async throws {
        _ = try await auth("otp", body: ["email": email, "create_user": true])
    }
    func verifyCode(email: String, code: String) async throws {
        var body = ["email": email, "token": code, "type": "email"]
        if let url = URLComponents(string: code), url.host == CloudConfiguration.current?.supabaseURL.host,
           let token = url.queryItems?.first(where: { $0.name == "token_hash" || $0.name == "token" })?.value {
            let type = url.queryItems?.first(where: { $0.name == "type" })?.value ?? "email"
            guard ["email", "magiclink", "signup"].contains(type) else { throw CloudFailure.message(L("Це посилання не для входу.")) }
            body = ["token_hash": token, "type": type]
        }
        let next = try await authenticate("verify", body: body)
        try save(next)
    }
    func exchangeCode(_ code: String, verifier: String) async throws {
        let next = try await authenticate("token?grant_type=pkce", body: ["auth_code": code, "code_verifier": verifier]); try save(next)
    }
    func signInWithApple(idToken: String, nonce: String) async throws {
        let next = try await authenticate("token?grant_type=id_token", body: ["provider": "apple", "id_token": idToken, "nonce": nonce]); try save(next)
    }
    func signOut() async {
        let old = session
        clearSession()
        if let old { Task { _ = try? await self.auth("logout?scope=local", body: [:], bearer: old.accessToken) } }
    }
    private func clearSession() {
        sessionGeneration = UUID(); refreshTask?.cancel(); refreshTask = nil
        session = nil
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"] as CFDictionary)
        Task { @MainActor in NotificationCenter.default.post(name: .kadrCloudSessionChanged, object: nil) }
    }
    private func save(_ value: CloudSession) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
        let data = try JSONEncoder().encode(value)
        let result = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecItemNotFound {
            var insert = query; insert[kSecValueData as String] = data; insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw CloudFailure.message(L("Не вдалося захистити сесію у В’язці ключів.")) }
        } else if result != errSecSuccess { throw CloudFailure.message(L("Не вдалося зберегти сесію.")) }
        if session?.userID != value.userID { sessionGeneration = UUID(); refreshTask?.cancel(); refreshTask = nil }
        session = value
        Task { @MainActor in NotificationCenter.default.post(name: .kadrCloudSessionChanged, object: nil) }
    }
    private func authenticate(_ path: String, body: [String: String]) async throws -> CloudSession {
        let data = try await auth(path, body: body)
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], let access = value["access_token"] as? String,
              let refresh = value["refresh_token"] as? String, let user = value["user"] as? [String: Any], let rawID = user["id"] as? String, let id = UUID(uuidString: rawID) else { throw CloudFailure.message(L("Сервер не підтвердив вхід.")) }
        return CloudSession(accessToken: access, refreshToken: refresh, expiresAt: Date(timeIntervalSinceNow: value["expires_in"] as? Double ?? 3600), userID: id)
    }
    private func auth(_ path: String, body: [String: Any], bearer: String? = nil) async throws -> Data {
        guard let configuration = CloudConfiguration.current else { throw SocialError.unavailable }
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        var url = URLComponents(url: configuration.supabaseURL.appending(path: "auth/v1/" + parts[0]), resolvingAgainstBaseURL: false)!
        if parts.count == 2 { url.percentEncodedQuery = parts[1] }
        var request = URLRequest(url: url.url!); request.httpMethod = "POST"; request.timeoutInterval = 30
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey"); request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await CloudHTTP.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            if path == "token?grant_type=refresh_token", let response = response as? HTTPURLResponse, [400,401].contains(response.statusCode) { clearSession() }
            if let response = response as? HTTPURLResponse {
                throw KadrFailure.http(response.statusCode, data: data, requestID: response.value(forHTTPHeaderField: "X-Kadr-Request-ID"), operation: "auth.session")
            }
            throw KadrFailure(code: "KDR-4002", source: "PROTOCOL", operation: "auth.session")
        }
        return data
    }
}
extension Notification.Name { static let kadrCloudSessionChanged = Notification.Name("Kadr.cloudSessionChanged") }
