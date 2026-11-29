import Foundation

// The owner is the thread identity. Stable message UUIDs and the complete ChatMessage
// model are retained so a future authenticated server adapter can synchronize this store.
// This repository intentionally stays local until that adapter is explicitly configured.
@MainActor protocol SavedMessagesRepository {
    func messages(ownerID: UUID) async throws -> [ChatMessage]
    func send(text: String, ownerID: UUID, id: UUID) async throws -> ChatMessage
}
@MainActor final class LocalSavedMessagesRepository: SavedMessagesRepository {
    private let store: LocalStore
    init(store: LocalStore) { self.store = store }
    func messages(ownerID: UUID) async throws -> [ChatMessage] {
        guard store.active?.id == ownerID else { throw SocialError.accountRequired }
        return store.messages(with: ownerID)
    }
    func send(text: String, ownerID: UUID, id: UUID) async throws -> ChatMessage {
        guard store.active?.id == ownerID else { throw SocialError.accountRequired }
        let message = try store.sendMessage(text, to: ownerID, id: id)
        try await store.flush()
        guard store.active?.id == ownerID else { throw CancellationError() }
        return message
    }
}
