import Foundation
import CryptoKit

struct ResourceRecord: Codable {
    var owner: UUID
    var resource: String
    var entityID: String
    var payload: Data
}
struct SyncPage: Codable {
    var records: [ResourceRecord]
    var cursor: Int
}
protocol FeatureSyncTransport {
    func push(_ records: [ResourceRecord]) async throws
    func pull(after cursor: Int) async throws -> SyncPage
    func upload(file: URL) async throws
    func download(name: String) async throws -> URL
}

// Opt-in transport. The app never contacts a server without an injected session.
// Original files are uploaded byte-for-byte; incoming files are cached locally,
// so AVFoundation does not need embedded credentials or private streaming APIs.
struct HTTPFeatureTransport: FeatureSyncTransport {
    let baseURL: URL
    let token: @Sendable () async throws -> String
    var session = URLSession.shared
    private func request(_ path: String, method: String = "GET") async throws -> URLRequest {
        guard baseURL.scheme == "https" else { throw SocialError.unavailable }
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60
        return request
    }
    private func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw SocialError.unavailable }
    }
    func push(_ records: [ResourceRecord]) async throws {
        var request = try await request("sync", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(records)
        let (_, response) = try await session.data(for: request); try validate(response)
    }
    func pull(after cursor: Int) async throws -> SyncPage {
        var request = try await request("sync")
        var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "after", value: String(cursor))]; request.url = components.url
        let (data, response) = try await session.data(for: request); try validate(response)
        return try JSONDecoder().decode(SyncPage.self, from: data)
    }
    func upload(file: URL) async throws {
        let head = try await request("assets/" + file.lastPathComponent, method: "HEAD")
        let (_, headResponse) = try await session.data(for: head)
        if let response = headResponse as? HTTPURLResponse, response.statusCode == 200,
           let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, response.expectedContentLength == Int64(size) { return }
        let request = try await request("assets/" + file.lastPathComponent, method: "PUT")
        let (_, response) = try await session.upload(for: request, fromFile: file); try validate(response)
    }
    func download(name: String) async throws -> URL {
        guard URL(fileURLWithPath: name).lastPathComponent == name, !name.contains("..") else { throw SocialError.unavailable }
        let (file, response) = try await session.download(for: request("assets/" + name)); try validate(response)
        let target = LocalStore.directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.moveItem(at: file, to: target) }
        return target
    }
}

struct CommentResource: Codable { var postID: String; var comment: Comment }
struct ReactionResource: Codable { var postID: String; var liked: Bool; var bookmarked: Bool }
struct FollowingResource: Codable { var ids: Set<UUID> }
struct MessageReactionResource: Codable { var messageID: UUID; var emoji: String }
struct CommentReactionResource: Codable { var postID: String; var commentID: UUID; var liked: Bool }
struct CommentPinResource: Codable { var postID: String; var commentID: UUID? }

