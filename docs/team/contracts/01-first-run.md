# Contract 01 · First run

Everything between opening Retrospect for the first time and your first home: the invite ticket (PI1, M14 "you're in"), sign-in and the launch stage, the questions (ON-3–9), privacy (ON-5, no data), connect and the knows-you meter (ON-6), getting your first episode ready (ON-10), the tease (ON-11), the paywall and the entitlement (ON-12), the first home and its setup recap (ON-13), push registration, and the force-update floor. Built on [contract 00](./00-platform.md) (envelopes, errors, headers, sign-in, sessions, access, the waitlist and the redeem door). Rules from [README.md](./README.md) apply: camelCase, ISO dates with milliseconds, closed enums decoded with an `unknown` case, `Idempotency-Key` on marked writes, fixtures for everything.

**Status:** draft for the founder's review, finished 21 Oct from the early draft. Agent fields were read from the agent's code (`../reference/agent-api-reference.md` §6, §7, §9.2, §10.4) and the backend's routes (`../reference/backend-reference.md`, `backend/src/routes/integrations.ts`). Where the brain can't give what a screen needs, the byte that adds it is named (§12). **§2 is Beta 1** (the invite ticket); everything else is phase 2.

**What this contract adds to contract 00** (the integrator folds these into 00 §4 when this is approved; until then this file is the source):
- two invite doors, `GET /public/invites/:code` (preview) and `POST /v2/invites/check` (look without spending);
- redeem becomes idempotent for the person who already redeemed that code, and its response gains `invite` (§2.3);
- one access transition door, `POST /v2/onboarding/complete` (approved → member);
- one error code, `subscription_required` (402), only if the founder picks the paid gate in §13 Q4.

---

## 1. Shared types

```ts
type InviteKind = "member" | "founder" | "review" | "unknown";

// What the ticket prints. Never contains the code itself (the app already has it) or anything about the inviter but a first name.
type TicketFace = {
  from: string | null;          // the inviter's first name ("priya"); founder invites carry the founder's first name; review invites null
  kind: InviteKind;
  serial: number;               // "no. 0412": the invite's place in the order invites were made (founder Q2); the app pads to 4 digits
  issuedOn: string;             // YYYY-MM-DD, the day the invite was made, in the inviter's time zone
};

type Level = "little" | "better" | "well" | "unknown";   // the knows-you meter's three words

type FirstRunStep = "reading" | "writing" | "voicing" | "ready" | "quiet" | "unknown";
// reading = Retro is still reading what you connected and said (agent stage reading | understanding)
// writing = the episode is being written (job stage writing)
// voicing = the episode is being recorded (job stage voicing)
// ready   = the first episode exists
// quiet   = not enough yet to say anything true (BEA.8 quiet_week | nothing_safe_to_say); the app shows the quiet line (§13 Q3), never an error

type Given = "voice" | "typed" | "skipped" | "unknown";

type Answer = {
  id: string;                   // raw_content.id
  questionKey: QuestionKey;
  text: string;                 // the person's words ("" when skipped)
  given: Given;
  createdAt: string;
};

// The app owns the question copy (it ships in the app's strings, the founder's wording); the server only stores the key.
type QuestionKey =
  | "name.place"        // "what should i call you, and where are you based?"
  | "year.from.now"     // best possible self
  | "care.most"         // values
  | "on.your.mind"      // what's taking up your head
  | "struggle"          // "what's one thing you're really struggling with these days that could be really important?" (founder, 26 Oct; accepted by the door since BE.struggle)
  | "working.on"        // what you're working on, and how it's going
  | "keep.meaning"      // the change you keep meaning to make
  | "yesterday"         // asked for everyone in 0.1; no connect step in the first run
  | "people"            // who you'd call
  | "this.week"         // ON-10's one more warm question
  // retired (accepted, never asked, composed last), in this order:
  | "high.low"          // a high point and a low point
  | "how.straight"      // ON-9, with Retro's recommendation
  | "reading.watching"  // what you've been reading, watching or learning by choice
  | "unknown";

type SourceState = "available" | "connecting" | "connected" | "problem" | "hidden" | "unknown";
type SourceKind = "onDevice" | "account" | "unknown";       // on this iPhone (calendar, health) · your other apps (google, notion…)

type Source = {
  id: string;                   // the integration catalogue id: "apple_calendar", "apple_health", "google", "notion", "spotify", "youtube" …
  name: string;                 // "calendar"
  purpose: string;              // one plain line: "so i know what your days hold" (the source row's subline: purpose, never the data)
  kind: SourceKind;
  state: SourceState;
  group: "onThisIphone" | "yourOtherApps" | "seeAll" | "unknown";
};

type Job = {
  id: string;
  kind: "first" | "unknown";
  step: FirstRunStep;
  stepIndex: 1 | 2 | 3;         // reading = 1, writing = 2, voicing = 3; ready and quiet keep 3
  episodeId?: string;           // only when step = ready
  startedAt: string;
  estimateSeconds?: number;     // the door's estimate of the time left; omitted when unknown (the app then says nothing about time)
  failed?: { code: "upstream_unavailable" | "spend_limited" | "internal" | "unknown"; retryable: boolean };
};

type Entitlement = {
  active: boolean;
  productId?: "retro.monthly" | "retro.yearly" | "unknown";
  inTrial?: boolean;            // the yearly plan's free first month
  expiresAt?: string;
  willRenew?: boolean;
  environment?: "production" | "sandbox" | "unknown";
};
```

