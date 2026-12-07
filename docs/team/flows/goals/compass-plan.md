# Goals as a compass: plan (7 Dec 2026)

Plan only. No code, no design build. Area `goals` (this folder). It changes what the goals area is *for*, so it sits above [README.md](./README.md) (the 21 Oct plan). Where they disagree, this plan says so in §3, and nothing in the 21 Oct plan changes until Shaurya agrees to the plan.

## 1. The ask, word for word (Shaurya, 7 Dec, 22:11 UTC)

> "The goal should be, for like what this person wants, not only like what they said. We have to like interact with it a little bit. We can have a goals area that's like tasks, milestones, goals, horizons. It's like, this is where your life is going. It's like pointing a compass toward the goals. Yeah, it's gonna be hard to simplify, but I'll write that down, put that in like a plan PR, make a plan for this and add and remind me to check into it. But like the goals page could be like, hey, here's progress towards your horizons. Simple version of this could be like, hey, here's like where we feel like your life is heading. And here are the current goals that we notice. So that can be a part of it."

> "Also, is there a way to make all of these changes that we have to the backend reversible? So like I want to test like what the difference is between our backend now and our like the backend with these changes."

## 2. Summary

- **The goals area becomes a compass with four levels:** horizons (where your life is heading) → goals (what you're working toward) → milestones (dated checkpoints) → tasks (this week's next steps). Each level points at the one above it.
- **Goals come from what the person wants, not only what they said.** Retro may *notice* a goal from what they do (the goals bucket in the structure-layers plan). A noticed goal is shown as a guess, with its proof, until the person keeps it.
- **Ship the simple version first.** The page has two parts: "where your life seems to be heading" (one to three directions) and "goals we notice" (stated ones, plus noticed ones as guesses). Milestones, tasks and full horizons come after that.
- **"Interact with it a little bit"** means keep / not quite on every guess, saying where you want to go, and adding a step by voice. A sentence is enough, no forms.
- **Every backend change is reversible** behind switches that already exist in the brain. The current brain and the new one can run side by side on the same person and be compared (§9).

## 3. What changes from today's rules

| Today (21 Oct plan, `goals/bridge.ts`) | With this plan |
|---|---|
| A goal exists only if the person said it. Connectors suggest, never decide. Goals inferred from behaviour are deliberately not made | A goal can be **stated** or **noticed**. A noticed goal comes from the goals bucket finder and needs validated proof (at least two kinds of evidence, the skeptic check passed). It stays a guess until the person keeps it |
| "is that a goal?" quotes their exact words | "is this something you're working toward?" shows what Retro saw (for example "61 chats about Kitchen Table, the one-pager rewritten 9 times") |
| Goals are a flat list with said/did bars | Goals sit under horizons and hold milestones and tasks |
| Nothing says where life is heading | Horizons: a direction per area of life, always phrased as a question, never a prediction |

**What stays:** no verdict words (no "on track", "behind" or %), proof on everything, quitting is a choice with undo, "too early to tell" for the first 14 days, and only the person's yes turns a guess into a goal.

## 4. The four levels

| Level | What it is | Where it comes from | Example (Eli, demo persona) |
|---|---|---|---|
| **Horizon** | A direction in an area of life, at 3 months, 1 year or 5 years. "If this keeps going" next to "if you act on this" | Long-term layer: area directions plus goals | Work: "building something of your own, slowly. Is that where you want to be in a year?" |
| **Goal** | What they're working toward | Stated in their words, or noticed by the goals finder and kept by them | Build Kitchen Table |
| **Milestone** | A dated checkpoint on a goal | Their words, or suggested by Retro and accepted | First pilot with Bea's program by March |
| **Task** | A small next step this week | Their promises in sessions ("I'll send it Friday"), or one Retro suggests and they accept | Show Bea the intake screen on Saturday |

Progress is counts, never a score: what they said and what they did, milestones met out of milestones set, and tasks kept out of tasks made.

## 5. The page, in three versions

**v1, the simple version (build first):**
1. **Where your life seems to be heading.** One to three short sentences, one per area that has enough evidence. Each one is phrased as a question ("…is that where you want to go?"), has a small "why we think so" that opens its proof, and takes keep / not quite.
2. **Goals we notice.** Stated goals as today's cards. Noticed goals as the dashed guess card (O1 A, PR #459) with the proof line. Keep makes it a real goal. Not quite folds it away for good (rejected findings never return).
3. Each goal card shows which direction it points toward (a small label, no lines yet).

