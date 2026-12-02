# Diagnostics and chat delivery

Clients show a stable diagnostic code with source, operation, HTTP status, validated request UUID and application version. Reports omit raw exceptions, message bodies, credentials and URLs. Existing API error fields remain available to older clients.

| Code | Meaning |
| --- | --- |
| KDR-1001 / 1002 / 1003 | Network / timeout / TLS |
| KDR-2001 / 2002 | Authentication / permission |
| KDR-3001 / 3002 | Server temporarily unavailable / rate limit |
| KDR-4001 | Invalid response format |
| KDR-5001 | Local storage |
| KDR-6001 / 6002 / 6003 | Conflict / invalid input / missing resource |
| KDR-7001 | Inbox disabled for this platform |
| KDR-9000 | Unclassified client failure |

POST message delivery uses authenticated, security-invoker `send_chat_message` and the existing RLS checks. A transaction lock on the message UUID makes identical retries return the original row and timestamp; changing immutable content under the same UUID fails. This reduces the send path from three database calls to one RPC. It does not establish a measured end-to-end latency guarantee.

Clients retry reads and immutable-ID message creation at most three times for selected transient failures. OTP requests and arbitrary writes are never automatically repeated. Background synchronization uses bounded exponential backoff; foreground connectivity recovery restarts synchronization and Realtime. Heartbeat monitoring detects stale connections. Message events refresh chats directly rather than waiting for a whole-account sync. Fifteen-second foreground polling remains a fallback.

Server acknowledgements update the local cache immediately. Remote history merges preserve pending edits and reactions, reconcile confirmed deletions within the returned history window, and retain older cached history. iOS outbox acknowledgement removes only the exact mutation IDs sent. Post identifiers remain opaque and case-sensitive; UUID identities are normalized separately.

Validation: worker contract tests, transactional SQL regression checks (rolled back), Android diagnostic/identifier unit checks and compilation, plus iOS Foundation diagnostic checks and device compilation in Actions. Real-device latency, interrupted attachment transfers and prolonged offline operation still require practical validation. Unsent drafts are retained; this change does not introduce an offline queue for new messages.
