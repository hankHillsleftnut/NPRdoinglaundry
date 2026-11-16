# Contract 02 · The journal

The first full slice: JR-1 (the journal thread, where you send things into your bank, with today's brief on top), JR-2 (today's brief), JR-3 (all entries, in the drawer) and JR-4 (one entry, what Retro took, "not right"). Built on contract 00. Status: **draft for the founder's review**. Every agent field below was read from the agent's code on 21 Oct (`../reference/agent-api-reference.md` §1–§4, §9.3, §10); where the agent can't give what the screen needs, the byte that fixes it is named.

## 1. Shared types

```ts
// A reference to something Retro used or can show. The door maps the agent's kinds onto these.
type SourceRef = {
  kind: "entry" | "fact" | "answer" | "pattern" | "saved" | "turn";   // agent: item→entry, said_today→turn
  id: string;                                                         // UUID (BE1.0 replaces said_today timestamps)
  label?: string;                                                     // a short plain line, when the door can give one cheaply
};

// A Turn type is not needed yet: a conversation reply is `{ text, intent, used: SourceRef[] }` (§2); its `used` kinds map the same way.
```

## 2. The journal thread: sending into your bank

**Founder, 21 Oct:** the journal isn't a conversation with Retro yet. You send things into your bank (thoughts, journal entries, voice notes); Retro acknowledges with a short canned line chosen on the phone. No model call, no streaming. A real conversation is v2 and will be rethought.