@MainActor
final class FeatureSyncEngine {
    private let store: LocalStore
    private let transport: any FeatureSyncTransport
    private var activeSync: Task<Void, Error>?
    private var capturedRevision = 0
    private var lastCursor = 0
    private var lastFullPull: Date?
    private var cursorOwner: UUID?
    private var protectedResources = Set<String>()
    init(store: LocalStore, transport: any FeatureSyncTransport) { self.store = store; self.transport = transport }
    func synchronize() async throws {
        if let activeSync { try await activeSync.value; return }
        let task = Task { try await self.performSync() }
        activeSync = task
        defer { activeSync = nil }
        try await task.value
    }
    func cancel() { activeSync?.cancel() }
    private func performSync() async throws {
        guard let owner = store.active?.id else {
            if store.isCloudEnabled { capturedRevision = store.localRevision; try await pullRemote(owner: nil) }
            return
        }
        let normalized = Self.canonicalFingerprints(store.state.cloudFingerprints ?? [:])
        if normalized != (store.state.cloudFingerprints ?? [:]) {
            let previous = store.isApplyingRemote; store.isApplyingRemote = true
            store.updateState { $0.cloudFingerprints = normalized }; store.isApplyingRemote = previous
        }
        try await store.flush()
        let snapshot = store.state
        capturedRevision = store.localRevision
        let snapshotRecords = try await Task.detached(priority: .utility) { try Self.records(snapshot, owner: owner) }.value
        let syncMessages = AppFeatureSnapshot.inboxEnabled
        let hasDeferredMessages = !syncMessages && snapshotRecords.contains {
            ["message", "messageReaction"].contains($0.resource) && snapshot.cloudFingerprints?[Self.key($0)] != Self.fingerprint($0.payload)
        }
        let allRecords = snapshotRecords.filter { syncMessages || !["message", "messageReaction"].contains($0.resource) }
        if store.isCloudEnabled, snapshot.cloudDirtyOwners?.contains(owner) != true {
            try await pullRemote(owner: owner)
            if store.localRevision == capturedRevision {
                let refreshed = try Self.records(store.state, owner: owner)
                rememberAcknowledged(refreshed.filter { AppFeatureSnapshot.inboxEnabled || !["message", "messageReaction"].contains($0.resource) })
            }
            try await store.flush(); return
        }
        let records = store.isCloudEnabled ? allRecords.filter {
            if $0.resource == "draft", (try? JSONSerialization.jsonObject(with: $0.payload) as? [String: Any])?["deleted"] as? Bool != true { return false }
            return snapshot.cloudFingerprints?[Self.key($0)] != Self.fingerprint($0.payload)
        } : allRecords
        let pendingPosts = Set(snapshot.clips.filter { $0.authorID == owner && $0.isDraft != true && snapshot.cloudPublishedPosts?.contains($0.id) != true }.map(\.id))
        func waitsForMedia(_ record: ResourceRecord) -> Bool {
            if !Self.mediaFiles(in: [record]).isEmpty { return true }
            if let value = try? JSONSerialization.jsonObject(with: record.payload) as? [String: Any], let postID = value["postID"] as? String { return pendingPosts.contains(postID) }
            return false
        }
        let immediate = store.isCloudEnabled ? records.filter { !waitsForMedia($0) } : []
        let mediaRecords = store.isCloudEnabled ? records.filter(waitsForMedia) : records
        protectedResources = Set(mediaRecords.map(Self.key)); defer { protectedResources.removeAll() }
        try await pushBatches(immediate)
        if store.isCloudEnabled { rememberAcknowledged(immediate) }
        var files = Set<String>()
        for clip in snapshot.clips where clip.authorID == owner {
            for media in clip.media ?? [] { files.insert(media.file) }
        }
        for profile in snapshot.profiles where profile.id == owner {
            if let file = profile.bannerFile { files.insert(file) }
            if let file = profile.portraitFile { files.insert(file) }
            if let file = profile.avatarVideoFile { files.insert(file) }
        }
        for message in snapshot.messages ?? [] where message.senderID == owner {
            if let file = message.attachmentFile { files.insert(file) }
        }
        if store.isCloudEnabled { files = Self.mediaFiles(in: records) }
        do {
            for file in files {
                guard URL(fileURLWithPath: file).lastPathComponent == file, !file.contains("..") else { throw SocialError.unavailable }
                try await transport.upload(file: LocalStore.directory.appendingPathComponent(file))
            }
            try await pushBatches(mediaRecords)
        } catch {
            if store.isCloudEnabled { try? await pullRemote(owner: owner) }
            throw error
        }
        protectedResources.removeAll()
        guard store.active?.id == owner else { return }
        if store.isCloudEnabled { rememberAcknowledged(records) }
        try await pullRemote(owner: owner)
        let acknowledgedMutationIDs = Set((snapshot.studio?.outbox ?? []).filter { $0.owner == owner }.map(\.id))
        store.isApplyingRemote = true
        store.updateState { state in
            state.studio?.outbox.removeAll { $0.owner == owner && acknowledgedMutationIDs.contains($0.id) && (AppFeatureSnapshot.inboxEnabled || !["message", "messageReaction"].contains($0.resource)) }
            if self.store.localRevision == self.capturedRevision && !hasDeferredMessages && !(state.studio?.outbox.contains { $0.owner == owner } ?? false) { state.cloudDirtyOwners?.remove(owner) }
        }
        store.isApplyingRemote = false
        try await store.flush()
    }
    private func pushBatches(_ records: [ResourceRecord]) async throws {
        var batch: [ResourceRecord] = []; var bytes = 2
        for record in records {
            guard AppFeatureSnapshot.inboxEnabled || !["message", "messageReaction"].contains(record.resource) else { throw CancellationError() }
            let estimate = record.payload.count * 14 / 10 + record.entityID.utf8.count + 256
            if store.isCloudEnabled && estimate > 7000000 { throw CloudFailure.message(L("Дані цієї зміни надто великі для синхронізації.")) }
            if !batch.isEmpty && (batch.count == 50 || (store.isCloudEnabled && bytes + estimate > 6000000)) {
                try await transport.push(batch); batch.removeAll(keepingCapacity: true); bytes = 2
            }
            batch.append(record); bytes += estimate
        }
        if !batch.isEmpty { try await transport.push(batch) }
    }
    private func rememberAcknowledged(_ records: [ResourceRecord]) {
        let old = store.isApplyingRemote; store.isApplyingRemote = true; defer { store.isApplyingRemote = old }
        store.updateState { state in
            var values = state.cloudFingerprints ?? [:]
            for record in records { values[Self.key(record)] = Self.fingerprint(record.payload) }
            state.cloudFingerprints = values
        }
    }
    nonisolated static func resourceKey(owner: UUID, resource: String, entityID: String) -> String {
        let textIdentity = ["post", "privatePost", "draft", "reaction", "commentPin"].contains(resource)
        let entity = textIdentity ? entityID : (UUID(uuidString: entityID)?.uuidString.lowercased() ?? entityID)
        return owner.uuidString.lowercased() + ":" + resource + ":" + entity
    }
    nonisolated private static func key(_ record: ResourceRecord) -> String { resourceKey(owner: record.owner, resource: record.resource, entityID: record.entityID) }
    nonisolated private static func canonicalFingerprints(_ values: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, let owner = UUID(uuidString: parts[0]) else { result[key] = value; continue }
            let normalized = resourceKey(owner: owner, resource: parts[1], entityID: parts[2])
            if result[normalized] == nil || normalized == key { result[normalized] = value }
        }
        return result
    }
    struct ChatChanges {
        var messages = Set<UUID>(); var reactions = Set<UUID>(); var deleted = Set<UUID>()
    }
    static func chatChanges(store: LocalStore, peer: UUID) -> ChatChanges {
        guard let owner = store.active?.id else { return ChatChanges() }
        let state = store.state, encoder = JSONEncoder()
        let known = canonicalFingerprints(state.cloudFingerprints ?? [:])
        var changes = ChatChanges()
        for message in store.messages(with: peer) {
            if message.senderID == owner {
                var value = message; value.reactions = nil; value.attachmentRemoteURL = nil
                if let data = try? encoder.encode(value) {
                    let baseline = known[resourceKey(owner: owner, resource: "message", entityID: message.id.uuidString)]
                    if let baseline, baseline != fingerprint(data) { changes.messages.insert(message.id) }
                }
            }
            let value = MessageReactionResource(messageID: message.id, emoji: message.reactions?[owner.uuidString] ?? "")
            if let data = try? encoder.encode(value), let baseline = known[resourceKey(owner: owner, resource: "messageReaction", entityID: message.id.uuidString)], baseline != fingerprint(data) { changes.reactions.insert(message.id) }
        }
        for mutation in state.studio?.outbox ?? [] where mutation.owner == owner {
            guard let id = UUID(uuidString: mutation.entityID) else { continue }
            if mutation.resource == "message" {
                changes.messages.insert(id)
                if let value = (try? JSONSerialization.jsonObject(with: mutation.payload)) as? [String: Any], value["deleted"] as? Bool == true { changes.deleted.insert(id) }
            }
            if mutation.resource == "messageReaction" { changes.reactions.insert(id) }
        }
        return changes
    }
    static func acknowledgeChat(_ messages: [ChatMessage], store: LocalStore, preserving pending: ChatChanges = ChatChanges()) {
        guard let owner = store.active?.id else { return }
        var records: [ResourceRecord] = []; let encoder = JSONEncoder()
        for message in messages {
            if message.senderID == owner && !pending.messages.contains(message.id) {
                var value = message; value.reactions = nil; value.attachmentRemoteURL = nil
                if let data = try? encoder.encode(value) { records.append(ResourceRecord(owner: owner, resource: "message", entityID: message.id.uuidString, payload: data)) }
            }
            if !pending.reactions.contains(message.id), let data = try? encoder.encode(MessageReactionResource(messageID: message.id, emoji: message.reactions?[owner.uuidString] ?? "")) { records.append(ResourceRecord(owner: owner, resource: "messageReaction", entityID: message.id.uuidString, payload: data)) }
        }
        let previous = store.isApplyingRemote; store.isApplyingRemote = true
        store.updateState { state in
            var values = canonicalFingerprints(state.cloudFingerprints ?? [:])
            for record in records { values[key(record)] = fingerprint(record.payload) }
            state.cloudFingerprints = values
            state.confirmedMessageIDs = (state.confirmedMessageIDs ?? []).union(messages.map(\.id))
        }
        store.isApplyingRemote = previous
    }
    nonisolated private static func fingerprint(_ data: Data) -> String {
        let sets: Set<String> = ["ids", "blocked", "hiddenPosts", "hiddenAuthors", "preferredTags", "pinnedChats", "interests"]
        let ids: Set<String> = ["id", "authorID", "senderID", "recipientID", "parentID", "avatarRevision"]
        func normalize(_ value: Any, key: String = "") -> Any {
            if let dictionary = value as? [String: Any] {
                var result: [String: Any] = [:]
                for (name, item) in dictionary { result[name] = normalize(item, key: name) }
                return result
            }
            if let array = value as? [Any] { let items = array.map { normalize($0, key: key) }; return sets.contains(key) ? items.sorted { String(describing: $0) < String(describing: $1) } : items }
            if let text = value as? String, ids.contains(key), let id = UUID(uuidString: text) { return id.uuidString.lowercased() }
            return value
        }
        let canonical = (try? JSONSerialization.jsonObject(with: data)).flatMap { try? JSONSerialization.data(withJSONObject: normalize($0), options: [.sortedKeys]) } ?? data
        return SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined()
    }
    nonisolated private static func mediaFiles(in records: [ResourceRecord]) -> Set<String> {
        var files = Set<String>()
        for record in records {
            guard let value = try? JSONSerialization.jsonObject(with: record.payload) as? [String: Any] else { continue }
            for key in ["bannerFile", "portraitFile", "avatarVideoFile", "attachmentFile"] { if let file = value[key] as? String { files.insert(file) } }
            if ["post", "draft"].contains(record.resource) {
                for item in value["media"] as? [[String: Any]] ?? [] { if let file = item["file"] as? String { files.insert(file) } }
                if let extras = value["extras"] as? [String: Any], let file = extras["coverFile"] as? String { files.insert(file) }
            }
        }
        return files
    }
    private func pullRemote(owner: UUID?) async throws {
        if owner != cursorOwner { lastCursor = 0; lastFullPull = nil; cursorOwner = owner }
        if store.isCloudEnabled, lastFullPull.map({ Date().timeIntervalSince($0) >= 300 }) ?? true { lastCursor = 0 }
        var cursor = store.isCloudEnabled ? lastCursor : 0
        let fullPull = cursor == 0
        while true {
            let page = try await transport.pull(after: cursor)
            guard store.active?.id == owner else { return }
            for record in page.records {
                if ["post", "privatePost", "draft"].contains(record.resource), let clip = try? JSONDecoder().decode(Clip.self, from: record.payload) {
                    for media in clip.media ?? [] where media.remoteURL == nil && !FileManager.default.fileExists(atPath: media.url.path) { _ = try await transport.download(name: media.file) }
                }
                if record.resource == "profile", let profile = try? JSONDecoder().decode(Profile.self, from: record.payload), let file = profile.bannerFile,
                   profile.bannerRemoteURL == nil, !FileManager.default.fileExists(atPath: LocalStore.directory.appendingPathComponent(file).path) { _ = try await transport.download(name: file) }
                if record.resource == "message", let message = try? JSONDecoder().decode(ChatMessage.self, from: record.payload), let file = message.attachmentFile,
                   message.attachmentRemoteURL == nil, !FileManager.default.fileExists(atPath: LocalStore.directory.appendingPathComponent(file).path) { _ = try await transport.download(name: file) }
                if record.resource == "profile", let profile = try? JSONDecoder().decode(Profile.self, from: record.payload), let file = profile.portraitFile,
                   profile.portraitRemoteURL == nil, !FileManager.default.fileExists(atPath: LocalStore.directory.appendingPathComponent(file).path) { _ = try await transport.download(name: file) }
                if record.resource == "profile", let profile = try? JSONDecoder().decode(Profile.self, from: record.payload), let file = profile.avatarVideoFile,
                   profile.avatarVideoRemoteURL == nil, !FileManager.default.fileExists(atPath: LocalStore.directory.appendingPathComponent(file).path) { _ = try await transport.download(name: file) }
                apply(record, owner: owner)
            }
            if page.cursor <= cursor { break }
            cursor = page.cursor
        }
        if store.isCloudEnabled { lastCursor = cursor; if fullPull { lastFullPull = Date() } }
    }
    nonisolated private static func records(_ state: LocalStore.State, owner: UUID) throws -> [ResourceRecord] {
        let encoder = JSONEncoder()
        var result: [ResourceRecord] = []
        func add<T: Encodable>(_ resource: String, id: String, value: T) throws { result.append(ResourceRecord(owner: owner, resource: resource, entityID: id, payload: try encoder.encode(value))) }
        if var profile = state.profiles.first(where: { $0.id == owner }) {
            profile.bannerRemoteURL = nil; profile.portraitRemoteURL = nil; profile.avatarVideoRemoteURL = nil; profile.avatarRemoteURL = nil
            try add("profile", id: owner.uuidString, value: profile)
        }
        for clip in state.clips where clip.authorID == owner {
            var content = clip
            content.media = clip.media?.map { var media = $0; media.remoteURL = nil; return media }
            try add(clip.isDraft == true ? "draft" : "post", id: clip.id, value: content)
            if clip.isDraft != true { result.append(ResourceRecord(owner: owner, resource: "draft", entityID: clip.id, payload: Data("{\"deleted\":true}".utf8))) }
        }
        for (postID, comments) in state.comments {
            for comment in comments {
                if comment.authorID == owner {
                    var content = comment; content.likes = nil; content.pinned = nil
                    try add("comment", id: comment.id.uuidString, value: CommentResource(postID: postID, comment: content))
                }
                try add("commentReaction", id: comment.id.uuidString, value: CommentReactionResource(postID: postID, commentID: comment.id, liked: comment.likes?.contains(owner) == true))
            }
            if state.clips.contains(where: { $0.id == postID && $0.authorID == owner }) {
                try add("commentPin", id: postID, value: CommentPinResource(postID: postID, commentID: comments.first(where: { $0.pinned == true })?.id))
            }
        }
        let postIDs = Set(state.likes.keys).union(state.bookmarks.keys)
        for id in postIDs { try add("reaction", id: id, value: ReactionResource(postID: id, liked: state.likes[id]?.contains(owner) == true, bookmarked: state.bookmarks[id]?.contains(owner) == true)) }
        try add("following", id: owner.uuidString, value: FollowingResource(ids: state.following[owner] ?? []))
        for message in state.messages ?? [] where (message.senderID == owner || message.recipientID == owner) {
            if message.senderID == owner { var value = message; value.reactions = nil; value.attachmentRemoteURL = nil; try add("message", id: message.id.uuidString, value: value) }
            try add("messageReaction", id: message.id.uuidString, value: MessageReactionResource(messageID: message.id, emoji: message.reactions?[owner.uuidString] ?? ""))
        }
        if let account = state.studio?.accounts[owner.uuidString] {
            try add("preferences", id: owner.uuidString, value: account)
            try add("appearance", id: owner.uuidString, value: account.appearance)
        }
        for mutation in state.studio?.outbox ?? [] where mutation.owner == owner && mutation.resource != "preferences" {
            result.append(ResourceRecord(owner: owner, resource: mutation.resource, entityID: mutation.entityID, payload: mutation.payload))
        }
        var latest: [String: ResourceRecord] = [:]
        for record in result { latest[key(record)] = record }
        let priority = ["profile":0, "appearance":1, "preferences":1, "following":2, "post":3, "draft":3, "comment":4, "message":5]
        return latest.values.sorted {
            let left = priority[$0.resource] ?? 6, right = priority[$1.resource] ?? 6
            return left == right ? key($0) < key($1) : left < right
        }
    }
    private func apply(_ record: ResourceRecord, owner: UUID?) {
        guard !store.isRestoringBackup else { return }
        if record.owner == owner, store.localRevision != capturedRevision { return }
        if record.owner == owner {
            let kind = record.resource == "privatePost" ? "post" : record.resource
            let key = Self.resourceKey(owner: record.owner, resource: kind, entityID: record.entityID)
            if protectedResources.contains(key) { return }
        }
        store.isApplyingRemote = true; defer { store.isApplyingRemote = false }
        let decoder = JSONDecoder()
        if let object = try? JSONSerialization.jsonObject(with: record.payload) as? [String: Any], object["deleted"] as? Bool == true {
            store.updateState { state in
                switch record.resource {
                case "post", "privatePost", "draft":
                    state.clips.removeAll { $0.id == record.entityID && $0.authorID == record.owner && ($0.isDraft == true) == (record.resource == "draft") }
                    state.cloudPublishedPosts?.remove(record.entityID)
                case "message": state.messages?.removeAll { $0.id.uuidString.lowercased() == record.entityID.lowercased() && $0.senderID == record.owner }
                case "comment": for id in Array(state.comments.keys) { state.comments[id]?.removeAll { $0.id.uuidString.lowercased() == record.entityID.lowercased() && $0.authorID == record.owner } }
                case "activity": state.activity?.removeAll { $0.id.uuidString.lowercased() == record.entityID.lowercased() && $0.recipientID == owner }
                default: break
                }
            }; return
        }
        store.updateState { state in
            switch record.resource {
            case "profile":
                if let value = try? decoder.decode(Profile.self, from: record.payload), value.id == record.owner {
                    if let index = state.profiles.firstIndex(where: { $0.id == value.id }) { state.profiles[index] = value } else { state.profiles.append(value) }
                    if self.store.isCloudEnabled { var ids = state.cloudProfileIDs ?? []; ids.insert(value.id); state.cloudProfileIDs = ids }
                }
            case "activity":
                if let owner, record.owner == owner, let value = try? decoder.decode(ActivityEntry.self, from: record.payload), value.recipientID == owner {
                    if let index = state.activity?.firstIndex(where: { $0.id == value.id }) { state.activity?[index] = value }
                    else { state.activity = (state.activity ?? []) + [value] }
                }
            case "post", "privatePost", "draft":
                if let value = try? decoder.decode(Clip.self, from: record.payload), value.authorID == record.owner {
                    if let index = state.clips.firstIndex(where: { $0.id == value.id }) { state.clips[index] = value } else { state.clips.append(value) }
                    if self.store.isCloudEnabled, value.isDraft != true { var ids = state.cloudPublishedPosts ?? []; ids.insert(value.id); state.cloudPublishedPosts = ids }
                }
            case "comment":
                if var value = try? decoder.decode(CommentResource.self, from: record.payload), value.comment.authorID == record.owner {
                    if let index = state.comments[value.postID]?.firstIndex(where: { $0.id == value.comment.id }) {
                        value.comment.likes = state.comments[value.postID]?[index].likes; value.comment.pinned = state.comments[value.postID]?[index].pinned
                        state.comments[value.postID]?[index] = value.comment
                    }
                    else { state.comments[value.postID, default: []].append(value.comment) }
                }
            case "message":
                if var value = try? decoder.decode(ChatMessage.self, from: record.payload), value.senderID == owner || value.recipientID == owner {
                    if let index = state.messages?.firstIndex(where: { $0.id == value.id }) { value.reactions = state.messages?[index].reactions; state.messages?[index] = value } else { state.messages = (state.messages ?? []) + [value] }
                }
            case "messageReaction":
                if let value = try? decoder.decode(MessageReactionResource.self, from: record.payload), let index = state.messages?.firstIndex(where: { $0.id == value.messageID }) {
                    var reactions = state.messages?[index].reactions ?? [:]
                    reactions[record.owner.uuidString] = value.emoji.isEmpty ? nil : value.emoji; state.messages?[index].reactions = reactions
                }
            case "commentReaction":
                if let value = try? decoder.decode(CommentReactionResource.self, from: record.payload), let index = state.comments[value.postID]?.firstIndex(where: { $0.id == value.commentID }) {
                    var likes = state.comments[value.postID]?[index].likes ?? []
                    if value.liked { likes.insert(record.owner) } else { likes.remove(record.owner) }
                    state.comments[value.postID]?[index].likes = likes
                }
            case "commentPin":
                if let value = try? decoder.decode(CommentPinResource.self, from: record.payload), let comments = state.comments[value.postID] {
                    for index in comments.indices { state.comments[value.postID]?[index].pinned = comments[index].id == value.commentID }
                }
            case "following": if let value = try? decoder.decode(FollowingResource.self, from: record.payload) { state.following[record.owner] = value.ids }
            case "reaction":
                if let value = try? decoder.decode(ReactionResource.self, from: record.payload) {
                    if value.liked { state.likes[value.postID, default: []].insert(record.owner) } else { state.likes[value.postID]?.remove(record.owner) }
                    if !self.store.isCloudEnabled, let owner, record.owner == owner { if value.bookmarked { state.bookmarks[value.postID, default: []].insert(owner) } else { state.bookmarks[value.postID]?.remove(owner) } }
                }
            case "bookmark":
                if let owner, record.owner == owner, let value = try? JSONSerialization.jsonObject(with: record.payload) as? [String: Any], let postID = value["postID"] as? String {
                    if value["bookmarked"] as? Bool == true { state.bookmarks[postID, default: []].insert(owner) } else { state.bookmarks[postID]?.remove(owner) }
                }
            case "appearance":
                if let value = try? decoder.decode(CreatorAppearance.self, from: record.payload) {
                    var studio = state.studio ?? StudioState(); var account = studio.accounts[record.owner.uuidString] ?? AccountStudio()
                    account.appearance = value; studio.accounts[record.owner.uuidString] = account; state.studio = studio
                }
            case "preferences":
                if let owner, record.owner == owner, let value = try? decoder.decode(AccountStudio.self, from: record.payload) {
                    var studio = state.studio ?? StudioState()
                    studio.accounts[owner.uuidString] = value; state.studio = studio
                }
            default: break
            }
        }
    }
}