---

## 2. The invite ticket (Beta 1: PI1, PI2/M14)

The founder's board ("tear it. it's yours.", round 2, 21 Oct) sets the order: **sign in first, then the ticket prints, then you tear it; the tear is the moment it becomes yours, and nothing is spent until the stub separates.** Since change 39 (14 Nov, F149) the code comes before sign-in: a new signed-out person sees the ticket's empty tiles first, and Sign in with Apple only after a live code (typed, or a link's); the order from sign-in on is unchanged. So the app needs to know what to print before anything is spent, and the redeem happens on the tear.

```
link opened ──▶ GET /public/invites/:code   (signed out: "priya kept a place for you.")
sign in      ──▶ POST /v2/auth/apple         (contract 00 §3; access.state = waitlisted)
print        ──▶ POST /v2/invites/check      (signed in, waitlisted: what the ticket says, or why it can't be used)
tear         ──▶ POST /v2/invites/redeem     (contract 00 §4: spends it; access.state = approved)
"begin"      ──▶ (Beta 1) the current onboarding · (phase 2) ON-3
```

### 2.1 Preview (public, before sign-in)

`GET /public/invites/:code` — public, no token, bucket `invitePreview` (per IP: 30 a minute), no model call (BE2.0a)

→ `200`
```json
{ "success": true, "data": { "live": true, "face": { "from": "priya", "kind": "member", "serial": 412, "issuedOn": "2026-10-19" } } }
```
or, for a code that is unknown, used, revoked or expired, **the same 200 with nothing in it**, so a preview never says which:
```json
{ "success": true, "data": { "live": false, "face": null } }
```
- The code is normalised as the redeem door does (case-insensitive, dashes and spaces ignored, Crockford `O→0`, `I/L→1`); a string that can't be 8 or 13 Crockford characters (change 51: new codes are 8, shown `7KQ2-M9XD`; every 13-character code keeps working) is `{ live: false }`, not `invalid_request`.
- **Wrong codes are counted over a rolling day** (change 51, `DOOR_LIMITS.inviteWrongCodes`): 5,000 in total across every invite door and caller, and 300 per address on the two public doors. Past either, the preview and the link page answer this same `{ live: false }` (the neutral page) **without looking the code up**, for a live code too, never an error. So `live: false` never means "used": the app shows the neutral line and applies the code after sign-in as always.
- The app shows the name only when `live` is true ("priya kept a place for you."); otherwise the neutral line ("a place, kept for you."). It never tells a signed-out person that a code is used.
- **A code typed signed out (change 39, F149):** the invite code is the first screen, so the app also asks this door about a code typed before sign-in. `live: true` → the code is kept as the pending code and the page becomes T1 (the promise, with sign-in), exactly as for a link; `live: false` → **unconfirmed, never "wrong"** (the same rule as above: past the day's cap this door answers `live: false` even for a live code). The app keeps the tiles (no shake, no clear), says "we couldn't check that code yet. sign in to check it.", and offers "sign in to check it", which keeps the typed code as the pending code and goes to sign-in, where §2.2's check gives the real answer (review f190); it never says which of unknown, used, revoked or expired; `rate_limited` → "too many tries. try again in {time}." with the real remaining wait (F240). This answer lets nobody in and spends nothing: §2.2's check after sign-in and §2.3's redeem at the tear still decide. Typed guesses made signed out are limited by this door's bucket (per address), not by §2.2's per-user bucket.
- Same rule as the link page (`GET /i/:code`, BE0.12): the inviter's first name appears only for a live code. Errors: `rate_limited` only (bucket `invitePreview`, 30 a minute per address). `face.issuedOn` is the UTC date the invite was made until `users.time_zone` is written; `from` is null on founder and review invites until the founder's display name is configured (BE2.0a).

### 2.2 Check (signed in, before spending)

`POST /v2/invites/check` — open to `waitlisted` users (the gate lets it through, like redeem), bucket `inviteCheck` (per user: 20 per 10 minutes; per IP: 60 per 10 minutes), no model call, **spends nothing** (BE2.0b)
```json
{ "code": "7KQ2-M9XD-4RTA-B" }
```
→ `200` when the code can be redeemed by this person now:
```json
{ "success": true, "data": { "usable": true, "face": { "from": "priya", "kind": "member", "serial": 412, "issuedOn": "2026-10-19" } } }
```
→ `200` when this person already redeemed it (a relaunch between the tear and "begin"):
```json
{ "success": true, "data": { "usable": false, "reason": "yours", "face": { "from": "priya", "kind": "member", "serial": 412, "issuedOn": "2026-10-19" } } }
```
Errors: `invite_invalid` (400: not a code, no such code, or a revoked one, as on redeem), `invite_used` (400: someone else used it; the ticket prints with "already used" and no tear handle), `invite_expired` (400), `rate_limited` (429), `invalid_request` (400: missing `code`). A `member`, `staff` or `approved` person gets `200 { usable: false, reason: "alreadyIn", face: null }` and the app shows nothing (they're already in). The order (BE2.0b): no such code → `invite_invalid`; this person already redeemed it → `yours` (checked before "already in", since after the tear they're `approved`); not `waitlisted` → `alreadyIn`; revoked → `invite_invalid`; used by someone else → `invite_used`; expired → `invite_expired`; otherwise `usable`. The check reads nothing it doesn't need (never the sealed code) and changes no row. `issuedOn` is the UTC date until `users.time_zone` is written (it can be a day off near midnight).

`reason`: `"yours" | "alreadyIn" | "unknown"`.

### 2.3 Redeem (the tear) — contract 00 §4, amended

`POST /v2/invites/redeem` — `Idempotency-Key: <a UUID made when the tear starts>`, BE0.12's limit (5 per 10 minutes per user, 20 per address; a replay may count: single flight plus a few retries stays under five), no model call
```json
{ "code": "7KQ2M9XD4RTAB" }
```
→ `200`
```json
{ "success": true, "data": { "access": { "state": "approved" }, "invitedBy": "priya", "invite": { "serial": 412, "redeemedOn": "2026-10-21" } } }
```
Amendments to contract 00 §4 (BE2.0b):
1. **Idempotent for the redeemer.** The same person redeeming the same code again (a retried tear, a lost response) gets the same `200`, not `invite_used`, with the stored `serial` and `redeemedOn` (a retry after midnight still says the tear's date). Another person gets `invite_used`. The idempotency key covers a retry with a lost response even before the code lookup: the key is kept on the row the tear spent (scoped to the redeemer; no separate store); the same person's same key with a different normalised code is `409 idempotency_mismatch`; another person sending the same key gets their own outcome, never the first person's. The key is optional in Beta 1 (a missing key behaves as today); when sent it must be a UUID, else `invalid_request`.
2. **`invite.redeemedOn`** (YYYY-MM-DD in the redeemer's time zone, from `X-Time-Zone`; UTC without a usable header) is the date printed on the kept stub ("21 oct 2026"), and `invite.serial` repeats the face's number. `invite` is `null` only when no code was spent (an `approved`, `member` or `staff` caller; `fixtures/00/redeem.response.alreadyin.json`).
3. Errors unchanged: `invite_invalid` (also revoked), `invite_used`, `invite_expired`, `rate_limited`; plus `idempotency_mismatch` (409); `upstream_unavailable` never (no agent call).

### 2.4 What the app keeps

Nothing from these doors is logged or sent to analytics (counts only: `invite.preview`, `invite.check.<outcome>`, `invite.redeem.<outcome>`). The code lives only in `Session.Store`'s pending-code slot until the tear succeeds, then is cleared. `face.from` is shown, never stored beyond the screen's lifetime, except `invitedBy` kept in memory for "you're in".

---

## 3. Launch: which screen first

The app decides the first screen from what it already has (PL1.9); one door helps after a reinstall.

| Session | `hasSignedInBefore` (Keychain) | Pending invite code | access.state | Screen |
|---|---|---|---|---|
| none | no | no | — | PI1 · T-alt, signed out (change 39, F149: the code first. Type a code; "already a member? sign in" opens AC-1, F178; "join the waitlist" opens the ON-1/2 sign-in, since the list is per account) |
| none | no | yes | — | PI1 · T1 (the ticket's promise, with sign-in) |
| none | yes | no | — | AC-1 welcome back |
| none | yes | yes | — | PI1 · T1 (as the app has always done: a waiting code is the gate) |
| signed in | — | yes | waitlisted | PI2 · the print |
| signed in | — | no | waitlisted | PI1 · T-alt (type a code, or join the waitlist) |
| signed in | — | — | approved, "you're in" not yet seen on this phone | PI2 · "you're in" (static, no print) |
| signed in | — | — | approved | ON-3 onward (Beta 1: the current onboarding), resumed at the first unanswered question |
| signed in | — | — | member, staff | home |
| signed in | — | — | suspended | "your account is paused." |
| any | — | — | — | PX force update, whenever `update_required` (426) or `GET /v2/meta` says so |

`GET /v2/onboarding/dreaming` — bucket `read`, stores nothing, logs counts only (change 48, F260). Getting ready's thinking-aloud lines from the brain's first read of the person's calendar and mail; every line has passed the change 52 teaser checks (no one else's name, nothing private, nothing the read doesn't say) and the door's shape check (lowercase, one line, at most 72 characters). Polled with the episode watch; lines only grow.
```json
{ "lines": [{ "id": "a1b2c3d4e5f60718", "text": "reading tuesday's calendar… a lot of one-on-ones." }], "sources": ["calendar"], "reading": true }
```

`POST /v2/onboarding/reflect` — bucket `voice` (30 a minute, 200 an hour, shared with voice/speak; spend cap, cost on the log line), stores nothing, logs no words (WK.onboarding-voice, F340). The line Retro says back after a spoken answer, before the next question. One small Claude call (`claude-haiku-5-5`, thinking off, effort low, 80 tokens, 3 s, no retries) writes it; plain rules check it.
```json
{ "question": "first, where are you based?", "answer": "um, i'm in london" }
```
→ 200 `{ "reflection": "london. a good place to start from.", "placeholder": false }`. `question` 1–500 units, `answer` 1–8,000 after trimming. The reflection is one lowercase sentence under 20 words that ends with a full stop, is never a question, never says "thank you for sharing", and repeats at most 4 of the answer's words in a row. When there is no model, the call is slow or fails, or the rules refuse its line, the answer is one of the fixed neutral lines (`placeholder: true`): "got it. thank you.", "okay. i'll keep that in mind.", "noted. that helps me know you.", "thank you. i'll remember that."; "i don't know" and fillers alone get "that's okay. not knowing is an answer too." without a model call. No line is ever built from pieces of the transcript (F340: "so, you're struggling with is it could be. thank you for sharing that."). With `"voice": true` in the body (F371) the answer also carries `"audio"`: the line as base64 MP3 in Retro's voice, or `null` when it could not be voiced, so a turn is one round trip (its estimated voice cost is added to the log line's cost). Without the field the answer has no `audio` key. The line and its voice share one budget of 3.4 s on the server, under the app's 4 s wait (review PR #417 M1): the voice gets what the model left and its provider call is aborted when that runs out; with under 0.7 s left the text goes back alone (`audio: null`) and the app's voice asks the voice door itself. The app may ask ahead of the answer being accepted (F365: when the words pause and look finished, at most twice a question, plus once for the accepted words if they differ), so a line may be written for words the person then goes on from; nothing is stored either way. The app waits 4 s and says its own "got it. thank you." on any failure.

`POST /v2/onboarding/next-turn` — bucket `voice` (shared with reflect and voice/speak; spend cap), stores nothing here, logs no words. The conversation so far goes in; the one next thing Retro says comes out, chosen by the brain. Off unless the server's `ONBOARDING_NEXT_TURN_USERS` lists the person or `ONBOARDING_NEXT_TURN` is `true`, and the brain's own switch is on. On any error the app asks its built-in questions.
```json
{
  "turnId": "turn-3",
  "turns": [
    { "role": "retro", "text": "What's taking up most of your head these days?", "questionId": "base:now" },
    { "role": "person", "text": "A big launch at work.", "outcome": "answered", "via": "voice" }
  ],
  "connected": ["google-calendar"]
}
```
→ 200 `{ "turnId": "turn-3", "questionId": "q:1f0c", "move": "ask", "say": "…", "basis": [{ "kind": "calendar", "quote": "Woodworking class" }], "stage": "specific" }`. `turnId` is one per answer: the brain keeps an answer once however often it is sent. `turns` is at most 80, each `text` at most 8,000 units and 120,000 together; an empty list asks for the first question. Retro's turns carry the `questionId` they came with. A person's turn may carry `outcome` (`answered`, `skipped`, `declined`; declined closes the subject), `via` (`voice`, `typed`) and `unclear: true` when the words may have been misheard. `move`: `ask`; `offer_connect` (its `questionId` is `connect`); `check`, Retro reads the words back, and the next request sends the person's answer without `unclear`; `done`, nothing more is asked. `basis` is why the question is asked and can be empty. `stage`: `baseline`, `specific`, `deeper`. The door waits 12 s and never retries.

`POST /v2/voice/speak` — bucket `voice` (its own: 30 a minute, 200 an hour; spend cap; estimated cost on the log line), stores nothing, logs no words (F338). Retro's real voice for short lines: ElevenLabs, key and voice from the server's environment only. The app never uses the phone's own voice; a line with no audio is shown silently.
```json
{ "lines": ["first, where are you based?", "take your time."], "fixed": true }
```
→ 200 `{ "format": "mp3", "clips": [{ "audio": "<base64 mp3>" }, { "audio": null }] }`, one clip per line in order; `null` where that line could not be voiced. `lines` 1–16, each 1–300 units after trimming, no control characters. `fixed: true` marks lines that are the same for everyone (the questions, Retro's stock lines): the server may keep their audio in memory; a reflection is sent without it and is never kept, except the reflect door's own neutral lines, which the server keeps whatever the flag says. The provider gets 3.5 s per line; the app shows the words after 2.5 s. No voice configured, or every line failing: `upstream_unavailable`.

`POST /v2/onboarding/complete` — idempotent, bucket `write`, no model call (BE2.2b)
```json
{}
```
→ `200 { "success": true, "data": { "access": { "state": "member" } } }`. Called when ON-13 first appears (after the paywall, whatever was chosen). `approved` → `member`; `member`/`staff` unchanged (same 200); `waitlisted` → `invite_required` (the gate's normal answer).

---

## 4. The questions (ON-3–9, ON-10's warm question)

The founder's set of 2 Nov: 9 + `this.week`, in §1's approved order (`yesterday` before `people`; `this.week` stays on getting ready). `on.your.mind` keeps "what's been taking up most of your head lately?". Retired keys stay accepted for old builds and outbox rows; their existing question lines and answers compose after all approved blocks, in the retired order. No existing answers are deleted or re-composed by this change.

`POST /v2/onboarding/answers` — `Idempotency-Key: <clientEntryId>`, bucket `write`, no model call (BE2.2b). Goes through the outbox (PL3.3a): every answer is a write, and none may be lost.
```json
{ "questionKey": "name.place", "text": "sam, in london.", "given": "voice", "clientEntryId": "b1f0c6a2-4c1e-4a57-9d34-0f8f6f2e1a01", "createdAt": "2026-10-21T13:02:11.410Z" }
```
→ `201 { "answer": Answer }`; a repeat with the same key → `200` with the same answer; the same key with a different body → `409 idempotency_mismatch`.
- Validation: `questionKey` one of §1's list (not `unknown`; an unknown key is `invalid_request`); `text` 0–8,000 characters after trimming (`""` only with `given: "skipped"`); `createdAt` not more than 5 minutes ahead, not older than 90 days (today the age is checked on every send, a repeat of a stored answer included; refusing only a new row is a follow-up).
- Answering the same question again makes a new answer; the recap shows the latest per key; the brain reads both (like entries).
- Stored as one `raw_content` row per answer (`content_type 'onboarding_answer'`, stored `completed`, never ingested on its own) and re-composed into one `onboarding_profile` row (the latest answer per key, as question line + answer; BE2.2b.min). Nothing is ingested while answering: `complete` stores the profile, then moves `approved → member`, and the one call that moved the person hands the newest profile row to ingest (BE.ingest-on-complete). Older profile rows are marked `completed` as newer ones are composed (whichever order two compositions land in, only the newest stays `pending`; a composition is keyed and stamped by every latest answer it saw, skipped ones included, so skipping an answer makes a newer row that supersedes the one still carrying the skipped words), so the brain never waits on them. When every latest answer is skipped there is no profile to compose: no row is stored, any profile still pending from earlier words is marked `completed`, and `complete` hands nothing to ingest.

`GET /v2/onboarding/answers` → `200 { "answers": Answer[], "count": 9 }`: the latest answer per `questionKey`, in the order given; skipped ones are left out of `answers` and `count`. Feeds ON-13's setup recap ("what you told retro while setting up · 9 answers") and resuming onboarding after a relaunch (the first key with no answer).

`POST /v2/onboarding/goals` — bucket `expensive`, timeout 30 s, no retry, counted against the spend cap (BE2.1; agent §6.2, saves nothing)
```json
{}
```
The door builds `answersText` from the person's stored answers (the app never sends them again) →
```json
{ "goals": [ { "title": "raise the seed", "description": "closing the round before the new year.", "because": "you said it's what you think about at night.", "quote": "i want to close the round before christmas" } ] }
```
At most 5; `reasoning` is renamed `because`; `cost` and `dropped` are never passed. Saying yes to one creates a goal through contract 04 (`POST /v2/goals { title, description, fromOnboarding: true }`). Whether first run shows them at all is §13 Q6 (lean: not in first run; Goals shows them later).

**ON-8, your daily brief** (D7: off until you opt in, at a time you choose) doesn't add a door here: the switch is contract 02 §3's `PUT /v2/briefs/enabled`, and the time is contract 06's (BE6.2's per-user brief time). Until that door exists the app keeps the chosen time in the outbox (`brief.time`, held) and sends it once it does (PL3.3a).

*Left out:* `POST /onboarding/interpret` (the legacy Cook 0 "magic moments", §6.1). Nothing in the v2 brain reads its output. §13 Q1.

---

## 5. Connect and the knows-you meter (ON-6)

`GET /v2/sources?for=onboarding` — bucket `read` (BE2.10)
```json
{ "success": true, "data": { "sources": [
  { "id": "apple_calendar", "name": "calendar", "purpose": "so i know what your days hold", "kind": "onDevice", "state": "connected", "group": "onThisIphone" },
  { "id": "apple_health", "name": "health", "purpose": "how you sleep and move", "kind": "onDevice", "state": "available", "group": "onThisIphone" },
  { "id": "google", "name": "google", "purpose": "mail and docs you choose", "kind": "account", "state": "available", "group": "yourOtherApps" }
] } }
```
- The door reads the integration catalogue and the person's `integration_connections`; sources without a working connector are `hidden` and left out (GitHub today; Notion until D9 is built).
- `purpose` comes from the catalogue (one plain line, never the data it reads).

`POST /v2/sources/:id/connect` — `Idempotency-Key`, bucket `write` (BE2.10)
- `account` sources → `200 { "authUrl": "https://accounts.google.com/o/oauth2/v2/auth?…" }`. The app opens it in `ASWebAuthenticationSession`; the provider returns to the existing callback, which redirects to `retrospect://integration-connected?provider=google&status=connected` (unchanged, PL5.2 parses it). The door wraps `POST /integrations/:providerId/connect/start`.
- `onDevice` sources → body `{ "granted": true }` after iOS permission is granted → `200 { "source": Source }` (`state: "connected"`). Wraps `POST /integrations/:providerId/native-connected`. Reading the data itself goes through `POST /v2/sources/:id/batches` and the on-phone permission through `POST /v2/sources/:id/connected` (contract 06 §4).
- Errors: `not_found` (no such source, or hidden), `upstream_unavailable` (the provider's start failed), `invalid_request`.

`GET /v2/knows-you` — bucket `read`, no model call (BE2.3)
```json
{ "success": true, "data": { "level": "better", "connectedSources": 2, "answers": 7 } }
```
`level` is computed by the door from active connections and the person's answered questions (thresholds in one exported constant, §13 Q2: lean `little` below 1 source and 3 answers; `better` from there; `well` at 3+ sources and 7+ answers). The app re-reads it after each connect and each answer.

**As built (BE.knows-you):** `little` means fewer than 1 connected source **and** fewer than 3 answers; `better` starts at 1 source **or** 3 answers; `well` requires 3+ sources **and** 7+ answers. Catalogue sources with `connected` or `syncing` status count as connected; all other statuses are excluded. Answers count the caller's latest stored answer per recognised key, excluding skipped answers and text that is empty after trimming. Accepted retired keys (including `high.low`) count; the onboarding store drops unrecognised keys, so those do not count. The response is exactly `{ level, connectedSources, answers }`, with no model call.

---

## 6. Getting ready and the first episode (ON-10, ON-11, ON-13)

There is no job door in Beta 1 (CT.03-first): ON-10 reads the first episode's state from `GET /v2/podcasts` `upcoming` (contract 03 §2 and §7: `making` while the first episode is being made, `quietWeek` when it ended quiet, `none` before anything started). The app polls it every 3 s while ON-10 is on screen (10 s after a minute; stops when `upcoming` leaves `making` or the library's `hero` is the first episode), and stops when the screen leaves; the "episode ready" push covers the rest (§7). The later jobs door (create with `Idempotency-Key`, bucket `expensive`, spend cap; one first episode per person, never two) keeps its shapes and fixtures in contract 03 §7.

What starts it: nothing creates a job. `upcoming` is derived (BE.first-status): a member (`POST /v2/onboarding/complete`, §3) with no ready episode reads `making` until the first episode is ready or ended quiet, so a retried complete can never start a second first episode. The agent's onboarding advance (`POST /onboarding/advance`, behind BEA.5's lock) is nudged by the backend without the app waiting; `readiness.facts` is never passed to the app. In Beta 1 ON-10 shows one `making` state: no step, no estimate, no retry (`FirstRunStep` and `stepIndex` in §2 wait for the later jobs door).

`GET /v2/episodes/:id` → the episode (contract 03 defines it fully). ON-11 and ON-13 need:
```json
{ "success": true, "data": { "episode": {
  "id": "5f0e1d2c-3b4a-4596-8778-695a4b3c2d1e", "kind": "first", "title": "the week you started", "durationSeconds": 124,
  "audio": { "url": "https://<storage>/podcast-audio/…?token=…", "expiresAt": "2026-10-21T14:05:00.000Z" },
  "chapters": [ { "title": "where you are", "startSeconds": 0 }, { "title": "the first thing i noticed", "startSeconds": 31 } ],
  "transcript": [ { "text": "you started this week from london.", "startSeconds": 0 } ],
  "createdAt": "2026-10-21T13:05:00.000Z" } } }
```
`audio.url` is signed and expires in an hour (BEA.7); `chapters` may be `[]` until BE3.0; `transcript` lines carry `startSeconds` when measured (BE3.0), else they're omitted and the player reads without following.

---

## 7. Push (asked on ON-10; every later push)

`POST /v2/devices` — idempotent, bucket `write` (BE2.6)
```json
{ "token": "0000000000000000000000000000000000000000000000000000000000000001", "environment": "sandbox", "appVersion": "1.0 (42)" }
```
→ `200 { "success": true, "data": {} }` (the door kit always writes the envelope; treat any 2xx as done). A token registered to someone else moves to this person. The table is `devices` (migration 030), keyed by `(token, environment)`. Called on every launch once permission is granted (it refreshes `lastSeenAt`). Validation: hex, 64–200 characters; `environment` `sandbox | production`.

`DELETE /v2/devices/:token` → `200 { "success": true, "data": {} }` (on sign-out; idempotent, never `404`; it removes only the caller's own row, so another person's token is untouched and still `200`).

**Founder decision (21 Oct): every notification is custom-written for the person and the moment; no generic copy, including the first-run "episode ready" push.** The outside-the-app plan (contract 07) owns the writer and the delivery through a Notification Service Extension. First run only decides *when* its push is sent and *what it's about*; the words come from that writer. What passes through Apple stays content-free: the payload carries `mutable-content: 1`, a neutral fallback alert that is never shown when the extension succeeds, and a reference the extension uses to fetch the written text over HTTPS (contract 07 defines that door and the fallback rule).
```json
{ "aps": { "alert": { "title": "retrospect", "body": "something's ready for you." }, "mutable-content": 1, "sound": "default" }, "kind": "episode_ready", "id": "5f0e1d2c-3b4a-4596-8778-695a4b3c2d1e", "noteId": "6a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", "path": "retrospect://episode/5f0e1d2c-3b4a-4596-8778-695a4b3c2d1e" }
```
`kind`: `"episode_ready" | "brief_ready" | "unknown"` (closed list owned by contract 07); `noteId` is the written note the extension fetches. The fallback body is contract 07's to word; first run never adds a fixed string of its own.

---

## 8. The paywall and the entitlement (ON-12)

Purchases happen on the phone through RevenueCat (founder decision D6: **$19.99 a month; $199.99 a year with the first month free**). The app shows Apple's localized prices from the store, never typed-in ones. The server mirrors the result from RevenueCat's webhook.

`GET /v2/entitlement` — bucket `read` (BE2.8b); `?refresh=true` right after a purchase or restore asks RevenueCat directly (bucket `write`)
```json
{ "success": true, "data": { "active": true, "productId": "retro.yearly", "inTrial": true, "expiresAt": "2026-11-21T13:02:11.410Z", "willRenew": true, "environment": "production" } }
```
No entitlement → `{ "active": false }`. **Fail closed:** if RevenueCat can't be reached and the mirror says inactive, the answer is inactive. Sandbox purchases report `environment: "sandbox"` and never count as active against a production backend (TestFlight purchases are sandbox: the beta backend accepts sandbox, production refuses it; BE2.8a).

`POST /public/revenuecat/webhook` is server-to-server only (RevenueCat → backend; not called by the app).

Product ids (`retro.monthly`, `retro.yearly`) are the founder's App Store Connect ids; the app reads the current offering and never hard-codes a price.

---

## 9. Errors per door

| Door | Codes it can return (contract 00 §2 plus this file) |
|---|---|
| `GET /public/invites/:code` | `rate_limited` |
| `POST /v2/invites/check` | `invite_invalid`, `invite_used`, `invite_expired`, `rate_limited`, `invalid_request`, `unauthenticated`, `suspended` |
| `POST /v2/invites/redeem` | as check, plus `idempotency_mismatch` |
| `POST /v2/onboarding/complete` | `invite_required`, `unauthenticated` |
| `POST /v2/onboarding/answers` | `invalid_request`, `idempotency_mismatch`, `invite_required`, `rate_limited` |
| `POST /v2/onboarding/reflect` | `invalid_request`, `invite_required`, `rate_limited`, `spend_limited` |
| `POST /v2/onboarding/next-turn` | `not_found` (switched off here or in the brain), `invalid_request`, `invite_required`, `rate_limited`, `spend_limited`, `upstream_timeout`, `upstream_unavailable` |
| `POST /v2/voice/speak` | `invalid_request`, `invite_required`, `rate_limited`, `spend_limited`, `upstream_unavailable` |
| `GET /v2/onboarding/dreaming` | `invite_required`, `upstream_timeout`, `upstream_unavailable`, `rate_limited` |
| `GET /v2/onboarding/answers` | `invite_required` |
| `POST /v2/onboarding/goals` | `spend_limited`, `upstream_timeout`, `upstream_unavailable`, `rate_limited` |
| `GET /v2/sources`, `POST /v2/sources/:id/connect` | `not_found`, `upstream_unavailable`, `invalid_request`, `idempotency_mismatch` |
| `GET /v2/knows-you` | `upstream_unavailable` |
| the later jobs door (create) | `spend_limited`, `upstream_unavailable`, `rate_limited`, `idempotency_mismatch` (not in Beta 1) |
| the later jobs door (status) | `not_found` (another person's job), `upstream_unavailable` (not in Beta 1) |
| `GET /v2/episodes/:id` | `not_found`, `upstream_unavailable` |
| `POST /v2/devices`, `DELETE /v2/devices/:token` | `invalid_request` |
| `GET /v2/entitlement` | none of its own: with `refresh=true` and RevenueCat down, it answers from the mirror (fail closed) and logs `entitlement.refresh.failed` |
| every door | `unauthenticated`, `session_revoked`, `update_required`, `internal` |

---

## 10. Limits and idempotency (one table)

| Door | Bucket | Idempotent | Spend cap | Agent call |
|---|---|---|---|---|
| preview | public 30/min/IP | read | no | no |
| check | inviteCheck 20/10 min/user, 60/10 min/IP | read | no | no |
| redeem | BE0.12: 5/10 min/user and IP | `Idempotency-Key` + per-redeemer | no | no |
| onboarding/complete | write | by state | no | no |
| answers (POST) | write | `clientEntryId` | no | no (ingest handed off) |
| onboarding/reflect | voice | yes (stores nothing) | yes | yes (one small model call; a neutral line without it) |
| onboarding/next-turn | voice | by `turnId` (the brain keeps an answer once) | yes | yes (one model call, counted by the brain) |
| voice/speak | voice (own bucket) | yes (stores nothing; fixed lines kept in memory) | yes (estimated per character) | no (ElevenLabs text to speech) |
| answers (GET), knows-you, sources (GET), podcasts (GET, `upcoming`), episode (GET), entitlement (GET) | read | read | no | readiness / summary only |
| goals | expensive | no (saves nothing) | yes | yes (one model call) |
| sources connect | write | key | no | no |
| the later jobs door (create) | expensive | one queued or running per person | yes | yes (the whole episode) — not in Beta 1 |
| devices | write | by `(token, environment)` | no | no |

---

## 11. Enums: closed lists, decoded with `unknown`

`InviteKind`, `Level`, `FirstRunStep`, `Given`, `QuestionKey`, `SourceState`, `SourceKind`, `Source.group`, `Job.kind`, `Job.failed.code`, `check.reason`, `Entitlement.productId`, `Entitlement.environment`, push `kind`. The door logs any value outside a list (`contract.unknownEnum` with the enum's name, never the value when it could be content).

---

## 12. What the brain and backend must add (bytes)

| Need | Byte | Repo |
|---|---|---|
| Ticket preview and check, invite serial, idempotent redeem for the redeemer | BE2.0a, BE2.0b | backend |
| Google sign-in | BE2.4 | backend |
| `onboarding_answer` in the "sent by the person" set | BE2.2a | agent |
| Answers doors and `onboarding/complete` | BE2.2b | backend |
| `GET /understanding/:userId/summary` | BE2.3a | agent |
| Knows-you door | BE2.3b | backend |
| Sources doors over the existing integration routes | BE2.10 | backend |
| Onboarding goals door | BE2.1 | backend |
| `podcast_jobs` table, runner and first-kind wiring | BE2.5a1, BE2.5a2 | agent |
| Episode job and episode doors | BE2.5b | backend |
| Devices; the APNs sender; the "first episode ready" push | BE2.6, BE2.7a, BE2.7b | backend |
| Entitlement mirror and door | BE2.8a, BE2.8b | backend |
| Notion (only if D9 says so) | BE2.9a–d | agent + backend |
| Already planned elsewhere and needed here: spend counted (BEA.4), one first pass at a time (BEA.5), signed audio (BEA.7), quiet weeks aren't errors (BEA.8), refresh tokens (BE0.4), invites (BE0.12), version floor (BE0.10) | — | — |

---

## 13. Founder decisions this contract needs (work goes ahead on the lean)

1. **The "magic moments" step.** Lean: leave the legacy `interpret` call out of first run. If you want one "moment" line on ON-10 or ON-11, BE2.1 adds the door and the getting-ready card gains one line.
2. **Knows-you thresholds — decided on the lean (BE.knows-you).** `little` until 1 source or 3 answers; `better` from there; `well` at 3+ sources and 7+ answers. The meter tops out at `better` until sources connect. The words are on the meter; the numbers are yours.
3. **A quiet first episode.** When there isn't enough to say anything true yet, ON-10 ends in `quiet`. Lean copy: "i don't have enough to make it true yet. keep talking; it all goes in." and ON-11 is skipped (straight to the paywall without the paused player, or to ON-13: lean ON-13, no paywall until there's something to hear).
4. **The paid gate.** Lean: no door refuses reading; new episodes and briefs stop when the free period ends, with a new `subscription_required` (402) on the later jobs door (kind weekly, later) and brief generation. First run itself is never gated.
5. **Push timing.** Lean: ask on ON-10 while waiting, with Apple's prompt only after the person taps "tell me"; the ask promises what the founder decided (every note is written for you, never a generic ping). The notes themselves are contract 07's.
6. **Goals in onboarding.** Lean: not in first run; the candidates appear later as Goals' question cards (contract 04).
7. **Which questions:** the founder's set of 2 Nov: 9 + `this.week`, in §1's approved order. `high.low`, `how.straight`, and `reading.watching` are retired (accepted, never asked, composed last); `yesterday` is asked for everyone. **One model-written follow-up per answer** (lean: no follow-ups in the first build; they add a model call and a wait to every answer).
8. **Inviter's name before sign-in** (§2.1). Lean: yes, only for a live code, exactly like the link page.
9. **The ticket's number** (`serial`). Lean: the invite's place in the order invites were made, printed "no. 0412". Alternatives: your member number (only known after the tear), or no number.
10. **Who a founder invite is "from".** Lean: your first name, since you send it personally. Review invites (App Review) print "an invitation" with no name.

## 14. Fixtures

`fixtures/01/` (invented, obviously fake content; responses are full envelopes, requests are bodies):
- invite: `invite.preview.live.json`, `invite.preview.notlive.json`, `invite.check.request.json`, `invite.check.usable.json`, `invite.check.yours.json`, `invite.check.alreadyin.json`, `invite.redeem.request.json`, `invite.redeem.response.json`
- launch: `onboarding.complete.response.json`
- answers: `answer.create.request.json`, `answer.create.request.skipped.json`, `answer.create.response.json`, `answers.list.json`, `answers.list.empty.json`, `question.keys.json` (the approved `QuestionKey` list in the asking order; the backend test holds it equal to `QUESTION_KEYS`, the app reads it), `question.keys.retired.json` (the retired keys, accepted but never asked and composed last; held equal to `RETIRED_QUESTION_KEYS` for the app's fence)
- goals: `goals.candidates.json`, `goals.candidates.empty.json`
- sources: `sources.list.json`, `sources.list.minimal.json`, `source.connect.account.json`, `source.connect.ondevice.request.json`, `source.connect.ondevice.response.json`
- knows-you: `knows-you.little.json`, `knows-you.better.json`, `knows-you.well.json`
- jobs: `job.create.request.json`, `job.reading.json`, `job.writing.json`, `job.voicing.json`, `job.ready.json`, `job.quiet.json`, `job.failed.json`, `job.first.none.json`, `episode.first.json`, `episode.first.minimal.json`
- push: `device.register.request.json`, `push.episode-ready.json`
- entitlement: `entitlement.active-trial.json`, `entitlement.active-monthly.json`, `entitlement.inactive.json`
- errors (01's doors): `error.invite_invalid.json`, `error.invite_used.json`, `error.invite_expired.json`, `error.invite_required.json`, `error.rate_limited.json`, `error.spend_limited.json`, `error.upstream_unavailable.json`, `error.upstream_timeout.json`, `error.not_found.json`, `error.invalid_request.json`, `error.idempotency_mismatch.json`, `error.unauthenticated.json`, `error.update_required.json`, `error.internal.json`
