# Account governance

## Roles

New accounts implicitly have `user` role. No first-user promotion, client metadata or nickname grants privileges.

| Role | Permissions |
| --- | --- |
| user | Own account, reports, own moderation history and appeals |
| moderator | Report/appeal queue, post decisions and account restrictions on lower-ranked accounts |
| admin | Moderator permissions plus release policies, release notes and appearance availability |
| owner | Administrator permissions plus assigning roles by account UUID or verified email |

Owner/founder is one role. Other owners cannot be restricted through moderation, and the role-assignment RPC refuses to remove the last owner. Role checks read the database on every administrative command; they do not trust cached JWT metadata. The public `accountRole` profile field is display-only and is regenerated from the database.

## Where to manage

Supabase Table Editor: https://supabase.com/dashboard/project/hbjoppiriajyzvogcskk/editor

- `account_roles`: existing account UUID, role. Direct dashboard edits require a database operator; normal clients have no write grants.
- `role_invitations`: lowercase verified email, role and expiry. Used when assigning a role before registration. The invitation is claimed on the next authenticated access check only after the email is confirmed, once, before expiry. Claimed invitations are not reused if an account is deleted and recreated.
- `app_release_policy`: independent `ios`/`android` latest/minimum versions, HTTPS installation URL and optional-update prompt switch. Minimum defaults to `0.0.0`, with prompts disabled. Set a usable installation URL before requiring an upgrade. Minimum cannot exceed latest.
- `app_releases`: per-platform version, title, summary array of strings, sections array of `{title,detail}`, and `published`. Drafts stay private. Publishing release notes does not publish a GitHub Release or certify an artifact as stable.
- `app_appearance_items`: platform, kind, stable key, enabled, optional start/end timestamps. `profile` keys: minimal/cinema/vivid/atmosphere. `accent`: peach/mint/violet/blue/rose. `qr_palette` and `qr_pattern`: 0–11. `seasonal`: winter/spring/summer/autumn, initially disabled. Native clients recognize these shipped assets; this is not downloaded executable UI.
- `moderation_reports`, `post_moderation`, `account_restrictions`, `moderation_appeals`: reports and decisions. Restrictions support account/publishing/comments/messaging/interactions scopes, reason, optional expiry and revocation. The native quick action restricts an account for 24 hours; operators may choose other scopes and expiry through the server API.
- `operator_audit`: role/configuration/moderation change history, including database-operator changes. Authenticated administrators can read the audit; ordinary users cannot.

In the new native clients: Settings → Account and moderation → Manage Kadr. The owner also has Assign role. Account ID is copyable in Account and moderation. Existing installed versions require an app update to expose these screens.

## API and delivery

- GET `/runtime?platform=ios|android`: public policies, published release notes and currently available catalog.
- GET `/account/access`: authenticated identity, current role, active restrictions; claims eligible email invitations.
- GET `/operator/state`: staff-only queue; release/catalog state only for administrators, role roster only for owners.
- POST `/governance`: `set_role`, `report`, `appeal`, `my_moderation`, `queue`, `restrict`, `revoke_restriction`, `hide_post`, `restore_post`, `resolve_report`, `resolve_appeal`, `release_policy`, `release_notes`, `appearance`. Caller identity is derived from the access token, never from a supplied actor field.

Both clients refresh public runtime and their own role in the foreground, with a roughly 15-second polling interval and cached public configuration while offline. Role changes publish profile sync records. Moderation publishes deletion/restoration records through the existing authorized sync pipeline; clients subscribe to sync_records with existing RLS. Message sync events retain the fast chat refresh path.

Post visibility and media authorization are enforced in Postgres even if a client bypasses the Worker. Existing downloaded media cannot be remotely erased. Timed account restrictions are evaluated against server time. Expired post-hiding decisions are republished lazily on the next runtime refresh, without requiring cron. Direct SQL deletion of a moderation decision restores its content; prefer explicit revocation to retain the decision row.

Native clients send X-Kadr-Version. When a platform minimum is enabled, outdated or unidentified versions are refused for version-gated writes with KDR-8001 / HTTP 426. Public configuration and governance recovery remain accessible. Version headers describe compatibility; they are not an authorization boundary. The Worker caches minimum-version policy for at most 15 seconds.

## Founder appearance

The verified owner receives a Founder of Kadr badge, an enhanced Atmosphere profile, a smoother blur mask, warm highlights and a bounded particle field. No nickname or editable profile value grants the owner role. Native effects stop when the profile is hidden and respect reduced-motion/system animation settings. Existing stored profile-style preferences are retained for previews and role removal.

## Verification

`node --test backend/cloud/worker.test.mjs` checks Worker contracts, diagnostics and numeric compatibility comparisons. `supabase/tests/account_governance.sql` uses transactional fixtures and rolls back every test: default role, rejected escalation, direct-write denial, verified-email assignment, moderation hiding including asset authorization, expiry restoration, restricted messaging, accepted appeals, and anonymous-access denial. No test roles, posts or messages are retained. Native compilation is also required; the visual appearance still needs review on the target devices.
