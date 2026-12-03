# Secrets inventory and rotation

SEC0.secrets-doc (SEC-7, doc half). **Names only. Never write a value in this file, a commit, a PR, a log or a chat.**
Updated 17 Nov 2026. Sources: `backend/render.yaml`, brain `render.yaml`, `backend/src/utils/config.ts`, brain `src/config.ts`, the code's other `process.env` reads, `.github/workflows/*`.

## Where things live

| Service | Render name | Repo | Blueprint |
|---|---|---|---|
| API (public) | `retrospect-api` | app, `backend/` | `backend/render.yaml` |
| Brain (private service) | `retrospect-agent` | brain | `render.yaml` |
| Staging | `retrospect-api-staging`, `retrospect-agent-staging` | both | `render.staging.yaml` (see `docs/team/staging.md`) |

- **Owner of every secret: the founder.** Only the founder holds dashboard access; agents never see values.
- Production values are set in the Render dashboard (`sync: false` in the Blueprint) unless the table says otherwise.
- The iOS app ships **no** secrets. Keys that were once in `Info.plist` are the SEC-1 leak below.
- Default cadence: **on any suspected leak, at once**; otherwise as in the table. "Restart" means Render redeploys on Save.

## 1. Shared between the two services

| Name | Service(s) | What | Cadence | How to rotate |
|---|---|---|---|---|
| `INTERNAL_API_SECRET` | api + agent | api → brain shared secret | 90 days | `openssl rand -hex 32`; set on **both** services at the same time. Today only one value is accepted, so calls fail between the two saves (seconds). SEC1.internal-secret adds two valid values for a zero-downtime swap. |
| `SUPABASE_URL` | api + agent | project URL (not secret, kept with the keys) | n/a | changes only with a new project |
| `SUPABASE_SERVICE_KEY` | api + agent | full database access, bypasses RLS | 180 days, or leak | Supabase → Project Settings → API keys: create a new secret key, set on both services, confirm health, then revoke the old one. (Legacy JWT-based keys: rotating the JWT secret also changes `SUPABASE_ANON_KEY` and signs out Supabase sessions.) |
| `OPENAI_API_KEY` | api + agent | chat, embeddings, transcription | 90 days | OpenAI → API keys → new key (one per service is better) → set on Render → health check → revoke old. |
| `ANTHROPIC_API_KEY` | api + agent; also a GitHub Actions secret on the app repo (`claude-review.yml`) | model calls | 90 days | Anthropic Console → API keys → new → Render (and GitHub → Settings → Secrets if the review bot stays) → revoke old. |
| `ELEVENLABS_API_KEY` | api + agent | voice (TTS) | 90 days | ElevenLabs → Profile → API keys → new → Render → delete old. |
| `PERPLEXITY_API_KEY` | api + agent | internet research tool | 90 days | Perplexity → API → new → Render → revoke old. |
| `SENTRY_DSN` | api + agent | error reporting (send-only; low risk) | on leak | Sentry → Project → Client Keys → new DSN → Render → disable old. |
| `GOOGLE_OAUTH_CLIENT_ID` / `GOOGLE_OAUTH_CLIENT_SECRET` | api + agent | Gmail/Calendar/YouTube connect | yearly | Google Cloud → Credentials → OAuth client → add secret → Render (both) → delete old secret. Client ID stays. |
| `SPOTIFY_*`, `REDDIT_*`, `PINTEREST_*`, `LINKEDIN_*`, `X_*` `_CLIENT_ID` / `_CLIENT_SECRET`; `TIKTOK_CLIENT_KEY` / `TIKTOK_CLIENT_SECRET` | api + agent | source connectors | yearly | each provider's developer console → regenerate the client secret → Render (both) → old stops at once on most providers, so do it in a quiet hour. |

## 2. API only (`retrospect-api`)

