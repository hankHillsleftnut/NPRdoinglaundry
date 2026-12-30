# Contract 00 · Platform

Every `/v2` door follows this contract. It covers what every request carries, what every response looks like, sign-in, sessions, access and invites, and the meta endpoint. Status: **draft for the founder's review**.

## 1. Every request

| Header | Value | Required |
|---|---|---|
| `Authorization` | `Bearer <accessToken>` | on every door except those marked public |
| `X-App-Version` | `CFBundleShortVersionString` + `(build)`, e.g. `1.0 (42)` | always |
| `X-Time-Zone` | IANA name, e.g. `America/Los_Angeles` | always; stored on the user, used for "today" and brief times |
| `Accept-Language` | the device's | always |
| `Idempotency-Key` | a UUID | on every write that the contract marks idempotent |
| `Content-Type` | `application/json` | on bodies |

## 2. Every response

Success:
```json
{ "success": true, "data": { } }
```
Failure:
```json
{ "success": false, "error": { "code": "rate_limited", "message": "too many tries. try again in a minute.", "retryAfterSeconds": 60 } }
```
`message` is plain words, safe to show as is. `retryAfterSeconds` appears only on `rate_limited` and `spend_limited`, and on `upstream_timeout` when a send is still in flight (`POST /v2/conversation`).

**Error codes** (closed list; HTTP status in brackets):

| Code | When | The app shows |
|---|---|---|
| `invalid_request` (400) | the body or query fails validation | a bug state; logged as a count |
| `invalid_credentials` (401) | sign-in token rejected | "that didn't work. nothing is lost; try again." |
| `unauthenticated` (401) | missing or expired access token | nothing: the client refreshes once and retries |
| `session_revoked` (401) | the refresh token was revoked or reused | signs out to AC-1 |
| `account_deleted` (401) | the refresh of an account under deletion or deleted (1P review M2): the only proof the phone gets that its delete landed | during a deletion: finish the erase; otherwise signs out like `session_revoked` |
| `invite_required` (403) | the user is `waitlisted` | the invite gate |
| `suspended` (403) | the user is `suspended` | a plain "your account is paused" line |
| `not_found` (404) | the thing doesn't exist **or isn't yours** | the screen's empty or gone state |
| `idempotency_mismatch` (409) | a key reused with a different body | a bug state |
| `update_required` (426) | `X-App-Version` below the minimum | the force-update screen |
| `rate_limited` (429) | per-user or per-IP limit | "give it a minute" |
| `spend_limited` (429) | the user's daily model spend is used up | "i've done all i can today; this comes back tomorrow" (founder copy to confirm) |
| `upstream_timeout` (504) | the brain took too long | the screen's error state, with retry |
| `upstream_unavailable` (502) | the brain or a provider failed | the screen's error state, with retry |
| `internal` (500) | anything else | the screen's error state, with retry |

## 3. Sign-in and sessions

**`POST /v2/auth/apple`** (public)
```json
{ "identityToken": "<JWT>", "authorizationCode": "<one-time code>", "rawNonce": "<32 random bytes, base64url>", "fullName": { "givenName": "Sam", "familyName": null }, "email": null }
```
`fullName` and `email` are sent only on the first authorization (Apple sends them once).

**`POST /v2/auth/google`** (public)
```json
{ "idToken": "<JWT>", "rawNonce": "<base64url>" }
```
Errors: `invalid_credentials` (401) for rejected tokens, missing/mismatched or reused nonces, or an empty `GOOGLE_SIGNIN_CLIENT_IDS` audience list. Unreachable verification keys are a server error, never a 401. `rawNonce` is 16–128 characters; the token must contain its SHA-256 hex hash.

Google accounts are found by Google subject only. A verified email matching an Apple account creates a separate account; sign-in never automatically links accounts by email.

Both return:
```json
{ "success": true, "data": {
  "accessToken": "<JWT, 15 minutes>",
  "refreshToken": "<opaque, 60 days sliding>",
  "accessTokenExpiresAt": "2026-10-21T08:15:00.000Z",
  "user": { "id": "<uuid>", "firstName": "Sam", "isNew": true },
  "access": { "state": "waitlisted" }
} }
```

