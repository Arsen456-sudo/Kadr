import Foundation

/// One pooled session and bounded retries. Only reads and immutable message IDs retry automatically.
enum CloudHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
    static func data(for request: URLRequest, session: URLSession? = nil) async throws -> (Data, URLResponse) {
        var request = request
        if request.value(forHTTPHeaderField: "X-Kadr-Request-ID") == nil { request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "X-Kadr-Request-ID") }
        let operation = KadrFailure.operation(request.url, method: request.httpMethod)
        let read = ["GET", "HEAD"].contains(request.httpMethod ?? "GET")
        let message = request.httpMethod == "POST" && request.url?.path.contains("/conversations/") == true && request.url?.path.hasSuffix("/messages") == true
        let attempts = read || message ? 3 : 1
        for attempt in 0..<attempts {
            do {
                let result = try await (session ?? Self.session).data(for: request)
                if let response = result.1 as? HTTPURLResponse, [429,502,503,504].contains(response.statusCode), attempt + 1 < attempts {
                    let failure = KadrFailure.http(response.statusCode, data: result.0, requestID: response.value(forHTTPHeaderField: "X-Kadr-Request-ID"), operation: operation)
                    if failure.retryable {
                        let suggested = Double(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
                        // Long rate limits belong to the caller's scheduler, not a blocked chat button.
                        if suggested <= 2 { try await Task.sleep(for: .milliseconds(Int(max(suggested * 1000, Double(200 * (1 << attempt))) + Double.random(in: 0...100)))); continue }
                    }
                }
                return result
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                var failure = KadrFailure.wrap(error, operation: operation)
                if failure.source == "NETWORK" { failure.requestID = request.value(forHTTPHeaderField: "X-Kadr-Request-ID") }
                let value = error as NSError
                let transient = value.domain == NSURLErrorDomain && [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost].contains(value.code)
                guard transient, attempt + 1 < attempts else { throw failure }
                try await Task.sleep(for: .milliseconds(200 * (1 << attempt) + Int.random(in: 0...100)))
            }
        }
        throw KadrFailure(code: "KDR-1001", source: "NETWORK", operation: operation, retryable: true)
    }
}
