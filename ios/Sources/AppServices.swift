import Foundation

@MainActor
final class AppServices: SocialRepository {
    private let store: LocalStore
    private var backend: any SocialRepository
    private let savedMessages: any SavedMessagesRepository
    private(set) var sync: FeatureSyncEngine?
    var social: any SocialRepository { self }
    init(store: LocalStore, serverURL: URL? = nil, token: (@Sendable () async throws -> String)? = nil, savedMessages: (any SavedMessagesRepository)? = nil) {
        self.store = store; backend = LocalSocialRepository(store: store)
        self.savedMessages = savedMessages ?? LocalSavedMessagesRepository(store: store)
        if let serverURL, let token { configure(serverURL: serverURL, token: token) }
    }
    func configure(serverURL: URL, token: @escaping @Sendable () async throws -> String) {
        let engine = FeatureSyncEngine(store: store, transport: HTTPFeatureTransport(baseURL: serverURL, token: token))
        sync = engine; backend = SyncedSocialRepository(store: store, engine: engine)
    }
    func configureCloud(serverURL: URL, token: @escaping @Sendable () async throws -> String) {
        sync?.cancel()
        let engine = FeatureSyncEngine(store: store, transport: CloudTransport(baseURL: serverURL, token: token))
        sync = engine
        backend = CloudSocialRepository(store: store, remote: RemoteSocialRepository(baseURL: serverURL, token: token), engine: engine)
    }
    func search(handle: String) async throws -> [Profile] { try await backend.search(handle: handle) }
    func setFollowing(_ following: Bool, profileID: UUID) async throws { try await backend.setFollowing(following, profileID: profileID) }
    func conversations() async throws -> [ConversationSummary] { guard AppFeatureSnapshot.inboxEnabled else { return [] }; return try await backend.conversations() }
    func messages(with profileID: UUID) async throws -> [ChatMessage] {
        guard AppFeatureSnapshot.inboxEnabled else { return [] }
        if !store.isCloudEnabled, profileID == store.active?.id { return try await savedMessages.messages(ownerID: profileID) }
        return try await backend.messages(with: profileID)
    }
    func send(message: ChatMessage) async throws -> ChatMessage {
        try store.validateMessageRecipient(message.recipientID)
        let owner = store.active?.id
        guard owner == message.senderID else { throw SocialError.accountRequired }
        if store.isCloudEnabled, let file = message.attachmentFile, let configuration = CloudConfiguration.current {
            let transport = CloudTransport(baseURL: configuration.apiURL, token: {
                guard await CloudAuth.shared.userID == owner else { throw CancellationError() }
                return try await CloudAuth.shared.accessToken()
            })
            try await transport.upload(file: LocalStore.directory.appendingPathComponent(file))
        }
        guard owner == store.active?.id else { throw CancellationError() }
        try store.validateMessageRecipient(message.recipientID)
        return try await backend.send(message: message)
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        try store.validateMessageRecipient(profileID)
        if !store.isCloudEnabled, profileID == store.active?.id { return try await savedMessages.send(text: text, ownerID: profileID, id: id) }
        return try await backend.send(text: text, to: profileID, id: id)
    }
}

