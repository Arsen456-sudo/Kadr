# Kadr cloud deployment

## Live resources

- Supabase **Kadr**, organization **Mova Works**, Free, Frankfurt: `hbjoppiriajyzvogcskk`.
- Supabase URL: `https://hbjoppiriajyzvogcskk.supabase.co`.
- Seven migrations applied; all 14 public tables have RLS. Security advisor reports no findings.
- Worker: `https://kadr-api.kadr-cloud.workers.dev`, account `4ceb6c71b56431de269cd53510082f39`.
- ASSET_SIGNING_SECRET is in Cloudflare secret storage. No service-role key is used. Bundled Supabase keys are publishable keys.
- Owner activated R2 on 2026-11-29. Private Standard bucket `kadr-originals-hbjoppir` was created in WEUR and bound as MEDIA in the deployed Worker. Live health reports storage configured.

## Implemented

Unique lowercase nicknames (3–30 ASCII letters/digits/dot/underscore); case changes cannot bypass uniqueness. Verified Auth JWTs with caller-scoped PostgREST and RLS. Profiles, posts, follows, public likes, private saves, comments, recipient activities, participant-only messages and preferences. Revision sync, privacy tombstones, retries and changed-record fingerprints.

Native iOS Keychain sessions, refresh, email code/verification link, Google PKCE and Apple ID-token support. Provider buttons follow server configuration; Apple also requires the entitlement flag. Remote media playback, lazy attachments, foreground Realtime invalidation and connection status in Studio/Settings are implemented. Prototype profiles are never silently assigned to authenticated identities. Shared-cache backup/restore is unavailable in cloud mode.

Original media uses resumable 8 MiB parts, Range downloads and signed URLs. No transcoding is performed. Private capabilities expire after 15 minutes, public ones after 24 hours; public reads recheck current visibility.

## Owner configuration still required

1. R2 activation and binding are complete. Keep the bucket private and use the canonical wrangler.jsonc for subsequent deployments.
2. In Supabase Auth allow `kadr://auth/callback`; configure numeric OTP email templates and production SMTP. The app also accepts an original Supabase verification link. Default mail delivery is restricted.
3. Configure Google OAuth using the owner's developer project. Configure Apple and the iOS entitlement when developer credentials are available. Both providers are currently disabled; credentials are never committed.

Deploy using the canonical wrangler.jsonc. The ignored bootstrap config without R2 was used only before activation and must not be used for future deployments.

## Verification and limits

Worker syntax/build checks passed. Live health reports database and storage configured. A small temporary object was uploaded to R2, downloaded and compared by SHA-256, then removed. Rolled-back database checks verified nickname collisions, private bookmarks, follow-gated messages and post privacy revocation; no test accounts/messages remain. Security advisor reports no findings. These checks do not validate iPhone login, the authenticated multipart API flow or production delivery.

Realtime is foreground-only; APNs is not configured. Original media bytes are preserved, but network/device playback performance is not guaranteed. The old development server is separate; unrelated Android edits are excluded.


## Server messaging (0.7.8)

Saved Messages now uses the participant-only `messages` table with sender and recipient equal to the authenticated owner. Local-mode profiles keep their local adapter. The client uploads the complete attachment before creating the message. Stable UUID retries return the acknowledged record without changing its server timestamp. Edits, deletions, reactions, private drafts and pinned chats use account-scoped sync. Unknown document formats upload as `application/octet-stream` and download with `Content-Disposition: attachment`.

`npm test` verifies complete sends, retry identity, self messages, reaction refresh and anonymous denial. `supabase/tests/server_messages.sql` checks sender/recipient visibility, private Saved Messages, outsider denial, follow gating, editing and deletion with rolled-back fixtures. Run this SQL only with an administrative test connection; it ends with ROLLBACK and must not be changed to COMMIT. The hosted check completed successfully and left zero test users or messages.

The security advisor has no new database policy findings. Its existing Auth warning concerns leaked-password protection, which is separate from the current email-code flow: https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection . No account security settings were changed by this update.


## Live Inbox availability by platform

Open https://supabase.com/dashboard/project/hbjoppiriajyzvogcskk/editor and select the public `app_features` table. Change `inbox_enabled` on the `ios` or `android` row: `true` enables Inbox; `false` hides it only on that platform. Do not delete or rename these rows. Only database/dashboard administrators may update them; app users have SELECT permission only.

Supported clients: iOS 0.7.10 and Android 0.1.12 onward. Earlier binaries need one update before their UI can react. Changes arrive through Supabase Realtime, with a 15-second foreground refresh and an immediate refresh on resume. Offline clients retain the last known value until they reconnect. Existing messages, text drafts and unsent sync mutations are retained.

Disabling removes Inbox from navigation, hides Message actions, redistributes the remaining navigation/profile buttons and closes open chat routes. Sending and message sync are also gated. The API returns `503` / `inbox_disabled` for conversation requests or message mutations from a disabled platform. Public feed sync still advances its cursor while excluding message records. The API exposes public, uncached `GET /features?platform=ios` and `GET /features?platform=android`.

Native clients identify themselves with `X-Kadr-Platform`. This is an availability control, not a user authorization mechanism: callers must still pass the existing session, participant, follow and block checks. Legacy clients without a platform header retain their previous API behavior. No client-facing configuration write API, administrative key or service-role credential is shipped.