| Name | What | Cadence | How to rotate |
|---|---|---|---|
| `JWT_SECRET` | signs app session tokens (Render `generateValue`) | yearly, or leak | New random value on Render. **Everyone is signed out** (sessions fail to verify). Pick a quiet hour; say so in release notes. |
| `ADMIN_SECRET` | admin dashboard door | 90 days | `openssl rand -hex 32` → Render → update your own saved copy. |
| `SUPABASE_ANON_KEY` | public Supabase key used by the API | with the service key | see `SUPABASE_SERVICE_KEY`. |
| `GOOGLE_SIGNIN_CLIENT_IDS` | allowed Google sign-in audiences (identifiers, not secret) | n/a | change only with a new client. |
| `APPLE_CLIENT_ID` (value in Blueprint), `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | Sign in with Apple token revoke (BE0.5) | yearly, or leak | Apple Developer → Keys → new key with Sign in with Apple → set `APPLE_KEY_ID` + `APPLE_PRIVATE_KEY` → health → revoke old key. |
| `TOKEN_ENCRYPTION_KEY` | seals stored Apple refresh tokens | **do not rotate casually** | Changing it makes stored tokens unreadable (deletes can no longer revoke at Apple). Needs a re-seal step first: an agent task, protected lane. |
| `INVITE_CODE_KEY` | seals unused invite codes | only on leak | Changing it makes sealed unused codes unshowable in "your invites"; check `backend/src/invites/` before rotating. |
| `APNS_KEY`, `APNS_KEY_ID`, `APNS_TEAM_ID` (`APNS_TOPIC` is not secret) | push notifications | yearly, or leak | Apple Developer → Keys → new APNs key → set key + key id → send a test push → revoke old. |
| `TEST_SIGNIN_SECRET`, `TEST_SIGNIN_KEYS` | test-only sign-in (refused in production) | after each test round | Must stay **unset in production**. On staging: new random secret, update the local test file (`test-signin.env`, git-ignored). |
| `ELEVENLABS_VOICE_ID`, `RETRO_VOICE_ID`, `AGENT_SERVICE_URL` | identifiers / internal URL, marked `sync: false` but not secret | n/a | n/a |

## 3. Brain only (`retrospect-agent`)

| Name | What | Cadence | How to rotate |
|---|---|---|---|
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | IAM user that may use the KMS key | 90 days (long-lived key) | AWS IAM → user → create second access key → Render → health (connect a source) → deactivate, then delete old. Scope: `kms:Encrypt/Decrypt` on the one key only. |
| `INTEGRATION_KMS_KEY_ID` | the KMS key that wraps OAuth tokens (identifier) | AWS yearly auto-rotation on | turn on automatic key rotation in KMS; the id does not change. |
| `INTEGRATION_LOCAL_ENCRYPTION_KEY` | local-dev vault key | must be **unset in production** | if ever set in production, OAuth tokens are sealed with it; removing it needs a re-seal (SEC-30, protected lane). |
| `SUPADATA_API_KEY` | YouTube transcripts | 90 days | Supadata → new key → Render → revoke old. |
| `DATABASE_URL`, `DATABASE_CA_CERT` | direct Postgres for migrations and the staging guard (laptop / staging) | 180 days | Supabase → Database → reset password → update your local env file and staging, and any Render service that sets it (`src/db/tls.ts`, `src/db/staging-guard.ts` read it). |

## 4. GitHub and local

| Name | Where | Note |
|---|---|---|
| `ANTHROPIC_API_KEY` | app repo → Actions secret | used only by `claude-review.yml`; delete the secret when that workflow is retired (founder). |
| `github.token` | Actions, automatic | per-run, read-only by default; nothing to rotate. |
| Local `.env` files | laptop only | git-ignored; never copy into a worktree commit. gitleaks runs on every PR in both repos. |

## Pending rotation (SHA-23, SEC-1)

Three keys are in the public git history and are **not yet rotated** (16 Nov, F384):
- `OPENAI_API_KEY`: two different OpenAI keys (old app `Info.plist`; old prototype code).
- `ELEVENLABS_API_KEY`: one ElevenLabs key (old prototype code).

Steps are in SHA-23. After rotating, close the 2 GitHub secret-scanning alerts as "revoked". History is not rewritten (D2).

## When a key leaks

1. Revoke at the provider first; set the new value on Render second (a short outage beats spend by a stranger).
2. Check the provider's usage for the time since the leak.
3. Close any GitHub secret-scanning alert as "revoked".
4. Add a line to `pipeline/failures.jsonl` and update "last rotated" in your own notes (not here).

## Adding a secret

Any change that adds a secret adds a row here (review checklist item 7 in the security plan), with `sync: false` in the Blueprint.