**`POST /v2/auth/refresh`** (public) `{ "refreshToken": "…", "accessToken": "…" }` → the same `data` shape. `accessToken` is optional: the last access token, expired or not, which names the person once their refresh token is gone with a deleted account; it is never a way in. Errors: `session_revoked` (revoked, expired, or reused outside the 30-second grace window), `account_deleted` (the person has an account deletion on record: under way or done; the phone treats only this as proof its delete landed).

**`POST /v2/auth/signout`** `{ "refreshToken": "…" }` → `{ "signedOut": true }`. Signs out this device. *Sign out everywhere is v2 (founder, 21 Oct).*

## 4. Access, invites and the waitlist

`access.state`: `waitlisted | approved | member | staff | suspended`.
- `waitlisted`: signed in, no invite yet. Every door except this section's, §3 and §5 returns `invite_required`.
- `approved`: let in (by the founder or an invite link); onboarding not finished. Three single-use invites are created for them automatically at that moment.
- `member`: finished onboarding.
- `staff`: the founder and test accounts.
- `suspended`: paused by the founder.

**`GET /v2/access`** → `{ "state": "waitlisted", "onWaitlist": true }`

**`POST /v2/waitlist`** `{ "reason": "a friend told me about it" }` (reason optional, ≤ 280 characters) → `{ "onWaitlist": true }`. Idempotent per user.

**`POST /public/waitlist`** (public, for the website) `{ "email": "…", "name": "…", "reason": "…", "website": "" }` → `{ "received": true }`, always the same answer whatever the email (it never reveals whether an email is already on the list; `website` is a honeypot that must be empty).

**`POST /v2/invites/redeem`** `{ "code": "7KQ2-M9XD-4RTA-B" }` (case-insensitive; dashes and spaces ignored), with `Idempotency-Key: <the UUID the app made when the tear started>` → `{ "access": { "state": "approved" }, "invitedBy": "priya", "invite": { "serial": 412, "redeemedOn": "2026-10-21" } }`. `invite` is the spent code's number (its place in the order invites were made, printed "no. 0412") and the tear's date in the redeemer's time zone (`X-Time-Zone`; UTC without it); it is `null` only when no code was spent (a `member`, `staff` or `approved` caller: `fixtures/00/redeem.response.alreadyin.json`). **Idempotent for the redeemer** (BE2.0b, contract 01 §2.3): the same person redeeming the same code again gets the same `200` with the stored `serial` and `redeemedOn`, never `invite_used`; the same key with a different code is `idempotency_mismatch` (409); another person's key is their own. The key is optional in Beta 1 and must be a UUID when sent (else `invalid_request`); a replay counts toward the limit (5 per 10 minutes per person, 20 per address). Errors (code in `error.code`): `invite_invalid` (also a revoked code), `invite_used`, `invite_expired`, `rate_limited`, `idempotency_mismatch`. These three invite codes extend §2's list (400). **Two lengths (change 51):** a code is 8 or 13 Crockford characters after tidying (`7KQ2-M9XD` or `7KQ2-M9XD-4RTA-B`); anything else is `invite_invalid` with no lookup. New codes are 13 until the server's `INVITE_CODE_LENGTH` is set to `8`; old codes work for ever. **Wrong codes are counted per account over a rolling day** (`DOOR_LIMITS.inviteWrongCodes`), on check and redeem together: after 30 that weren't live (unknown, revoked, used by someone else, expired), or after 5 once the day's total for everyone (5,000) is spent, both doors answer `rate_limited` with a `retryAfterSeconds` that can be most of a day, for a right code too. A right code, your own code again, and a string that isn't a code never count.

**`POST /v2/invites/check`** `{ "code": "7KQ2-M9XD-4RTA-B" }` (BE2.0b; contract 01 §2.2 has the full door): what the ticket would print, without spending anything → `{ "usable": true, "face": { "from": "priya", "kind": "member", "serial": 412, "issuedOn": "2026-10-19" } }`, or `usable: false` with `reason: "yours"` (this person already redeemed it; the face) or `"alreadyIn"` (`face: null`). Same errors as redeem bar `idempotency_mismatch`; its own limits (20 per 10 minutes per person, 60 per address). Fixtures in `fixtures/01/invite.check.*.json`.