`GET /v2/entries/today` → `{ "date": "2026-10-21", "entries": Entry[] }` (the user's local day, oldest first).

`POST /v2/entries` — idempotent (`Idempotency-Key: <clientEntryId>`, required and equal to the body's `clientEntryId`, compared lowercased; else `invalid_request`)
```json
{ "text": "dentist at 3 today, dreading it", "kind": "typed", "clientEntryId": "<uuid>", "createdAt": "2026-10-21T13:02:11.410Z" }
```
→ `201 { "entry": Entry }` for a new entry; repeating the key returns the same entry with `200` (the stored row, no second read). The same key with a different **body** → `409 idempotency_mismatch`, where "body" means `kind` and the trimmed `text`: `createdAt` is not part of it, so a retry whose clock the server corrected is still a replay (BE1.1). `text` is 1–20,000 UTF-16 code units after trimming; `kind` is `typed | voice`; `createdAt` is ISO 8601 UTC with a `Z` (an offset is `invalid_request`). There is no lower bound on `createdAt` (an old offline entry is never thrown away); one more than 5 minutes ahead of the server is stored as the server's now, and the returned `entry.createdAt`/`day` say so (the app overwrites its own). "Today" and `day` are in the zone of `X-Time-Zone`, which the server remembers on the person; without one, the remembered zone, else UTC.

**The acknowledgement** is not from the server. The app shows one short line from a fixed set after each send (copy to be written with the founder, lowercase, in Retro's voice, never pretending to have understood: for example "got it." / "saved." / "it's in."), picked so the same line doesn't repeat twice in a row. Offline, the line waits until the entry is actually sent; until then your bubble shows "waiting to send".

**Writing to Retro: `POST /v2/conversation`** (BE.conversation) — what you write reaches Retro once, and you get its reply. **Founder, 2 Nov:** "Yes, all at once." The reply arrives whole and blurs in; no streaming for now.

`Idempotency-Key: <clientTurnId>` is required and equal to the body's `clientTurnId` (compared lowercased; else `invalid_request`). The body is strict (no `userId`; the person is the token's):
```json
{ "text": "dentist went fine, but why am i still dreading things like this?", "clientTurnId": "<uuid>", "createdAt": "2026-10-21T15:40:02.118Z" }
```
`text` is 1–4,000 UTF-16 code units after trimming; `createdAt` is ISO 8601 UTC with a `Z` and is not part of the idempotency fingerprint. Bucket `expensive`. Optional `entryId` (a uuid, 1P review H1): the server id of the journal entry these words are (Retro's reply to a typed entry). The brain then uses that entry instead of saving a copy and stamps the turns with it, so `DELETE /v2/entries/:id` removes the words, Retro's reply (here and in the brain) and what was learned from them; an id that isn't the person's entry is refused and nothing is written. Not part of the fingerprint.

→ `200 { "reply": { "text": string, "intent": "fyi" | "question" | "correction" | "chat", "used": SourceRef[] } }`. `text: ""` is a valid **silent** reply (Retro may say nothing). `used` is what the reply rests on, through §1's SourceRef rules (`item`→`entry`, `said_today`→`turn`; a kind the contract has no name for is dropped, never passed raw). The sentences Retro's own check removed (`cut`) never leave the server. Fixtures: `conversation.request.json`, `conversation.response.json`, `conversation.response.silent.json`.

**Exactly once per (person, `clientTurnId`).** The brain is not idempotent, so the server is, for 48 hours (it keeps a hash of the text and the reply, never the text):
- a new key calls the brain once and stores the reply; repeating the key returns that same reply with `200` and no second call;
- the same key with different (trimmed) `text` → `409 idempotency_mismatch`, no call;
- the same key while the first send is still in flight (under 75 s) → `504 upstream_timeout` with `retryAfterSeconds`; keep the message queued and retry after it;
- the same key after a timeout or lost answer: the server first looks in the shared database for the words having landed. If they did, it answers the reply that followed them (or the silent reply) without calling the brain again; if not, it calls the brain once more;
- a send the brain refused before saving anything (spend cap, a bad request, no connection and nothing saved) is forgotten, so the retry is a fresh send; the spend cap answers `429 spend_limited`.

Errors: `invalid_request`, `idempotency_mismatch`, `spend_limited`, `rate_limited`, `upstream_timeout`, `upstream_unavailable`, `internal` (plus the usual `unauthenticated`, `invite_required`, `suspended`).

*Deferred to v2:* `POST /v2/conversation/stream` (streamed reply). Streaming tokens would show sentences the guard later removes, so it waits for a brain change that streams only the sentences that passed.

## 2b. Threads: the journal as message threads (changes 6 and 36, F120 and F137; migration 041)

**Founder, 14 Nov (F137):** the main screen is one endless thread; the server cuts it into topics. Your words stay in your bank once (an entry); Retro's replies are stored as Retro's messages in the thread, never as entries, so they are never read back as facts about you. Order is the server's: each thread hands out positions 1, 2, 3; a stored thread never reshuffles. Times are shown, never sorted on.

**Message** (one bubble or reply):
```json
{ "id": "<uuid>", "threadId": "<uuid>", "position": 3, "role": "person" | "retro",
  "kind": "typed" | "voice" | "link" | "conversation" | "imported" | "shared",   // person only
  "text": "…", "url": "https://…",                                               // url: link kind only
  "createdAt": "2026-11-14T09:01:00.000Z", "day": "2026-11-14",
  "reading": "waiting" | "reading" | "read" | "failed",                          // person only
  "replyState": "none" | "pending" | "done" | "silent",                          // person only
  "clientSeq": 2,                                                                // person, when sent
  "entryId": "<uuid>",                                                           // person only: the entry behind it (for `DELETE /v2/entries/:id`)
  "replyTo": "<uuid>", "intent": "fyi" | "question" | "correction" | "chat", "used": SourceRef[] }   // retro only
```
**Thread break** (how a thread began): `{ "reason": "first" | "gap" | "topic" | "manual" | "share" | "legacy", "at": ISO | null }`. The app draws a quiet divider with a short label before the first message of a thread that began by `gap` or `topic`.

**Sending.** Body (strict; no `userId`): `{ "clientMessageId": "<uuid>", "kind": "typed" | "voice" | "link", "text": "…", "url": "https://…", "createdAt": ISO-Z, "clientSeq": 1 }`. Typed and voice carry `text` (a voice note's transcript), 1–20,000 UTF-16 units after trimming, and no `url`. A link carries `url` (http or https, ≤ 2,048) and an optional `text` note; it is a placeholder (stored, nothing fetched yet). `Idempotency-Key` is required and equal to `clientMessageId`. `createdAt` more than 5 minutes ahead is stored as the server's now. Bucket `write`.
- `POST /v2/journal/messages`: the endless journal. The server puts the message in the thread of your latest message (Retro's late reply never moves it), or starts a new thread when it breaks: a gap of 6 hours or more since that thread's last message (by the moments people wrote them), or a clear change of topic (an embedding gate, then one small-model check; never on a message under 4 words, never on a link). A new thread made by a break takes the message's id as its id, so a retry can never make two.
- `POST /v2/threads/:id/messages`: into a named thread: the side list's "new thread" (the phone makes the id; the first message creates it, `reason: manual`) or an older thread. Never breaks. Another person's thread id is `404`.

→ `201 { "message": Message, "thread": { "id", "startsThread": bool, "break": ThreadBreak } }`; the same id again → `200` with the same message, thread and position (break detection is not asked twice); the same id with other words, or the same id into another thread → `409 idempotency_mismatch`; a deleted message or thread → `404 not_found` (drop the send).

**Reading.**
- `GET /v2/threads?cursor&limit` → `{ "threads": [{ "id", "title"?, "preview"?, "lastActivityAt", "messageCount", "origin": "journal" | "share" | "legacy", "legacy": bool, "break": ThreadBreak }], "nextCursor": string | null }`. Newest activity first; 50 a page (max 100). Entries sent before threads appear as one-message threads under their own id (`legacy: true`).
- `GET /v2/threads/:id?before&limit` → `{ "thread": ThreadSummary, "messages": Message[] }`: the newest `limit` (default and max 100) before position `before`, oldest first. Another person's, a deleted or a missing id → `404 not_found`.

**Retro's reply.** `POST /v2/threads/:id/messages/:mid/reply`, no body (`Idempotency-Key`, when sent, must equal `:mid`). Bucket `expensive`. The server reads your stored words and asks the brain once, telling it the entry (so it saves no second copy) and the thread (it reads the thread's earlier turns, each marked as yours or Retro's). → `200 { "reply": Message | null }` (`null`: Retro chose to say nothing). The reply takes the next position in the thread. The same ask again returns the stored reply with no second call; while one is in flight (under 75 s) → `504 upstream_timeout` with `retryAfterSeconds`; after a lost answer the server first looks for the reply by the entry's id; the spend cap → `429 spend_limited` (asking again later calls again). Ask after a send confirms with `replyState: none`, and again when the thread is opened.

A reply's `used` names an earlier message of yours by its entry (`{ "kind": "entry", "id": <the entry id> }`). Deleting that entry (`DELETE /v2/entries/:id`) removes every reply that quoted it, not only the one that answered it. A reply is never marked silent while Retro may still be writing it: until then the ask answers `upstream_timeout` with `retryAfterSeconds`.

Before the server's database has threads (migration 041 not yet applied), every thread door answers `502 upstream_unavailable`: keep the send queued and fall back to `POST /v2/entries`.

Errors: `invalid_request`, `idempotency_mismatch`, `not_found`, `spend_limited`, `rate_limited`, `upstream_timeout`, `upstream_unavailable`, `internal` (plus `unauthenticated`, `invite_required`, `suspended`). Old builds keep `POST /v2/entries` and `POST /v2/conversation`; an entry sent the old way appears as a one-message thread.

## 3. Today's brief

```ts
type Brief = {
  id: string;
  date: string;                          // YYYY-MM-DD, the user's local day
  kind: "brief" | "quiet";
  parts: Array<{                          // what's spoken, in order
    text: string;
    why?: string;                         // "here for your goal: …" (v1 items with a why)
    sources: SourceRef[];
    startSeconds?: number;                // when brief audio exists (BE1.3b)
  }>;
  audio?: { url: string; expiresAt: string; durationSeconds: number };   // signed, private (BEA.7, BE1.3b)
  createdAt: string;
};
```
- **Mapping from the agent** (`daily_briefs`): v1 rows → one part per item (`text`, `why`, `sources` from `sourceRef.raw_content_id`). v2 rows → the spoken brief is `through_line`, split into parts at paragraph breaks; the v2 `items` are bookkeeping and are **never** shown (they contain the bare words "pattern" or "answer"). `kind: "quiet"` keeps the agent's line ("nothing new since your last brief. i'll keep listening.").
- `audio` is absent until BE1.3b ships (briefs have no audio today) and absent on quiet days.

`GET /v2/briefs/latest` → `{ "brief": Brief | null, "enabled": true }` (`enabled` is the user's brief switch; **on by default for Beta 1 testers, founder 22 Oct**, migration 026: a new person starts switched on and everyone who existed before was switched on once; `PUT /v2/briefs/enabled { enabled: false }` switches it off and it stays off).
`GET /v2/briefs?cursor=<opaque>&limit=20` → `{ "briefs": Brief[], "nextCursor": "…" | null }`, newest first (no audio in the list).
`PUT /v2/briefs/enabled` `{ "enabled": true }` → `{ "enabled": true }`.

## 4. Guesses (the guess cards)

```ts
type Guess = {
  id: string;
  question: string;                      // always a question
  framework: { name: string; source?: string; wonders?: string };
  rationale?: string;
  status: "offered" | "confirmed" | "declined" | "expired";
  restsOn: Array<SourceRef & { text: string }>;   // the door resolves each {kind,id} to text (the agent gives ids only)
};
```
`GET /v2/guesses` → `{ "guesses": Guess[], "speaking": true }`, newest first. `speaking` is the founder's master dial (`product_dials.hypotheses.speak`, off today; decision D11); when false, `guesses` is `[]`.
`POST /v2/guesses/:id` `{ "verdict": "yes" | "no" }` → `{ "status": "confirmed" | "declined" }`. Idempotent: answering an already-answered guess returns its stored status (the agent 404s on a repeat; the door reads state first).
`GET /v2/guesses/:id/why` → `Guess`.

## 5. Entries

```ts
type Entry = {
  id: string;                             // raw_content.id
  kind: "typed" | "voice" | "conversation" | "imported" | "shared";   // from content_type (text_entry, journal_entry, manual_journal, note → typed; voice_recording, voice_journal → voice; conversation → conversation; shared_link → shared; everything else the person sent → imported; exhaustive, default imported)
  text: string;
  createdAt: string;
  day: string;                            // YYYY-MM-DD local
  reading: "waiting" | "reading" | "read" | "failed";      // processing_status pending | processing | completed | failed
  clientEntryId?: string;                 // the app's Entry.id when it sent one (the outbox key)
  title?: string;                         // J.titles: a 2 to 5 word title once one is written (1 to 80 characters); absent until then, and the app shows the first words cut at a whole word
};
```
Only the person's own words are listed (the "sent by the person" set in the agent's planner: `text_entry, journal_entry, voice_recording, voice_journal, conversation, manual_journal, link, shared_link, reference, note`), never records, mail or third-party items. `video_entry` (the old app's video notes) is not in that set, so old video entries never appear; new ones are sent as `voice` (Beta 1). `today` lists at most 200; older ones stay in the drawer.
`GET /v2/entries?cursor=&limit=50&q=` → `{ "entries": Entry[], "nextCursor": … }`, newest first. `cursor` is opaque (the app never reads inside it); a full page carries the cursor of its last entry and a short page has `nextCursor: null`, so the page after the last full one may be empty, which is also the end. `limit` 1–100 (default 50); a cursor that doesn't decode, or a `limit`/`q` out of shape, is `invalid_request` and the app starts from the first page. `q` (1–100 characters) searches the person's own entries only, case-insensitively, with `%`, `_` and `\` taken literally (matched words come back as ranges for highlighting: `matches: [{ start, length }]`, every occurrence, counted in **UTF-16 code units** of `text`, the unit Swift's `NSRange` and JavaScript strings share; fixture `entries.search.astral.json` has a surrogate pair before the match).
`GET /v2/entries/:id` → `{ "entry": Entry }`; another person's entry, a record of your own, or an id that isn't there is `not_found` (never 403).
`PATCH /v2/entries/:id` `{ "text": "…" }` → `{ "entry": Entry }` (editing re-sends it for reading: "retro is reading it again"). **BE1.5b, after Beta 1.**
`DELETE /v2/entries/:id` → `{ "deleted": true }`; deleting removes everything taken from it (the founder's rule K7): the door checks the entry is the caller's own (another person's entry, a record of yours, or an id that isn't there is `not_found`, never 403), remembers the send as deleted, then the brain forgets the entry and what it learned from it in one transaction. If the brain can't finish, the entry is still there and the same call again finishes it (`upstream_unavailable`, `upstream_timeout`); a 30 s `upstream_timeout` does not say the brain stopped (it may finish), so the app repeats the delete. A brain that can't be reached at all is `upstream_unavailable`, never `not_found`. A late replay of a deleted entry's original send (`POST /v2/entries`, same `clientEntryId`) is `not_found`, so the outbox drops it and the entry never comes back. No `Idempotency-Key`; a repeat delete is the same delete: the door remembers the id it deleted (even for an entry with no `clientEntryId`), so the repeat after a success the phone never heard answers `200 { deleted: true }` too, for 90 days. After that, or for an id that was never the person's, `not_found`; the app treats `not_found` on a delete as gone. The old `DELETE /content/:id` writes the same tombstone. Errors: `not_found`, `upstream_unavailable`, `upstream_timeout`.

## 6. What Retro took, and "not right"

`GET /v2/entries/:id/took` → 
```json
{ "items": [ { "kind": "fact", "id": "…", "text": "you're training for a half marathon", "sureness": "fairly sure" } ], "reading": "read" }
```
`items` are in the order Retro took them. `sureness`: `just a hunch | fairly sure | very sure` from the agent's confidence (thresholds in the contract fixtures: < 0.5, < 0.8, ≥ 0.8; founder to confirm the words). `items` is `[]` with `reading: "waiting"` when nothing has been read yet ("nothing taken yet" fills in on its own).
This door has only two readings: `read` and `waiting`; a failed or still-reading entry is `waiting` with no items.

`POST /v2/corrections` `{ "text": "i stopped running in september", "about": { "kind": "fact" | "answer" | "pattern", "id": "…" } }` (`text` 1-2,000 after trim; `about` optional: present when "not right" is tapped on a specific item) → one of:
```json
{ "outcome": "applied", "target": { "kind": "fact", "id": "…", "text": "…" }, "retired": 3, "echo": "got it. i'll stop saying \"training for the half marathon\", and 2 things built on it." }
{ "outcome": "confirm", "candidates": [ { "kind": "answer", "id": "…", "text": "…" } ] }   // most likely first
{ "outcome": "askOwnWords", "target": { … }, "quote": "i am going to run the half in march", "writtenOn": "2026-09-02" }
{ "outcome": "notACorrection" }
```
With `about`, the door never lets the model apply a correction to a claim other than the one the person tapped, and never picks `wrong` vs `changed` for them: it checks the claim is theirs and still believed (else `not_found`), calls no model, and answers `confirm` with exactly that one claim; the app's one tap then sends confirm with the person's words as `note` (BE1.7; cost 0).
`POST /v2/corrections/confirm` `{ "kind": "fact" | "answer" | "pattern", "id": "…", "mode": "wrong" | "changed", "note": "…" }` (`note` optional, ≤ 2,000 UTF-16 code units after trim; `text` likewise) → `{ "outcome": "applied", "retired": 3, "target": { … }, "echo": "…" }` (the door adds `target` and `echo`, which the agent's confirm route omits, and checks ownership first: BEA.2). When what is asked for already holds (`changed` on a claim no longer believed; `wrong` on a claim the person already rejected) the door answers `applied` with `retired: 0` and the same `target`, without calling the brain: a retry after a lost response is a success, never a second application (its `echo` follows `retired: 0`, so it carries no "built on it" clause). A `wrong` on a claim that was only retired (an earlier `changed`, or the brain superseded or contradicted it) still reaches the brain once, so the rejection is recorded and the claim cannot come back; `retired` then counts what the brain retired, the claim itself included. `note` is trimmed; an empty note is not sent. `echo` is `got it. i'll stop saying "<text, ≤ 120>"`, plus `, and N thing(s) built on it` when `retired` > 1, then `.`.
Errors (contract 00 §2 envelope): `invalid_request`, `not_found` (another person's claim, or none), `spend_limited` (the brain's daily cap, `POST /v2/corrections` only), `rate_limited`, `upstream_timeout`, `upstream_unavailable`. `POST /v2/corrections` without `about` is never replayed automatically (no outbox, no retry on `upstream_timeout`): the brain may have finished applying after the door gave up, and a replay would run the model again over a changed set of claims and could retire a different one; the person retries by hand. Confirm is safe to replay: a repeat is `retired: 0`.

## 7. Decisions the founder makes for this contract

1. **Sureness words** (§6): "just a hunch / fairly sure / very sure", and their thresholds.
2. **A corrected claim** stays visible as "noted" (struck through) or disappears.
3. **Message state** (waiting to send, sent): shown on every message, or only the latest and unsent ones.
6. **The acknowledgement lines** Retro shows after you send something (§2).
4. ~~Brief audio~~: **decided 21 Oct, briefs are audio**; `audio` ships with BE1.3b.
5. **Guesses speaking** (D11): turn the `speak` dial on for the beta.

## 8. Fixtures

**List order, everywhere in this contract:** today's entries oldest first; the entries list, briefs and guesses newest first; brief parts in spoken order; what Retro took in the order it took them; correction candidates most likely first.


`fixtures/02/`: `entries.today.json`, `entries.today.empty.json`, `entry.create.request.json`, `entry.create.request.voice.json`, `entry.create.response.json`, `entry.create.response.minimal.json`, `entries.list.last.json`, `entries.search.empty.json`, `entries.search.astral.json`, `brief.latest.v1.json`, `brief.latest.v2.json`, `brief.latest.quiet.json`, `brief.latest.none.json`, `briefs.list.json`, `guesses.json`, `guesses.silent.json`, `guess.answer.json`, `entries.list.json`, `entries.list.titled.json`, `entries.search.json`, `entry.json`, `took.json`, `took.waiting.json`, `correction.applied.json`, `correction.confirm.json`, `correction.ask.json`, `correction.not.json`, `error.*.json` for each code the doors can return. Every response fixture is the full contract 00 envelope; request fixtures are the bare body. The app's tests map every file in the folder to a model and fail on an unmapped one.
