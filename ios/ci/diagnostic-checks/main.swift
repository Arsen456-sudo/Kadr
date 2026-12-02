import Foundation

let privateBody = Data(#"{"error":"private-message-and-token","requestId":"invalid-secret","diagnosticCode":"KDR-7001"}"#.utf8)
let disabled = KadrFailure.http(403, data: privateBody, requestID: nil, operation: "chat.send")
precondition(disabled.code == "KDR-7001" && !disabled.retryable && disabled.requestID == nil)
precondition(!disabled.report.contains("private-message") && !disabled.report.contains("invalid-secret"))
precondition(KadrFailure.wrap(URLError(.timedOut)).code == "KDR-1002")
precondition(KadrFailure.wrap(URLError(.timedOut)).retryable)
precondition(!KadrFailure.http(401, data: Data(), requestID: nil, operation: "auth.session").retryable)
precondition(KadrFailure.http(503, data: Data(), requestID: nil, operation: "chat.send").retryable)
print("Diagnostic classification and privacy checks passed")
