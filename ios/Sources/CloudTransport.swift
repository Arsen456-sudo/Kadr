import Foundation
import UniformTypeIdentifiers

struct CloudTransport: FeatureSyncTransport, Sendable {
    let baseURL: URL
    let token: @Sendable () async throws -> String
    func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.setValue("ios", forHTTPHeaderField: "X-Kadr-Platform")
        request.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0", forHTTPHeaderField: "X-Kadr-Version")
        request.httpMethod = method; request.httpBody = body; request.timeoutInterval = path.hasPrefix("assets/") ? 90 : 20
        let bearer = try await token()
        if !bearer.isEmpty { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }
    func validate(_ data: Data, _ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw SocialError.unavailable }
        guard (200..<300).contains(response.statusCode) else {
            throw KadrFailure.http(response.statusCode, data: data, requestID: response.value(forHTTPHeaderField: "X-Kadr-Request-ID"), operation: "cloud.request")
        }
    }
    func data(_ path: String, method: String = "GET", object: [String: Any]? = nil) async throws -> Data {
        let body = try object.map { try JSONSerialization.data(withJSONObject: $0) }
        let (data, response) = try await CloudHTTP.data(for: request(path, method: method, body: body))
        try validate(data, response); return data
    }
    func push(_ records: [ResourceRecord]) async throws {
        let body = try JSONEncoder().encode(records)
        let (data, response) = try await CloudHTTP.data(for: request("sync", method: "POST", body: body))
        try validate(data, response)
    }
    func pull(after cursor: Int) async throws -> SyncPage {
        var request = try await request("sync")
        var url = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "after", value: String(cursor))]; request.url = url.url
        let (data, response) = try await CloudHTTP.data(for: request)
        try validate(data, response); return try JSONDecoder().decode(SyncPage.self, from: data)
    }
    func upload(file: URL) async throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes > 0 else { throw CloudFailure.message(L("Файл порожній.")) }
        let type = UTType(filenameExtension: file.pathExtension)
        let isMedia = type.map { $0.conforms(to: .image) || $0.conforms(to: .audio) || $0.conforms(to: .movie) } ?? false
        let mime = isMedia ? (type?.preferredMIMEType ?? "application/octet-stream") : "application/octet-stream"
        let start = try await data("assets/\(file.lastPathComponent)/uploads", method: "POST", object: ["bytes": bytes, "contentType": mime])
        guard let state = try JSONSerialization.jsonObject(with: start) as? [String: Any] else { throw SocialError.unavailable }
        if state["ready"] as? Bool == true { return }
        let chunkBytes = state["chunkBytes"] as? Int ?? 8388608
        guard chunkBytes > 0, chunkBytes <= 10485760 else { throw SocialError.unavailable }
        let complete = Set((state["parts"] as? [[String: Any]] ?? []).compactMap { $0["partNumber"] as? Int })
        let count = (bytes + chunkBytes - 1) / chunkBytes
        for part in 1...count where !complete.contains(part) {
            try Task.checkCancellation()
            let offset = (part - 1) * chunkBytes; let length = min(chunkBytes, bytes - offset)
            let temporary = try await Task.detached(priority: .utility) {
                let input = try FileHandle(forReadingFrom: file); defer { try? input.close() }
                try input.seek(toOffset: UInt64(offset))
                guard let bytes = try input.read(upToCount: length), bytes.count == length else { throw CloudFailure.message(L("Файл змінився під час завантаження.")) }
                let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try bytes.write(to: output, options: .atomic); return output
            }.value
            defer { try? FileManager.default.removeItem(at: temporary) }
            var request = try await request("assets/\(file.lastPathComponent)/uploads/parts/\(part)", method: "PUT")
            request.setValue(String(length), forHTTPHeaderField: "Content-Length")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let (result, response) = try await URLSession.shared.upload(for: request, fromFile: temporary)
            try validate(result, response)
        }
        _ = try await data("assets/\(file.lastPathComponent)/uploads/complete", method: "POST", object: [:])
    }
    func download(name: String) async throws -> URL {
        guard name == URL(fileURLWithPath: name).lastPathComponent, !name.contains("..") else { throw SocialError.unavailable }
        let target = LocalStore.directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let (temporary, response) = try await URLSession.shared.download(for: request("assets/\(name)"))
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw SocialError.unavailable }
        try FileManager.default.createDirectory(at: LocalStore.directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.moveItem(at: temporary, to: target) }
        return target
    }
}
