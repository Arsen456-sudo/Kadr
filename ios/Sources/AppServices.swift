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
    func conversations() async throws -> [ConversationSummary] { try await backend.conversations() }
    func messages(with profileID: UUID) async throws -> [ChatMessage] {
        if profileID == store.active?.id { return try await savedMessages.messages(ownerID: profileID) }
        return try await backend.messages(with: profileID)
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        if profileID == store.active?.id { return try await savedMessages.send(text: text, ownerID: profileID, id: id) }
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
        let messages = try await remote.messages(with: profileID)
        guard owner == store.active?.id else { throw CancellationError() }
        let hasPendingChanges = owner.map { store.state.cloudDirtyOwners?.contains($0) == true } ?? false
        let pending = Dictionary(store.messages(with: profileID).map { ($0.id, $0) }, uniquingKeysWith: { _, next in next })
        let merged = messages.map { message -> ChatMessage in
            var value = message
            if let local = pending[message.id] {
                if hasPendingChanges, message.senderID == owner { value = local; value.attachmentRemoteURL = message.attachmentRemoteURL ?? local.attachmentRemoteURL }
                value.reactions = local.reactions ?? message.reactions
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
            for message in merged {
                if let index = cache.firstIndex(where: { $0.id == message.id }) {
                    if message.senderID != owner || !hasPendingChanges { cache[index] = message }
                } else { cache.append(message) }
            }
            state.messages = cache
        }
        store.isApplyingRemote = previous
        return merged
    }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        let message = try await remote.send(text: text, to: profileID, id: id)
        store.updateState { state in
            if let index = state.messages?.firstIndex(where: { $0.id == message.id }) { state.messages?[index] = message }
            else { state.messages = (state.messages ?? []) + [message] }
        }
        NotificationCenter.default.post(name: .kadrMessagesDidChange, object: store)
        return message
    }
}

@MainActor
private final class SyncedSocialRepository: SocialRepository {
    private let local: LocalSocialRepository
    private let engine: FeatureSyncEngine
    init(store: LocalStore, engine: FeatureSyncEngine) { local = LocalSocialRepository(store: store); self.engine = engine }
    func search(handle: String) async throws -> [Profile] { try await engine.synchronize(); return try await local.search(handle: handle) }
    func setFollowing(_ following: Bool, profileID: UUID) async throws { try await local.setFollowing(following, profileID: profileID); try await engine.synchronize() }
    func conversations() async throws -> [ConversationSummary] { try await engine.synchronize(); return try await local.conversations() }
    func messages(with profileID: UUID) async throws -> [ChatMessage] { try await engine.synchronize(); return try await local.messages(with: profileID) }
    func send(text: String, to profileID: UUID, id: UUID) async throws -> ChatMessage {
        let message = try await local.send(text: text, to: profileID, id: id)
        try await engine.synchronize(); return message
    }
}
