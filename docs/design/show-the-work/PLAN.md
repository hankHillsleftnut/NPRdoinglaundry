---
name: show-the-work
description: Plan and lo-fi options for showing how much Retro searched, read and explored; read before building any of it
---
# Show the work: let people see how much Retro did for them
Status: draft (lo-fi options waiting on his picks). HIGH PRIORITY (his words, below).
Owner: thread "Show how much work the agent did" · Updated: 13 Dec 2026, 12:05 PM PT
Source of truth: project-files show-the-work/PLAN.md (copied into the app repo at docs/design/show-the-work/PLAN.md, 13 Dec 2026)
Options page (animated): https://claude.ai/artifact/XGqywAV1wUD5gT9a2Ko4yc · source project-files show-the-work/index.html

## His words (13 Dec 2026, 11:56 AM PT, project chat)
> "Start a PR and market is pretty important. We need to do interactions that show off how much work your agent has done. How many sources it has searched, how much research it has done, how many things that it has explored. This can be image carousels, UI carousels, tags, sources, buttons, things that signify throughout the entire process how much information the agent is sorting for you. And this can be done in key interactions like when the podcast shows up, the real-time voice experience shows up, all that good stuff."
> "Do the PR for that, like, mark that as really important"
> "suggest a bunch of different interactions for that, for what that could look like, or suggest a plan for how you would approach it in a way where it would be most emotionally resonant to users."

## The eight lo-fi options (Proposed; sample content from the Eli Navarro demo persona)
Numbers on every mock add up from Eli's demo files: 23 notes about Bea + 26 Saturdays + 9 one-pager drafts + 1 book = 59 things read, 4 kept (the 4 prints in demo-persona/SESSIONS.md).

| # | Name | Moment | What happens |
|---|---|---|---|
| 1 | The sieve | Podcast arrives | Small cards of what Retro read pour in; most dim; 4 stay lit and fold into the new tile. "Went through 59 things ... Kept 4." |
| 2 | The source deck | Podcast arrives / opens | A fanned deck of the real sources behind the tile; swipe sideways to thumb through them. |
| 3 | The made-from line | Every tile | One quiet line of counted chips under the title ("23 notes about Bea · 26 Saturdays · 1 book"); tap opens "why this is here". |
| 4 | The live trail | Talking to Retro live | While Retro thinks, chips light up in the order it looks (one-pager drafts, February, calendar, the web); the one source used lands as a card after its sentence. |
| 5 | Margin marks | Reading a session | A blue mark beside each sentence that rests on data; tap shows what it rests on; the "how this was made" fold opens into the full list read vs kept. |
| 6 | While you slept | Morning | A timed work log of the night ("2:10 am lined up the 4 Saturdays you kept with what happened that morning"), then the episode. |
| 7 | The constellation cover | Cover art | One faint dot per thing read; the kept ones become glass beads joined by a thread. Unique per episode. |
| 8 | The found needle | First line of a session | A dense page of his own notes scans by; one sentence lifts out and becomes the opening quote, "1 of 23 notes". |

