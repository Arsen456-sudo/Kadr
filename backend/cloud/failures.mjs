// Stable diagnostics, shared by both native clients. Never put user payloads in reports.
export function diagnosticCode(status, reason) {
  if (reason === 'update_required') return 'KDR-8001';
  if (reason === 'inbox_disabled') return 'KDR-7001';
  if (status === 401) return 'KDR-2001';
  if (status === 403) return 'KDR-2002';
  if (status === 409) return 'KDR-6001';
  if (status === 429) return 'KDR-3002';
  if (status >= 500) return 'KDR-3001';
  if (status === 404) return 'KDR-6003';
  return 'KDR-6002';
}
export function errorResponse(error, requestId) {
  const status = error.status ?? 503;
  const code = diagnosticCode(status, error.code);
  const retryable = ['KDR-3001', 'KDR-3002'].includes(code);
  const source = status === 401 || status === 403 ? 'AUTH' : 'SERVER';
  return new Response(JSON.stringify({
    // Keep the old field for installed clients; new clients display the typed report.
    error: error.status ? error.message : 'Сервер тимчасово недоступний. Спробуй ще раз.',
    code: error.code, diagnosticCode: code, source, requestId, retryable, protocolVersion: 2
  }), { status, headers: {
    'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff', 'X-Kadr-Request-ID': requestId,
    ...(retryable ? { 'Retry-After': status === 429 ? '2' : '1' } : {})
  } });
}