**`GET /v2/invites/mine`** → 
```json
{ "invites": [
  { "id": "<uuid>", "link": null, "createdAt": "…", "state": "used", "usedBy": "priya" },
  { "id": "<uuid>", "link": "https://retrospect-api.onrender.com/i/7KQ2M9XD4RTAB", "createdAt": "…", "state": "unused", "usedBy": null },
  { "id": "<uuid>", "link": "https://retrospect-api.onrender.com/i/QW3E8RTY2UPAL", "createdAt": "…", "state": "unused", "usedBy": null }
] }
```
**Founder, 21 Oct: invites are generated automatically and each is single-use.** Every member has three from the moment they're let in; there's nothing to create. `link` is present while unused (stored encrypted on the server so it can be shown again), `null` once used or revoked.

Sharing is the system share sheet with the link and one line of text (founder copy, for example "i saved you a place on retrospect."). The link page shows a preview card (title, the inviter's first name, the app's artwork) so it looks right in Messages.

**Decided (founder, 21 Oct): a member's invite lets the friend straight in, and members share invites as links.** Every invite (a member's three, created automatically, and founder codes made in the admin tool) comes with a `link`: `https://retrospect-api.onrender.com/i/<code>`. Tapping it on an iPhone with the app installed opens the app (a universal link) with the code filled in on the invite screen; without the app, it opens a small web page that shows the code and the App Store button ("download retrospect, then enter this code"). The link and the code are the same secret: anyone holding it can use it once, so the share sheet says so plainly. **How people get in (founder, 21 Oct): only through an invite link.** When the founder approves someone from the waitlist, the admin tool makes a founder invite link and the founder sends it to them personally (text, email, however they like); there's no automatic push or email. Member invites work the same way. Opening the link stores its code in the app; after the person signs in with Apple or Google, **the code is applied automatically** (`POST /v2/invites/redeem` with the stored code) and they're in, with a short confirmation ("you're in. sam invited you." / "you're in."). Typing a code by hand stays available as a fallback on the invite screen for links that didn't open the app. **Decided 21 Oct: the free server address for now** (`https://retrospect-api.onrender.com/i/<code>`), served by the backend with the app-link file at `/.well-known/apple-app-site-association`. When the founder buys a domain, new links move to it and old links keep working (the backend serves both).

## 5. Meta

**`GET /v2/meta`** (public) → `{ "minVersion": "1.0 (40)", "latestVersion": "1.1 (55)", "serverTime": "…", "environment": "production", "commit": "7522a158…", "builtAt": "…", "brain": { "commit": "9c1e2d3f…", "builtAt": "…" } }`. `environment` is `production | staging | local`, so a test build can show which server it's on. `commit` is the git SHA the server runs (BE.meta-sha: from `RENDER_GIT_COMMIT`, else the build-time stamp `dist/build-info.json`) and `builtAt` is when that build ran (UTC ISO); either is the string `unknown` when the server can't tell. `brain` is the same pair for the brain (a private Render service nobody outside can ask), read from its `/health` with a 1.5 s timeout and cached a minute; each field is `unknown` when it can't be read, and meta never fails because of the brain; on a cache miss it waits at most that 1.5 s. They prove a deploy from outside; the app ignores them. **The floor (BE0.10):** every signed-in `/v2` door compares `X-App-Version`'s build number (the bracketed part) with `minVersion`'s and answers `update_required` (426) below it, before anything else but the token check; `meta` itself never does, so an old build can always learn it is one. A request with no readable `X-App-Version` passes until the server requires it (`REQUIRE_APP_VERSION`), then is `update_required` too. The sign-in doors (§3) are not gated.

## 5a. Diagnostics: "send a report" (DG.1, addendum; approved by the integrator, 22 Oct)

