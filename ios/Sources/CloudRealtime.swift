import Foundation

/// Supabase Realtime protocol v1; events invalidate the cache, never bypass RLS.
@MainActor final class CloudRealtime {
    private var loop: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var sequence = 1
    private var joinReference = ""
    var onChange: (() -> Void)?
    var onMessagesChanged: (() -> Void)?
    private var lastReceived = Date()
    func start() {
        guard loop == nil, let configuration = CloudConfiguration.current else { return }
        loop = Task { [weak self] in
            var delay: UInt64 = 1
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let bearer = try await CloudAuth.shared.accessToken()
                    try Task.checkCancellation()
                    var url = URLComponents(url: configuration.supabaseURL.appending(path: "realtime/v1/websocket"), resolvingAgainstBaseURL: false)!
                    url.scheme = "wss"; url.queryItems = [URLQueryItem(name: "apikey", value: configuration.publishableKey), URLQueryItem(name: "vsn", value: "1.0.0")]
                    let socket = URLSession.shared.webSocketTask(with: url.url!); self.socket = socket; self.lastReceived = Date(); socket.resume()
                    let tables = ["profiles", "posts", "messages", "message_reactions", "post_likes", "comments", "follows", "activities", "app_features", "sync_records"]
                    var payload: [String: Any] = ["config": ["private": false, "broadcast": ["ack": false, "self": false], "presence": ["enabled": false], "postgres_changes": tables.map { ["event": "*", "schema": "public", "table": $0] }]]
                    if !bearer.isEmpty { payload["access_token"] = bearer }
                    try await self.send(socket, topic: "realtime:kadr", event: "phx_join", payload: payload, join: true)
                    self.heartbeat = Task { [weak self, weak socket] in
                        var currentToken = bearer
                        var ticks = 0
                        while !Task.isCancelled {
                            do {
                                try await Task.sleep(for: .seconds(20))
                                guard let self, let socket else { return }
                                if Date().timeIntervalSince(self.lastReceived) > 65 { throw URLError(.networkConnectionLost) }
                                let next = try await CloudAuth.shared.accessToken()
                                if next != currentToken { try await self.send(socket, topic: "realtime:kadr", event: "access_token", payload: ["access_token": next], join: true); currentToken = next }
                                try await self.send(socket, topic: "phoenix", event: "heartbeat", payload: [:], join: false)
                                ticks += 1
                                if ticks % 15 == 0 { self.onChange?() }
                            } catch { socket?.cancel(with: .goingAway, reason: nil); return }
                        }
                    }
                    self.onChange?(); self.onMessagesChanged?()
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        self.lastReceived = Date()
                        let data: Data
                        switch message { case .string(let text): data = Data(text.utf8); case .data(let value): data = value; @unknown default: continue }
                        guard let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let event = value["event"] as? String else { continue }
                        if event == "postgres_changes" {
                            let payload = value["payload"] as? [String: Any]
                            let change = payload?["data"] as? [String: Any]
                            let table = (change?["table"] ?? payload?["table"]) as? String ?? ""
                            let record = (change?["record"] ?? payload?["record"]) as? [String: Any]
                            let chatRecord = table == "sync_records" && ["message", "messageReaction"].contains(record?["resource"] as? String ?? "")
                            if table == "app_features" { await AppFeatures.shared.refresh() }
                            else if ["messages", "message_reactions"].contains(table) || chatRecord { self.onMessagesChanged?() }
                            else { self.onChange?() }
                        }
                        if event == "phx_reply", value["topic"] as? String == "realtime:kadr", (value["payload"] as? [String: Any])?["status"] as? String == "ok" { delay = 1 }
                        if ["phx_error", "phx_close"].contains(event) { throw SocialError.unavailable }
                        if event == "phx_reply", let payload = value["payload"] as? [String: Any], payload["status"] as? String == "error" { throw SocialError.unavailable }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.heartbeat?.cancel(); self.socket?.cancel(with: .goingAway, reason: nil)
                    self.onChange?()
                    try? await Task.sleep(for: .milliseconds(Int(delay) * 1000 + Int.random(in: 0...250))); delay = min(delay * 2, 30)
                }
            }
        }
    }
    private func send(_ socket: URLSessionWebSocketTask, topic: String, event: String, payload: [String: Any], join: Bool) async throws {
        sequence += 1
        if event == "phx_join" { joinReference = String(sequence) }
        var message: [String: Any] = ["topic": topic, "event": event, "payload": payload, "ref": String(sequence)]
        if join { message["join_ref"] = joinReference }
        let data = try JSONSerialization.data(withJSONObject: message)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }
    func reconnect() { stop(); start() }
    func stop() { loop?.cancel(); heartbeat?.cancel(); socket?.cancel(with: .goingAway, reason: nil); loop = nil; heartbeat = nil; socket = nil }
    deinit { loop?.cancel(); heartbeat?.cancel(); socket?.cancel(with: .goingAway, reason: nil) }
}

extension Notification.Name { static let kadrCloudDidChange = Notification.Name("Kadr.cloudDidChange") }
