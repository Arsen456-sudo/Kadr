# Kadr cloud deployment

## Live resources

- Supabase **Kadr**, organization **Mova Works**, Free, Frankfurt: `hbjoppiriajyzvogcskk`.
- Supabase URL: `https://hbjoppiriajyzvogcskk.supabase.co`.
- Six migrations applied; all 14 public tables have RLS. Security advisor reports no findings.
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
