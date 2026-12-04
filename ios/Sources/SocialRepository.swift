import Foundation

struct ChatMessage: Codable, Identifiable, Equatable {
    let id: UUID
    let senderID: UUID
    let recipientID: UUID
    var text: String
    let createdAt: Date
    var replyTo: UUID? = nil
    var reactions: [String: String]? = nil
    var edited: Bool? = nil
    var attachmentFile: String? = nil
    var attachmentKind: String? = nil
    var attachmentRemoteURL: URL? = nil
    var postID: String? = nil
    var isSavedMessage: Bool { senderID == recipientID }
}

struct ConversationSummary: Codable, Identifiable {
    let profile: Profile
    let lastMessage: ChatMessage
    var id: UUID { profile.id }
}

enum SocialError: LocalizedError {
    case accountRequired, followRequired, unavailable, invalidMessage
    var errorDescription: String? {
        switch self {
        case .accountRequired: return L("Спочатку увійди в акаунт.")
        case .followRequired: return L("Підпишись на користувача, щоб почати чат.")
        case .unavailable: return L("Не вдалося завантажити дані. Спробуй ще раз.")
        case .invalidMessage: return L("Повідомлення має містити від 1 до 4000 символів.")
        }
    }
}

@MainActor
protocol SocialRepository {
    func search(handle: String) async throws -> [Profile]
    func setFollowing(_ following: Bool, profileID: UUID) async throws
    func conversations() async throws -> [ConversationSummary]
    func messages(with profileID: UUID) async throws -> [ChatMessage]
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage
    func send(message: ChatMessage) async throws -> ChatMessage
}

@MainActor
final class LocalSocialRepository: SocialRepository {
    let store: LocalStore
    init(store: LocalStore) { self.store = store }
    func search(handle: String) async throws -> [Profile] { store.searchProfiles(handle) }
    func setFollowing(_ following: Bool, profileID: UUID) async throws {
        guard store.active != nil else { throw SocialError.accountRequired }
        guard let profile = store.profile(profileID) else { throw SocialError.unavailable }
        if store.follows(profile) != following { store.toggleFollow(profile) }
        if let error = store.errorMessage { throw NSError(domain: "Kadr.Storage", code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
    }
    func conversations() async throws -> [ConversationSummary] {
        guard store.active != nil else { throw SocialError.accountRequired }
        return store.conversations()
    }
    func messages(with profileID: UUID) async throws -> [ChatMessage] {
        guard store.active != nil else { throw SocialError.accountRequired }
        return store.messages(with: profileID)
    }
    func send(message: ChatMessage) async throws -> ChatMessage {
        guard message.senderID == store.active?.id else { throw SocialError.accountRequired }
        _ = try store.sendMessage(message.text, to: message.recipientID, id: message.id)
        guard store.updateState({ state in
            if let index = state.messages?.firstIndex(where: { $0.id == message.id }) { state.messages?[index] = message }
        }) else { throw SocialError.unavailable }
        try await store.flush()
        NotificationCenter.default.post(name: .kadrMessagesDidChange, object: store)
        return message
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        let message = try store.sendMessage(text, to: profileID, id: id)
        try await store.flush()
        return message
    }
}

// Inject this implementation after server authentication is enabled. Tokens are
// supplied by the account session, never embedded in the public app or repository.
@MainActor
final class RemoteSocialRepository: SocialRepository {
    private struct Failure: Decodable { let error: String }
    private let baseURL: URL
    private let token: () async throws -> String
    private let session: URLSession
    init(baseURL: URL, session: URLSession = CloudHTTP.session, token: @escaping () async throws -> String) {
        self.baseURL = baseURL
        self.session = session
        self.token = token
    }
    private func request<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil,
                                       query: [URLQueryItem] = []) async throws -> T {
        guard baseURL.scheme == "https" else { throw SocialError.unavailable }
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue("ios", forHTTPHeaderField: "X-Kadr-Platform")
        request.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0", forHTTPHeaderField: "X-Kadr-Version")
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 20
        let bearer = try await token()
        if !bearer.isEmpty { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await CloudHTTP.data(for: request, session: session)
        guard let response = response as? HTTPURLResponse else { throw SocialError.unavailable }
        guard (200..<300).contains(response.statusCode) else {
            throw KadrFailure.http(response.statusCode, data: data, requestID: response.value(forHTTPHeaderField: "X-Kadr-Request-ID"), operation: KadrFailure.operation(request.url, method: method))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            if let number = try? value.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: number) }
            let text = try value.decode(String.self)
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: text) else { throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid date") }
            return date
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw KadrFailure.wrap(error, operation: KadrFailure.operation(request.url, method: method)) }
    }
    func send(message: ChatMessage) async throws -> ChatMessage {
        try await request("conversations/\(message.recipientID.uuidString)/messages", method: "POST", body: JSONEncoder().encode(message))
    }
    func search(handle: String) async throws -> [Profile] {
        try await request("users", query: [URLQueryItem(name: "handle", value: handle)])
    }
    func setFollowing(_ following: Bool, profileID: UUID) async throws {
        struct Result: Decodable { let following: Bool }
        let _: Result = try await request("users/\(profileID.uuidString)/follow", method: following ? "PUT" : "DELETE")
    }
    func conversations() async throws -> [ConversationSummary] { try await request("conversations") }
    func messages(with profileID: UUID) async throws -> [ChatMessage] {
        try await request("conversations/\(profileID.uuidString)/messages")
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        struct Body: Encodable { let id: UUID; let text: String }
        return try await request("conversations/\(profileID.uuidString)/messages", method: "POST",
                                 body: JSONEncoder().encode(Body(id: id, text: text)))
    }
}

extension SocialError: KadrFailureProviding {
    var kadrFailure: KadrFailure {
        switch self {
        case .accountRequired: return KadrFailure(code: "KDR-2001", source: "AUTH")
        case .followRequired: return KadrFailure(code: "KDR-2002", source: "AUTH")
        case .invalidMessage: return KadrFailure(code: "KDR-6002", source: "CLIENT")
        case .unavailable: return KadrFailure(code: "KDR-9000", source: "CLIENT")
        }
    }
}