**Recommended (Claude's judgment, not tested):** 1 at podcast arrival, 4 in live voice, 5 inside sessions, with 3 as the quiet baseline everywhere else.

## How to make it emotionally resonant (Proposed rules)
1. **Count their life, not our machinery.** Units the person owns: notes, days, Saturdays, runs, conversations, books. Never tokens, model calls or "40 sites".
2. **Breadth, then the choice.** Show how much was gone through, then how little was kept. The keeping is the care.
3. **Always land on one found thing.** The count is setup; the payoff is one specific line from their life.
4. **Fill real waits with real work.** Live voice has a real pause before Retro answers; episodes are made overnight. Never add a wait to show work.
5. **Quiet by default, deep on tap.** The writing stays the spine (his session-container rule, interaction-approach/09-session-container.md).
6. **Every piece explains itself.** What it is, its date, why it is there (his 7 Dec rule).
7. **A way to say "not right" on every work display.** See research row 3.

## Honesty rules (Proposed; follows his "fake nothing" rule)
- Real numbers or none: counts come only from the brain's log of what it read for that piece. No log, no number.
- Nothing animates that didn't happen: a trail chip lights only when that search ran.
- Demo numbers must add up from the demo's own files.
- Private sources show kind and count, not content, until opened.

## Verified facts (app repo, 13 Dec 2026)
- Episode contract already has `madeFrom: [{kind, count}]` (`backend/src/podcasts/episode-map.ts:51`), but the backend always sends `madeFrom: []` (`episode-map.ts:125`, main at clone time). The app decodes it (`Retrospect/Retrospect/Platform/Backend/Endpoints/Podcasts.swift:302`).
- "Why this is here" (`Features/Podcasts/Why/WhyThisIsHerePage.swift`) already draws claim + evidence rows; source rows are inert.
- Real-time voice lives only in the Retro Demo app (debug only), branch `audit/demo-film-6dec` (draft PR 465): `Sandbox/VoiceDemo/DemoVoiceSession.swift` (GPT-Live 1.1, GPT-Live 1, then OpenAI Realtime; phone talks to OpenAI directly with a pasted key), session page `Sandbox/VoiceDemo/V4SessionPage.swift`, "how this was made" fold in `V4Container.swift`, instructions with Eli's dummy data in `V4Content.swift:522`. The live session declares no tools, so it searches nothing today.

## What the code needs (sizes are guesses)
| Piece | Needed | Size (guess) |
|---|---|---|
| Brain read log | Per episode/session: each item read and kept (kind, id, date, why kept). Fill `madeFrom` from it. Backend: he builds in Codex, Claude writes the brief. | Medium |
| Episode contract | Fill `madeFrom`; add a kept list with a why line per item. | Small once the log exists |
| Live voice tools | Tools for the live model (search notes, calendar, web); each call emits an event (start, kind, result count, item used) for the trail. Overlaps the real-time voice thread. | Medium |
| UI | Picked options from existing DS cards and chips, four passes, light and dark, one themed PR. | Medium per option |
| Demo data | A small "what Retro read" file per demo session so counts add up. | Small |

## Steps (his process: interaction-approach/05-process.md)
1. Now: he picks yes / no / notes per option on the options page.
2. Hi-fi films of the picks on the demo with Eli's data, light and dark, for his 0-10 grade.
3. Brief for the brain read log (Codex).
4. Grades 8+ get built: demo first, then app, one themed PR. No build code before his grade.

## Research (graded per SOTA-METHOD)
1. **Labor illusion** (A, peer reviewed): Buell and Norton, Management Science 57(9), 2011. Five experiments in online travel and dating: showing the work raised perceived value; people could prefer a slower site that showed its work over an instant one with identical results; reciprocity carried the effect. https://ideas.repec.org/a/inm/ormnsc/v57y2011i9p1564-1579.html
2. **Operational transparency both ways** (A): Buell, Kim and Tsay, Management Science 63(6), 2017. Food service field and lab experiments: customers seeing cooks raised reported quality 22.2% and cut throughput time 19.2%. https://ideas.repec.org/a/inm/ormnsc/v63y2017i6p1673-1695.html
3. **Showing AI reasoning raises trust, including over-trust** (B, preprint): Chen, Gao and Liang, arXiv 2511.04050, Nov 2025, pre-registered, N = 752. https://arxiv.org/abs/2511.04050v1

## Where this could be wrong
- None of the research tests a personal AI coach; it supports showing effort in general, not these designs.
- I read summaries of papers 1 and 2, not the full texts; their stated boundary conditions are unread.
- The recommendation (1, 4, 5 + 3) is my taste call, not his decision and not user-tested.
- "Medium/Small" sizes are guesses; the brain code that writes episodes was not read in this pass.
- Mock motion is lo-fi web CSS, not the design system's springs.