@MainActor private final class CloudSocialRepository: SocialRepository {
    private let store: LocalStore
    private let remote: RemoteSocialRepository
    private let engine: FeatureSyncEngine
    init(store: LocalStore, remote: RemoteSocialRepository, engine: FeatureSyncEngine) { self.store = store; self.remote = remote; self.engine = engine }
    func search(handle: String) async throws -> [Profile] {
        let profiles = try await remote.search(handle: handle)
        profiles.forEach(store.acceptCloudProfile); return profiles
    }
    func setFollowing(_ following: Bool, profileID: UUID) async throws {
        try await remote.setFollowing(following, profileID: profileID)
        try await LocalSocialRepository(store: store).setFollowing(following, profileID: profileID)
    }
    func conversations() async throws -> [ConversationSummary] {
        let rows = try await remote.conversations()
        rows.forEach { store.acceptCloudProfile($0.profile) }; return rows
    }
    func messages(with profileID: UUID) async throws -> [ChatMessage] {
        let owner = store.active?.id
        let messages: [ChatMessage]
        do { messages = try await remote.messages(with: profileID) }
        catch {
            guard owner == store.active?.id else { throw CancellationError() }
            let cached = store.messages(with: profileID)
            if !cached.isEmpty { return cached }
            throw error
        }
        guard owner == store.active?.id else { throw CancellationError() }
        let changes = FeatureSyncEngine.chatChanges(store: store, peer: profileID)
        let serverIDs = Set(messages.map(\.id))
        let oldest = messages.map(\.createdAt).min() ?? .distantPast
        let pending = Dictionary(store.messages(with: profileID).map { ($0.id, $0) }, uniquingKeysWith: { _, next in next })
        let merged = messages.filter { !changes.deleted.contains($0.id) }.map { message -> ChatMessage in
            var value = message
            if let local = pending[message.id] {
                if changes.messages.contains(message.id), message.senderID == owner { value = local; value.attachmentRemoteURL = message.attachmentRemoteURL ?? local.attachmentRemoteURL }
                if changes.reactions.contains(message.id), let owner {
                    var reactions = message.reactions ?? [:]
                    reactions[owner.uuidString] = local.reactions?[owner.uuidString]
                    value.reactions = reactions
                }
                if message.senderID == owner, message.attachmentFile == nil, local.attachmentFile != nil {
                    value.attachmentFile = local.attachmentFile; value.attachmentKind = local.attachmentKind
                    value.replyTo = local.replyTo; value.postID = local.postID
                }
            }
            return value
        }
        // Incoming messages must be cached before local reply/reaction actions.
        // Keep owned pending edits intact until the sync engine acknowledges them.
        let previous = store.isApplyingRemote; store.isApplyingRemote = true
        store.updateState { state in
            var cache = state.messages ?? []
            cache.removeAll { message in
                let peerMessage = (message.senderID == owner && message.recipientID == profileID) || (message.senderID == profileID && message.recipientID == owner)
                return peerMessage && (state.confirmedMessageIDs?.contains(message.id) == true) && !serverIDs.contains(message.id) && !changes.messages.contains(message.id) && (messages.count < 100 || message.createdAt >= oldest)
            }
            for message in merged {
                if let index = cache.firstIndex(where: { $0.id == message.id }) {
                    cache[index] = message
                } else { cache.append(message) }
            }
            state.messages = cache
        }
        store.isApplyingRemote = previous
        FeatureSyncEngine.acknowledgeChat(merged, store: store, preserving: changes)
        return store.messages(with: profileID)
    }
    func send(message: ChatMessage) async throws -> ChatMessage {
        try store.validateMessageRecipient(message.recipientID)
        let owner = store.active?.id
        let result = try await remote.send(message: message)
        guard owner == store.active?.id, result.senderID == owner else { throw CancellationError() }
        let previous = store.isApplyingRemote; store.isApplyingRemote = true
        let saved = store.updateState { state in
            if let index = state.messages?.firstIndex(where: { $0.id == result.id }) { state.messages?[index] = result }
            else { state.messages = (state.messages ?? []) + [result] }
        }
        store.isApplyingRemote = previous
        guard saved else { throw SocialError.unavailable }
        FeatureSyncEngine.acknowledgeChat([result], store: store)
        NotificationCenter.default.post(name: .kadrMessagesDidChange, object: store, userInfo: ["cacheOnly": true])
        try await store.flush()
        return result
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        try store.validateMessageRecipient(profileID)
        guard let owner = store.active?.id else { throw SocialError.accountRequired }
        return try await send(message: ChatMessage(id: id, senderID: owner, recipientID: profileID, text: text, createdAt: Date()))
    }
}

@MainActor
private final class SyncedSocialRepository: SocialRepository {
    private let store: LocalStore
    private let local: LocalSocialRepository
    private let engine: FeatureSyncEngine
    init(store: LocalStore, engine: FeatureSyncEngine) { self.store = store; local = LocalSocialRepository(store: store); self.engine = engine }
    func search(handle: String) async throws -> [Profile] { try await engine.synchronize(); return try await local.search(handle: handle) }
    func setFollowing(_ following: Bool, profileID: UUID) async throws { try await local.setFollowing(following, profileID: profileID); try await engine.synchronize() }
    func conversations() async throws -> [ConversationSummary] { try await engine.synchronize(); return try await local.conversations() }
    func messages(with profileID: UUID) async throws -> [ChatMessage] { try await engine.synchronize(); return try await local.messages(with: profileID) }
    func send(message: ChatMessage) async throws -> ChatMessage {
        try store.validateMessageRecipient(message.recipientID)
        let result = try await local.send(message: message)
        try await engine.synchronize(); return result
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        try store.validateMessageRecipient(profileID)
        let message = try await local.send(text: text, to: profileID, id: id)
        try await engine.synchronize(); return message
    }
}
