import Foundation

protocol KadrFailureProviding { var kadrFailure: KadrFailure { get } }

/// Stable diagnostics contain no server text, URLs, tokens, account IDs or message bodies.
struct KadrFailure: Error, LocalizedError, Sendable {
    let code: String
    let source: String
    var operation: String = "app.operation"
    var status: Int? = nil
    var requestID: String? = nil
    var retryable: Bool = false

    var errorDescription: String? { report }
    var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return [code, "Source: " + source, "Operation: " + operation,
                status.map { "HTTP: \($0)" }, requestID.map { "Request: " + $0 },
                "Retryable: " + (retryable ? "YES" : "NO"), "Kadr for iOS \(version) (\(build))"].compactMap { $0 }.joined(separator: "\n")
    }
    static func operation(_ url: URL?, method: String?) -> String {
        let root = url?.pathComponents.dropFirst().first ?? "app"
        switch root {
        case "conversations": return method == "POST" ? "chat.send" : "chat.fetch"
        case "sync": return method == "POST" ? "sync.push" : "sync.pull"
        case "assets": return "media.transfer"
        case "auth": return "auth.session"
        case "features": return "features.fetch"
        case "users", "profiles", "me": return "profile.request"
        default: return "app.request"
        }
    }
    static func http(_ status: Int, data: Data, requestID: String?, operation: String) -> KadrFailure {
        let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let known: Set<String> = ["KDR-2001", "KDR-2002", "KDR-3001", "KDR-3002", "KDR-4001", "KDR-4002", "KDR-6001", "KDR-6002", "KDR-6003", "KDR-7001", "KDR-8001"]
        let fallback = status == 401 ? "KDR-2001" : status == 403 ? "KDR-2002" : status == 409 ? "KDR-6001" : status == 429 ? "KDR-3002" : status >= 500 ? "KDR-3001" : status == 404 ? "KDR-6003" : "KDR-6002"
        let raw = value?["diagnosticCode"] as? String ?? ""
        let code = known.contains(raw) ? raw : fallback
        let id = requestID ?? value?["requestId"] as? String
        let safeID = id.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() }
        return KadrFailure(code: code, source: [401,403].contains(status) ? "AUTH" : "SERVER", operation: operation, status: status,
                           requestID: safeID, retryable: ["KDR-3001", "KDR-3002"].contains(code))
    }
    static func wrap(_ error: Error, operation: String = "app.operation") -> KadrFailure {
        if let failure = error as? KadrFailure { return failure }
        if error is DecodingError { return KadrFailure(code: "KDR-4001", source: "PROTOCOL", operation: operation) }
        let value = error as NSError
        if value.domain == NSURLErrorDomain {
            let timeout = value.code == NSURLErrorTimedOut
            let tls = [NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate].contains(value.code)
            return KadrFailure(code: tls ? "KDR-1003" : timeout ? "KDR-1002" : "KDR-1001", source: "NETWORK", operation: operation,
                               requestID: UUID().uuidString.lowercased(), retryable: !tls)
        }
        if value.domain == NSCocoaErrorDomain { return KadrFailure(code: "KDR-5001", source: "STORAGE", operation: operation) }
        if value.domain == "Kadr.API" { return http(value.code, data: Data(), requestID: nil, operation: operation) }
        if let provider = error as? KadrFailureProviding {
            var failure = provider.kadrFailure; failure.operation = operation; return failure
        }
        return KadrFailure(code: "KDR-9000", source: "CLIENT", operation: operation)
    }
}
