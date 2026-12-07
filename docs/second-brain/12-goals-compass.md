# Goals as a compass: plan

7 Dec 2026. **Plan only.** No app, backend or brain code changes. It goes with `13-structure-layers.md` (the bucket system and the four layers), which holds the data model this page draws on.

## His ask (7 Dec, 2:11 PM, verbatim)

> "The goal should be, for like what this person wants, not only like what they said. We have to like interact with it a little bit. We can have a goals area that's like tasks, milestones, goals, horizons. It's like, this is where your life is going. It's like pointing a compass toward the goals. Yeah, it's gonna be hard to simplify, but I'll write that down, put that in like a plan PR, make a plan for this and add and remind me to check into it. But like the goals page could be like, hey, here's progress towards your horizons. Simple version of this could be like, hey, here's like where we feel like your life is heading. And here are the current goals that we notice. So that can be a part of it."

## Short answer

- The goals area becomes a **compass** with four levels, largest first: **horizons** (where life is heading), **goals** (what he wants), **milestones** (dated checkpoints), **tasks** (this week's small steps and promises).
- Goals come from **what he wants, not only what he said**. The goals bucket proposes goals from behaviour too (`13-structure-layers.md`, "one system per bucket"), and he confirms them by interacting: yes, not quite, not mine.
- **Version one is two blocks:** "Where we feel your life is heading" and "The goals we notice". Milestones and tasks arrive later, inside a goal.

## What exists today

| Piece | Where |
|---|---|
| Goals tab: Retro's guess first ("questions lead"), then goals, then ended | `Retrospect/Retrospect/Features/Goals/GoalsPage.swift`, live page `GoalsReadPage.swift` |
| One goal: the goal, its "said" line, "did this week" evidence, the pattern guess, "turn off" | `Features/Goals/GoalPage.swift` |
| Goal card: the goal said four ways (wants, shooting toward, where they are, could achieve) plus four weeks of pace | `Features/Goals/GoalRing.swift`, `GoalWeeks.swift` |
| Brain: goals appear from what he said; daily goal read; merge and expire; said vs did | `retrospect-agent` `src/goals/bridge.ts`, `read.ts`, `lifecycle.ts`, `src/understanding/said-vs-did.ts` |

Already there: the guess-first card, the "wants" line, pace instead of a progress bar.
Missing: inferred goals, horizons, milestones, tasks, and a way to steer a guess other than yes or "turn off".

**A tension to settle.** The goal card was redrawn for *pace*, on your call (F512, F536): "the concept that you can say when a goal is achieved is not really accurate". "Progress towards your horizons" can't become a percent-done bar without undoing that. This plan keeps pace on goals and shows **direction** on horizons (toward, steady, drifting, with the counts behind it), never a percentage.

## The compass

```
            HORIZON  (3 months · 1 year · 5 years)
            "Where we feel your life is heading"
            direction: toward / steady / drifting, with the proof
                      ▲
                      │ serves
            GOAL  "Build Kitchen Table"
            what he wants (confirmed), why it matters (his words), pace
                      ▲
                      │ marks the way
            MILESTONE  "Bea's volunteers sign up through it by March"
            dated, met or missed
                      ▲
                      │ the next step
            TASK  "Ask Bea the three questions you saved"   due Sat
            from his own words or a session; kept, missed or let go
```

- **Horizon:** one per life area that has enough evidence. Two lines, "if this keeps going" and "if you act on this", always phrased as a question (the 4 Dec decision: predict only as a question). Direction comes from the long-term layer.
- **Goal:** confirmed wants, from the goals bucket. Each shows why it matters in his words, its pace (today's four weeks), and the horizon it serves.
- **Milestone:** proposed by Retro or named by him, always dated, and he can edit it.
- **Task:** only from his own words (said in a session, typed, or accepted when Retro proposes it). Retro never invents a chore. This is "promises" in the four-layer plan.

## Interacting with it ("we have to interact with it a little bit")

Every guess on the page answers the same three ways, the same in a session as on the card:
- **Yes, that's me** → confirmed. Retro asks why it matters, once.
- **Not quite** → he says or types the fix. It's saved as his words and the guess is replaced.
- **Not mine** → rejected and never shown again. The current "turn off" becomes this.

And three gestures for steering:
- **Pin** a goal to the top: it gets more airtime in episodes.
- **Rest** a goal: paused, nothing is lost, no nagging.
- **Done**: he decides a goal is done. The app never decides it for him.

## Version one: two blocks (smallest useful)

1. **Where we feel your life is heading.** One to three horizon cards, one per life area with enough evidence. Each card has a single sentence, a direction mark, and "why we think so" behind a tap, showing the proof from the findings bank.
2. **The goals we notice.** Confirmed goals first, then at most two guesses, each with yes / not quite / not mine.

Eli as the example (every fact from `demo-persona/CONTEXT-PACK.md` in project files):
- **Heading:** "Kitchen Table keeps coming back: 61 threads and nine versions of the one-pager. Is this the thing you're building toward?" (asked, not stated)
- **Goals we notice:** Run the Lake Merritt Half (21 Mar), confirmed. Guess: "Get Bea's Saturday sign-ups off the group text". Proof: 23 "Bea notes" entries; the four Saturdays he built were the mornings she showed him a problem.

## Later versions

- **Two:** milestones inside a goal; tasks from sessions; this week's tasks at the top of the tab.
- **Three:** horizons at three spans, the compass drawing (horizon → goals → milestones), and turning points ("this changed on 11 Oct").

## Data it needs (all in `13-structure-layers.md`)

`findings` (bucket `goals`), `goals` with status and why-it-matters columns, `goal_milestones`, `goal_commitments` (tasks), `life_areas`, `area_directions`, `horizons`. New read door on the backend: `GET /v2/goals/compass` → horizons, goals, guesses, this week's tasks. The app keeps its seam pattern (`Platform/Flows/LiveGoalsData.swift`).

## Reversible by design

All of this can be switched on and off and compared against today. See "Reversible by design" in `13-structure-layers.md`. In short: additive migrations only, a per-person switch, and the new page behind the same switch.

## Decisions for Shaurya

1. Horizons show **direction**, not percent done. Agree?
2. Version one = the two blocks above. Agree, or should milestones come in version one?
3. Tasks only from his own words (Retro proposes, he accepts). Agree?
4. Life areas: a fixed six, or his own from onboarding?