**v2, the goal page:** milestones and this week's tasks inside the opened goal (Goals B: the lifted goal takes the whole page). Add one by speaking a sentence. Promises from sessions show up here as tasks ("want me to hold you to that?").

**v3, the compass:** horizons at 3 months, 1 year and 5 years per area, with progress toward each one drawn from its goals. This is where the compass picture belongs. The look gets designed through the three gates, not here.

## 6. "Interact with it a little bit": the interactions

| Interaction | v | What happens |
|---|---|---|
| Keep / not quite on a heading | 1 | Keep: the heading is confirmed, and Retro uses it in sessions. Not quite: Retro asks once, in the next session, "where do you want to go instead?" |
| Keep / not quite on a noticed goal | 1 | Keep: it becomes a goal (bridge from the finding). Not quite: it is rejected and never comes back |
| Why we think so | 1 | Opens the proof: quotes, counts and dates, with each source named |
| Say a goal | 1 | Today's add sheet. Typing or speaking works |
| Add a milestone or task | 2 | One sentence in the goal page. Retro fills in the date if one was said |
| A task from a session | 2 | Retro asks "want me to hold you to that?" and only a yes saves it |
| Point a goal at a heading | 3 | Retro suggests the link. The person can move it |

## 7. Where it lives

| Piece | Repo · place | Plan it comes from |
|---|---|---|
| Goals finder, noticed goals | brain `src/buckets/goals.ts`, `findings` tables | Structure layers, bucket system |
| Goal structure (milestones, tasks = commitments) | brain `src/goals/structure.ts`, `goal_milestones`, `goal_commitments` | Structure layers, Option A goals layer |
| Headings / horizons | brain `src/horizons/`, `life_areas`, `area_directions`, `horizons` | Structure layers, long-term layer |
| Goals read for the page | brain route + backend door, contract 04 extended: `headings[]`, `goals[]` with `origin: stated \| noticed`, `milestones[]`, `tasks[]` | New contract section 04 §8, written with the build |
| Page | app `Features/Goals/` | This plan, through the three gates |

## 8. How it gets built (the process)

1. **Lo-fi:** three directions for the v1 page, filmed in light and dark. He picks one.
2. **Hi-fi:** the pick, built in the Retro Demo on Eli's data and graded out of 10.
3. **PR only at 8 or more,** with the four build passes (motion, tokens, composition, interaction completeness) in the PR body.
4. **Brain order:** goals finder + findings (bucket build steps 1–3) → noticed goals in the goals read → headings from area directions → milestones and tasks.

## 9. Making the backend changes reversible, and comparing old vs new

Yes, and most of the switches already exist in the brain:

1. **Every new job is off by default.** The brain's crons already each sit behind an `ENABLE_*` env flag (`src/jobs/crons/job.ts`, `index.ts`). The finders, validator, observer, horizons, episodes memory and director each get their own flag. Turning one off stops it with no deploy of code.
2. **Runtime dials, no deploy.** `product_dials` (migration 149) already holds settings changed while testing. A new dial `brain_layers` = `off | shadow | on` decides what readers use.
3. **Shadow mode.** In `shadow`, the new jobs run and write to their own new tables, but nothing the person sees reads from them. The episode, the brief and sessions stay exactly as today. This is the way to compare.
4. **Additive only.** New tables, plus new nullable columns on `goals`. No existing column changes meaning and nothing is deleted. Turning everything off leaves today's brain exactly as it is, and old data is untouched.
5. **Per-person switch.** The dial can be set per person (founder and testers first), so the same person can be on the old brain one day and the new one the next.
6. **Side-by-side report.** One script runs both on the same person (Eli's fixture and the founder's account) and shows them next to each other: what the weekly episode would say, the daily brief, the goals page, and the first-session questions, each with its proof and model cost. This is the "difference between our backend now and with these changes" view.
7. **Rollback:** flip the dial to `off`. For code, revert the PR. The new tables can stay, because nothing reads them.

What this costs: shadow mode pays for the new model calls without showing them, so run it only for the founder and testers.

## 10. Open questions for Shaurya

1. Headings per area of life (work, health, people, money, a project, rest), or one overall sentence first?
2. How many noticed goals to show at once? I'd say at most three.
3. Tasks: only from his own words, or may Retro suggest them for him to accept?
4. Should headings be visible on the page from v1, or only spoken in sessions until he has kept one?
5. Start shadow mode on the founder account only, or on the testers too?

## 11. Reminder

A calendar reminder to review this plan is set for 8 Dec 2026, 10:00. Status lives in `pipeline-work/interaction-canvas/07-feedback.md` (N40).