**`POST /v2/diagnostics`** (token required; any access state may send one) with `Idempotency-Key: <reportId>` (required) and the report as JSON (gzip allowed; ≤ 2 MB after unzipping, whether the body is sent with a length or chunked) → `{ "reference": "r-7KQ2" }`.
- The report is how the app behaved, never what the person wrote: every field is a number, a boolean, a timestamp, a UUID or a closed list. Screens, sheets, controls, failure kinds (`Flows.Failure.Kind`) and network route **templates** (`/v2/entries/:id`, never real ids) come from the closed lists in `diagnostics.ids.json`; the app records from the same lists, and a value not on them is `invalid_request`. The account section carries the provider, the access state (§4) and the entitlement; never an email. The one free text is `note` ("what happened?", ≤ 1,000 characters). Every object is strict: unknown fields are `invalid_request`. The exact shape is `backend/src/diagnostics/schema.ts`; the lists are `backend/src/diagnostics/ids.ts`.
- Every timestamp is UTC with a `Z` (`2026-10-22T09:30:00.000Z`); an offset is `invalid_request`.
- `failures[].screen` is optional: absent means a background failure (the outbox, a sync). `network[].retries` is optional (absent means 0). `network[].idempotency` is optional, and the client omits it until the door kit signals replays.
- `environment` never costs the report: a field that fails its check (an unexpected locale format, a device model the pattern doesn't know) is stored as `null`, and the door log counts how many (`nulledFields`). The app sends `locale` as `languageCode_regionCode` and `deviceModel` as `utsname.machine`. An unknown field is still `invalid_request`.
- Crashes carry `{ t, kind }` only: MetricKit diagnostic payloads are not carried in Beta 1.
- Adding a screen, sheet, control or route is a contract change: `diagnostics.ids.json` and `ids.ts` together (a backend test holds them equal).
- Sending the same report again (same id, same body) returns the same reference and stores nothing new; the same id with a different body, or another person's id, is `idempotency_mismatch`. A missing key, a key that isn't the body's `reportId`, or a report over 2 MB is `invalid_request`.
- Kept 30 days, private, under the sender's id; read only by the founder's team, only for reports someone chose to send.

## 5b. Events: where people start and stop (29 Dec)

**`POST /v2/events`** (token required; any access state, because the gate and the waitlist are the first places people stop) `{ "sessionId": "<uuid>", "events": [ … ] }` → `{ "keeping": true }`.
- `events` are §5a's `events[]`, word for word the same shape and closed lists, 1 to 100 of them. There is no field that can hold a person's words.
- `sessionId` is one opening of the app, made on the phone. It is not a device id.
- `keeping: false` means the server is not keeping events (`USAGE_EVENTS_ENABLED` is off). The app stops sending until its next launch.
- Its own limit: 6 batches a minute and 200 a day for each person; a 429 loses that batch and nothing else.
- At most once: the app forgets a batch as it sends it, and never sends one again. No `Idempotency-Key`.
- Events older than 7 days or more than 5 minutes ahead are left out without an error.
- Kept 90 days in `usage_events` (migration 048), and deleted with the account.
- The app sends nothing when the person has turned "help improve retro" off in settings.
## 5c. Feedback: a line to us (29 Dec)

**`POST /v2/feedback`** (token required; any access state) `{ "id": "<uuid>", "words": "1 to 1,000 characters", "about"?: "problem" | "idea" | "love", "screen"?: "<a page id from diagnostics.ids.json>" }` → `{}`.
- `id` is made on the phone and is the idempotency: the same message again answers the same and is stored once; the same id with other words, or someone else's id, is `idempotency_mismatch`.
- `words` is trimmed. It is written to us on purpose, read by the founder's team, never logged and never sent to an AI company.
- Kept in `feedback` (migration 052) until the account or its data is deleted.
- It does not carry what the app did. "Send a report" (§5a) does.

## 6. Fixtures

`fixtures/00/`: `auth-apple.request.json`, `auth.response.json`, `auth.response.waitlisted.json`, `refresh.request.json`, `error.invalid_credentials.json`, `error.session_revoked.json`, `error.account_deleted.json`, `error.invite_required.json`, `error.rate_limited.json`, `error.spend_limited.json`, `error.update_required.json`, `access.waitlisted.json`, `access.member.json`, `redeem.request.json`, `redeem.response.json`, `redeem.response.minimal.json`, `redeem.response.alreadyin.json`, `error.invite_used.json`, `invites-mine.json`, `meta.json`, `doors.json` (every mounted `/v2` route, method and template, BE.doorlist: a backend test holds it equal to the router, so a door added or renamed is a contract change here first); diagnostics (§5a): `diagnostics.request.json`, `diagnostics.request.minimal.json`, `diagnostics.response.json`, `diagnostics.ids.json`. Written with the contract; reviewed with it.
