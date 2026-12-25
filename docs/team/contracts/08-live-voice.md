# Contract 08 · Live voice

One real-time spoken conversation with Retro, opened from the app. Built on contract 00. Status: **the server half is built and off for everyone; the app does not call it yet**.

## 1. Opening a session: `POST /v2/voice/live`

The phone makes a WebRTC offer and sends it here. The server passes it to OpenAI with our key and sends back OpenAI's answer. The audio then runs straight between the phone and OpenAI. The key never reaches the phone.

```json
{ "sdp": "v=0\r\n…" }
```
- `sdp` is required: an audio offer, 32,000 characters at most. Any other field is refused with `invalid_request`. The app cannot send the model, the voice or the instructions.

→
```json
{ "sessionId": "live_123", "engine": "gpt-live", "sdp": "v=0\r\n…", "maxSeconds": 600 }
```
- `sdp`: the answer the phone finishes the connection with.
- `engine`: `gpt-live | realtime`. The two send different events over the data channel, so the app must read this.
- `sessionId`: OpenAI's id for the session. The app sends it back to us in later steps and never shows it.
- `maxSeconds`: the app ends the session by then.

Errors, as contract 00 writes them:

| Code | When |
|---|---|
| `not_found` | live voice is off for this person; the app shows no live voice at all |
| `invalid_request` | the offer is missing, too long, has no audio, or came with extra fields |
| `rate_limited` | more than 4 a minute or 20 an hour |
| `spend_limited` | the person has reached today's cap |
| `upstream_timeout` | OpenAI took longer than 8 seconds |
| `upstream_unavailable` | neither engine opened, or the server has no key |

## 2. Which engine

GPT-Live is tried first and OpenAI Realtime second. A refusal, a dropped connection or an answer we cannot read moves on to Realtime. A timeout does not: GPT-Live may have opened a session we never heard about, and a second one would be paid for beside it.

## 3. The switch

| Setting | Effect |
|---|---|
| neither set | off for everyone (the default) |
| `LIVE_VOICE_USERS=<id>,<id>` | on for those people only |
| `LIVE_VOICE=true` | on for everyone past the invite gate |

Optional: `LIVE_VOICE_MODEL` (`gpt-live-1.2`), `LIVE_VOICE_FALLBACK_MODEL` (`gpt-realtime-2.1`), `LIVE_VOICE_NAME` (`marin`). It uses the existing `OPENAI_API_KEY`.

## 4. Privacy and money

- We store nothing: no audio, no transcript, no session id. GPT-Live is asked not to store the session. OpenAI does receive the person's live voice, so the consent screen and the App Store privacy answers must say so **before anyone but a named tester has this**.
- Logs hold the door, the time taken and the estimated cost. They never hold the offer (it contains the phone's network addresses), the answer, the session id or OpenAI's words.
- The full ten minutes are counted against the daily cap when a session opens: $0.50 for GPT-Live, and a rough $2.00 for Realtime.

## 5. Not true yet

- No request has been sent to the real OpenAI API. The shapes come from its documentation, read on 24 December 2026.
- **The server does not end a session at `maxSeconds`.** Only the app would. Keep the switch on named testers until the server does it.
- Retro knows nothing about the person in this session, and is told to say so.

## 6. Removing it

Delete `backend/src/live/`, `backend/src/doors/groups/live.ts`, `backend/tests/voice-live.test.ts`, this page and `fixtures/08/`, then the lines that name them in `app.ts`, `doors/groups/`, `doors/limits.ts`, `utils/config.ts` and the test support, and run `npm run gen:ids`. There is no migration and no stored data.
