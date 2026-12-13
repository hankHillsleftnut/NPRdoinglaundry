# Retrospect: the structure layers between the brain and the voice

Handoff brief for building in Codex. Written 7 Dec 2026 from a read of `retrospect-agent` (main at `dd01148`) and `retrospect-main` (main at `b0e7eb8e`). Plan only: nothing in either repo was changed.

Paste this whole file into Codex, or save it as `retrospect-agent/docs/second-brain/16-structure-layers.md` so Codex finds it next to the existing architecture docs. Codex should also read `retrospect-agent/AGENTS.md` and `docs/second-brain/04-target-architecture.md` first; the ten design principles there still apply to everything below.

## The ask (Shaurya, 7 Dec)

> "I think I might need a system that establishes goals, establishes episodes, establishes long-term thinking, and establishes the brain. Can't be just the brain and the AI. Might need intermediary systems to add more structure to the experience."

## Short answer

- The brain is already far more than "facts plus a model". It has a layered read contract, a planner that picks what to say by counted evidence, goal reads, said-versus-did, pattern trajectories, hypotheses, an appetite ladder and an action ledger.
- What is missing is three things that hold **state over time** and one thing that **decides**:
  1. **Goals system**: a goal is a title row today. It needs why it matters, milestones, commitments he made, blockers, and progress.
  2. **Episodes system**: episodes and live sessions are one-off outputs today. They need a memory of what was said, open loops to follow up, and arcs that run across weeks.
  3. **Long-term system**: "trajectory" today means one pattern getting stronger or weaker. It needs a direction per life area and "where this could go" questions at 3 months, 1 year and 5 years.
  4. **A director**: one daily step that reads the three systems plus the brain and writes today's agenda (what to summarize, tell, inform, remind, support, affirm). Episodes, live sessions and nudges all read the agenda. That is what makes the product ~80% proactive instead of reactive.
- Recommended: **Option A, four layers with a director**, built as deterministic tables and jobs inside the brain, with models used only for judgment calls, the same way the planner works today.

## What exists today (the map Codex needs)

Paths: `BR` = `retrospect-agent/src`, `BE` = `retrospect-main/backend/src`, `SQL-A` = `retrospect-agent/supabase/migrations`, `SQL-M` = `retrospect-main/supabase/migrations`.

### The brain (keep as is)

| Piece | Where | What it does |
|---|---|---|
| Sources, facts, entities | `assertions`, `assertion_evidence`, `entities`, `source_items`; `BR/pipelines/ingest.ts`, `BR/pipelines/graph-v2.ts` | Immutable sources, checkable facts with spans |
| Patterns and whys | `behavior_patterns`, `behavior_pattern_facts`, `behavior_pattern_whys`; `BR/brain/promoter.ts`, `BR/brain/record-patterns.ts` | Repeated behaviour, promoted only past a bar |
| Pattern trajectory | `BR/brain/trajectory.ts`, `BR/brain/run-trajectory.ts` | Is one pattern weakening, holding, strengthening (Poisson rate test, p < 0.05) |
| Baseline shifts | `BR/brain/baseline-shifts.ts` | This week against his own normal (Mann-Whitney, 25% bar) |
| Portrait | `BR/brain/portrait.ts` | Named blocks rebuilt from live ids; empty beats stale |
| Understanding contract | `BR/understanding/read.ts` (`readUnderstanding`) | The one door every reader uses. Each item carries confidence and a register: `stated` or `asked` |
| Said versus did | `BR/understanding/said-vs-did.ts` | Each active goal beside what he actually did. Booked hours are a floor |
| Hypotheses | `BR/hypotheses/propose.ts`, `validate.ts`, `offer.ts` | A model suggests a why; code decides |
| Appetite | `BR/appetite/appetite.ts` | How boldly Retro may speak; earned slowly, drops on discomfort |
| Reception | `BR/learning/reception.ts` | How often he answers each kind of question; bounded weight 0.8 to 1.2 |
| Actions | `BR/actions/ledger.ts`, table `actions` | Prepare-only actions, only from his own words |

### Goals today

| Piece | Where |
|---|---|
| `goals` table: `title`, `description`, `is_active`, `embedding` | `SQL-M/003_goals_observations_insights.sql`; lifecycle columns `SQL-A/139_goal_lifecycle.sql`, origin key `SQL-A/156_goals_origin_key.sql` |
| Goals appear from stated goals and onboarding | `BR/goals/bridge.ts` |
| Merge (similarity > 0.9) and expire (90 days unmentioned) | `BR/goals/lifecycle.ts` |
| Daily goal read: four cited lines from his own words | `BR/goals/read.ts`, table `goal_reads` |
| Candidates | table `goal_candidates` |

Gap: no milestones, no commitments, no blockers, no progress over time, no "why it matters to him", no life area, no horizon.

### Episodes today

| Piece | Where |
|---|---|
| `podcast_episodes` (script, audio, `goal_ids`, `topics_covered`, `previous_episode_id`, `outline`) | `SQL-M/004_podcast_episodes_and_voice_persona.sql` |
| Weekly episode: read contract, plan, write, fact-check, voice | `BR/pipelines/podcast-v2.ts`, `BR/planner/plan.ts`, `BR/planner/select.ts`, `BR/writer/*` |
| Daily brief | `BR/briefs/run-daily-brief-v2.ts`, table `daily_briefs` |
| Weekly job | `BR/jobs/weekly-podcast.ts` |
| Live sessions (planned, not built) | `BACKEND-PLAN.md` in project files: talk sessions, sideband, settle job |

Gap: no ledger of what was actually said, so episodes can't call back or avoid repeating; no open loops ("you said you'd mail Mateo's card"); no arcs across episodes; live sessions and episodes don't share one model.

### Long-term today

Only pattern trajectory and baseline shifts. Nothing reasons about a life area as a whole, and nothing holds "where this could go". The persona rule stands: **where his life could go is only ever a question, never a prediction.**

## The four layers

```
          sources (Health, Calendar, Docs, exports, sessions)
                              |
                              v
  +---------------------------------------------------------+
  | BRAIN (exists)  facts . patterns . portrait . understanding |
  +---------------------------------------------------------+
        |                     |                       |
        v                     v                       v
  +-----------+        +-------------+        +----------------+
  |  GOALS    |<------>|  LONG-TERM  |        |   EPISODES     |
  | milestones|        | areas,      |        | said ledger,   |
  | commits,  |        | directions, |        | open loops,    |
  | blockers, |        | horizons    |        | arcs           |
  | progress  |        | (questions) |        |                |
  +-----------+        +-------------+        +----------------+
        \                     |                      /
         \                    v                     /
          +------------>  DIRECTOR  <--------------+
                      today's agenda (6 jobs)
                              |
              +---------------+----------------+
              v               v                v
         episode         live session        nudge
              \               |                /
               +------> SETTLE (after) <------+
                  writes events back to goals,
                  episodes and the brain
```

### 1. Goals system

A goal is a promise he is making to himself, with structure around it.

- **States**: `candidate` (the brain thinks so) → `confirmed` (he said yes, in his words) → `active` → `paused` | `done` | `dropped` | `merged` | `expired`. Only his own words move a goal to `confirmed` (same rule as `goals/bridge.ts`: connectors suggest, they never decide).
- **Why it matters**: his own words, quoted with a source id. Never paraphrased into a reason he didn't give.
- **Milestones**: dated checkpoints ("Lake Merritt Half, 21 Mar"; "long run of 10 miles by mid Feb").
- **Commitments**: small promises with a date and a source turn ("reply to Priya this week", said 18 Nov). These are what "monitors progress" means day to day.
- **Blockers**: links to a pattern, a hypothesis, or an external cause, each with evidence ids and a register. A blocker built on a why is always `asked`.
- **Progress**: events from said-versus-did, records (runs, calendar), sessions and his own reports. Two numbers side by side, never one score.

### 2. Episodes system

One model for everything Retro says: weekly episode, daily brief, live session, short nudge.

- **Episode**: kind (`weekly`, `daily`, `session`, `nudge`), the agenda items it was built from, status.
- **Beats**: the planned items with their job (summarize, storytell, inform, remind, support, affirm) and evidence ids.
- **Said ledger**: what was actually said, sentence by sentence, tied to beats and evidence. The planner already discounts what was said (novelty decay in the daily brief); this makes it exact and shared across all kinds.
- **Open loops**: anything that needs a follow-up: a commitment he made, a question Retro asked, a reminder due. Each has `due_at` and `closed_by` (an episode, a session, or a record). This is the backbone of "Retro remembers".
- **Arcs**: a run of episodes about one thread over weeks ("Kitchen Table: from a sheet to a pilot"). An arc points at goals and has a current chapter. Arcs are what make it feel like a story, not a feed.

### 3. Long-term system

- **Life areas**: per person, a small fixed set to start (work, health, people, money, a project he cares about, rest). Seeded from question domains in `canonical_questions` / `question_domains`.
- **Direction**: per area, monthly. Built from pattern trajectories, baseline shifts, goal progress and said-versus-did. Values: `rising`, `steady`, `slipping`, `not enough to say`, with the counts behind it (same honesty bar as `brain/trajectory.ts`).
- **Horizons**: 3 months, 1 year, 5 years. Each holds a pair: "if things keep going like this" and "if you act on the lever", plus the lever (usually a goal or a blocker). Always register `asked`. Spoken as a question.
- **Turning points**: dated moments the area changed direction, so episodes can tell the story ("the two biggest jumps in the one-pager came the day after your dad talked about money").

### 4. Director

- Runs daily per person (lease like `jobs/job-lease.ts`), and again after every settle.
- Reads: understanding contract, goals (with due commitments and stale milestones), open loops, arcs, long-term horizons, appetite, reception, reminders.
- Writes: `agenda_items` for today, each with job, why now, evidence ids, target surface, priority, expiry.
- Selection reuses `planner/select.ts` (quality times diversity, stops under the bar, never pads). A model never decides what matters; it may only phrase.
- The 80/20 dial: a stored ratio (default 0.8) of agenda items Retro raises unprompted versus items held for when he asks.

### Settle (after any episode or session)

Writes back, idempotently: said ledger rows, closed or new open loops, new commitments (from his words only), goal progress events, his turns to ingest (as `BACKEND-PLAN.md` §5 already plans). Then it asks the director to re-plan.

## Three options

### Option A: four layers with a director (recommended)

Deterministic tables and jobs in the brain. Each layer has its own read function in the style of `readUnderstanding`; the director is the only thing that combines them; surfaces read only the agenda plus a context pack.

- Good: matches the existing principles (contracts between layers, counted not claimed, model suggests and code decides). Every line Retro says traces to ids. Testable with fixtures like Eli. Cheap: one model call per layer per day at most.
- Cost: the most tables and the most up-front design. Five to seven PRs before it feels different in the app.
- Risk: rules can feel rigid; mitigated by letting models phrase and propose, never decide.

### Option B: specialist agents

A goals agent, an episodes "showrunner" agent, a futures agent and the brain as a librarian. Each is a model with tools; they write notes to a shared board; the voice calls them live as tools.

- Good: fastest to a first demo; flexible; each agent can be prompted in plain words.
- Cost: highest model spend, and latency in live calls if the voice waits on agents.
- Risk: drift and invented claims, which is exactly what `promoter.ts` and the claim guard were built to stop. Hard to test, hard to explain why Retro said something.

### Option C: one living life document

One versioned document per person with sections for chapters (episodes), threads (goals) and horizons (long-term). One writer job rewrites it after every ingest and session; the voice reads it whole.

- Good: the simplest; one artifact Shaurya can read and edit; great for the demo persona.
- Cost: low to build.
- Risk: it is "rewrite a blob from a dump", which the portrait work already found drifts and keeps stale answers (`brain/portrait.ts` header). Hard to query ("which commitments are overdue?"). Grows past the context budget.

### How they compare

| | A: layers + director | B: specialist agents | C: one life document |
|---|---|---|---|
| Every line traceable to evidence | Yes | Weak | Partly |
| Fits brain principles | Yes | No | Partly |
| Time to first demo | Slowest | Fastest | Fast |
| Model cost per person per day | Low | High | Medium |
| Live voice latency | Low (reads a pack) | High (calls agents) | Low |
| Can answer "what's overdue?" | Yes, a query | Ask an agent | Parse prose |
| Scales to years of data | Yes | Unclear | No |

Hybrid worth considering: build A, but let the director also write a readable "life document" view of its tables (C as an output, not the store). That gives Shaurya the readable artifact without making it the source of truth.

## Data model for Option A

New migrations go in `SQL-A` (brain). Take the next free numbers: the registry is known to be stale (see `BACKEND-PLAN.md` §0), and `BACKEND-PLAN.md` already claims brain `168` for episode streaming. Check `ls supabase/migrations` before numbering. All tables: `user_id uuid not null`, `created_at`, row level security like neighbours, nothing hard-deleted (status columns instead).

```sql
-- Goals system (extends goals)
alter table goals
  add column status text not null default 'active'
    check (status in ('candidate','confirmed','active','paused','done','dropped','merged','expired')),
  add column why_it_matters text,            -- his words only
  add column why_source_id uuid,             -- source_items.id of those words
  add column life_area_id uuid,
  add column horizon text check (horizon in ('weeks','months','year','years')),
  add column target_date date,
  add column parent_goal_id uuid references goals(id),
  add column confirmed_at timestamptz;

create table goal_milestones (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, goal_id uuid not null references goals(id),
  title text not null, due_on date,
  status text not null default 'open' check (status in ('open','met','missed','dropped')),
  met_evidence_ids uuid[] default '{}',
  created_at timestamptz default now()
);

create table goal_commitments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, goal_id uuid references goals(id),
  text text not null,                         -- his words
  source_id uuid not null,                    -- the turn or entry he said it in
  due_at timestamptz,
  status text not null default 'open' check (status in ('open','kept','missed','released')),
  closed_by_id uuid, closed_at timestamptz,
  created_at timestamptz default now()
);

create table goal_blockers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, goal_id uuid not null references goals(id),
  kind text not null check (kind in ('pattern','hypothesis','external','stated')),
  pattern_id uuid, hypothesis_id uuid,
  summary text not null,
  register text not null check (register in ('stated','asked')),
  evidence_ids uuid[] not null,
  status text not null default 'live' check (status in ('live','resolved','rejected')),
  created_at timestamptz default now()
);

create table goal_progress_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, goal_id uuid not null references goals(id),
  kind text not null check (kind in ('did','said','record','milestone','commitment')),
  value numeric, unit text,
  note text, evidence_ids uuid[] not null,
  happened_at timestamptz not null,
  created_at timestamptz default now()
);

-- Long-term system
create table life_areas (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, key text not null,   -- work, health, people, money, project, rest
  label text not null, domain_ids text[] default '{}',
  unique (user_id, key)
);

create table area_directions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, life_area_id uuid not null references life_areas(id),
  window_start date not null, window_end date not null,
  direction text not null check (direction in ('rising','steady','slipping','not_enough')),
  counts jsonb not null,                      -- the numbers behind it
  evidence_ids uuid[] not null,
  computed_at timestamptz default now()
);

create table horizons (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, life_area_id uuid not null references life_areas(id),
  span text not null check (span in ('3_months','1_year','5_years')),
  if_continues text not null,                 -- phrased as a question when spoken
  if_acts text not null,
  lever_goal_id uuid references goals(id), lever_blocker_id uuid references goal_blockers(id),
  evidence_ids uuid[] not null,
  register text not null default 'asked' check (register = 'asked'),
  version int not null default 1, superseded_by uuid,
  created_at timestamptz default now()
);

create table turning_points (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, life_area_id uuid references life_areas(id),
  happened_on date not null, summary text not null,
  evidence_ids uuid[] not null,
  created_at timestamptz default now()
);

-- Episodes system (podcast_episodes stays; talk sessions per BACKEND-PLAN)
create table arcs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, title text not null,
  goal_ids uuid[] default '{}', life_area_id uuid,
  chapter int not null default 1, chapter_note text,
  status text not null default 'open' check (status in ('open','resting','closed')),
  created_at timestamptz default now()
);

create table episode_beats (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  episode_kind text not null check (episode_kind in ('weekly','daily','session','nudge')),
  episode_id uuid not null,                   -- podcast_episodes.id, daily_briefs.id or talk session id
  agenda_item_id uuid, arc_id uuid,
  job text not null check (job in ('summarize','storytell','inform','remind','support','affirm')),
  position int not null, evidence_ids uuid[] not null
);

create table said_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  episode_kind text not null, episode_id uuid not null, beat_id uuid,
  sentence text not null, evidence_ids uuid[] default '{}',
  said_at timestamptz not null
);

create table open_loops (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  kind text not null check (kind in ('commitment','question_asked','reminder','follow_up')),
  text text not null, source_id uuid not null,
  commitment_id uuid references goal_commitments(id),
  due_at timestamptz,
  status text not null default 'open' check (status in ('open','closed','dropped')),
  closed_by_kind text, closed_by_id uuid, closed_at timestamptz,
  created_at timestamptz default now()
);

-- Director
create table agenda_items (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, for_date date not null,
  job text not null check (job in ('summarize','storytell','inform','remind','support','affirm')),
  surface text not null check (surface in ('episode','session','nudge','hold')),
  why_now text not null,                      -- a code reason, e.g. 'commitment_due', 'direction_changed'
  priority numeric not null,
  goal_id uuid, arc_id uuid, open_loop_id uuid, horizon_id uuid,
  evidence_ids uuid[] not null,
  register text not null check (register in ('stated','asked')),
  status text not null default 'planned' check (status in ('planned','used','skipped','expired')),
  expires_at timestamptz not null,
  created_at timestamptz default now()
);

alter table product_dials add column if not exists proactive_share numeric default 0.8;  -- check product_dials shape first
```

## Where each piece plugs into the repo

| New piece | Folder | Reads | Writes | Triggered by |
|---|---|---|---|---|
| Goals read | `BR/goals/structure.ts` (new) | `goals`, milestones, commitments, blockers, progress | nothing | director, sessions, You page |
| Goals upkeep | `BR/goals/upkeep.ts` (new), extend `lifecycle.ts`, `bridge.ts` | said-vs-did, records, settle events | milestones, progress, blocker links | nightly cron, settle |
| Blocker linker | `BR/goals/blockers.ts` (new) | `behavior_patterns`, `hypotheses` | `goal_blockers` | nightly |
| Long-term read and job | `BR/horizons/` (new): `areas.ts`, `direction.ts`, `horizons.ts`, `run-horizons.ts` | `brain/trajectory.ts`, `brain/baseline-shifts.ts`, goals | `area_directions`, `horizons`, `turning_points` | monthly cron + on a goal state change |
| Episodes memory | `BR/episodes/` (new): `ledger.ts`, `loops.ts`, `arcs.ts` | writer output, talk transcripts | `said_ledger`, `open_loops`, `arcs`, `episode_beats` | after every episode or session |
| Director | `BR/director/` (new): `gather.ts`, `agenda.ts`, `run-director.ts` | all reads above + `understanding/read.ts`, `appetite`, `learning/reception.ts` | `agenda_items` | daily cron, after settle |
| Planner change | `BR/planner/plan.ts` | `agenda_items` as a new candidate source | (unchanged) | weekly episode, daily brief |
| Live context pack | backend `talk/pack` per `BACKEND-PLAN.md` | agenda + goals read + open loops + horizons | nothing | session start |
| Settle | brain settle job per `BACKEND-PLAN.md` §5 | transcript | ledger, loops, commitments, progress, ingest | session end |
| Routes | `BR/routes/goals.ts`, `episodes.ts`, `horizons.ts`, `agenda.ts` (new) | | | backend `BE/you/doors.ts` and new doors |
| Crons | `BR/jobs/crons/` | | | follow `jobs/job-lease.ts` |

## Build order for Codex (small PRs)

1. Migrations for goals structure + `goals/structure.ts` read + tests on an Eli fixture.
2. Commitments and open loops, filled from typed entries and onboarding first (sessions later).
3. Said ledger + episode beats, written by `podcast-v2.ts` and the daily brief; planner discounts by the ledger.
4. Director v0: agenda from due commitments, open loops, said-vs-did gaps, shifts. Planner reads agenda.
5. Life areas + directions from existing trajectory and shifts.
6. Horizons, always asked, with one lever each. Eval on the Eli persona: no prediction phrasing passes.
7. Arcs, then the live session pack and settle once the talk backend lands.

## Update, 7 Dec afternoon: one system per bucket

Shaurya's follow-up, word for word:

> "Where is the model for goals, insights, stories, patterns, entertainment, research? Like, I want like individual systems that reach out and do this for each person. They should ask, based off of the information that we have, what can we ascertain as their goals? What can we ascertain as their behavior patterns? What can we ascertain as their choice of entertainment? What can we ascertain as their like areas of interest for research? We do this pass individually off their data once, and then once each thing like confidently develops, like, hey, this is the highest confidence information that we have about where they are. Here's the proof. Like now we have a bank of like what's probably their goals, probably their patterns, probably their entertainment, probably their research. Then we need to run like a validation on this. Okay, are we sure? And then there needs to be like all right, now we have individual buckets of these things. What does the AI observe about all of them together?"

### What exists for this today

The machinery is mostly there, but it is organized by **question domain**, not by the buckets he named:

| His bucket | Closest thing today | Where | Gap |
|---|---|---|---|
| Goals | `want` domain answers, stated_goal facts, goal bridge, daily goal read | `BR/questions/*`, `BR/goals/bridge.ts`, `BR/goals/read.ts` | No "probable goals with proof" bank he can see; inferred goals (from behaviour) are deliberately not made |
| Patterns | Pattern promoter, record patterns, trajectory | `BR/brain/promoter.ts`, `BR/brain/record-patterns.ts` | Strong already. Needs to show as a bucket with its proof |
| Entertainment | `attention` domain; YouTube content groups | `BR/understanding/content-groups.ts` | Mixed in with research; Netflix and Spotify not read as taste |
| Research interests | `attention` domain; reference items | `BR/reference/*`, ChatGPT/Claude exports | No finder for "what he keeps trying to learn" |
| Insights | Magic moments (one model call), hypotheses | `BR/pipelines/magic-moments.ts`, `BR/hypotheses/*` | Not built on validated buckets; no "at least two buckets" rule |
| Stories | Weekly episode and daily brief | `BR/pipelines/podcast-v2.ts`, `BR/briefs/*` | An output, not a bucket (see below) |

The pieces to reuse:
- **One pass, then keep re-reading**: `BR/questions/first-pass.ts` (best guess at all 36 questions once onboarding and integrations are in, every citation checked) and `BR/questions/research.ts` (the ambient researcher that moves confidence up or down over time). These are exactly his "pass once, then it develops" loop.
- **Counted confidence**: evidence weights per source kind (`evidence_kinds` in `SQL-A/120_canonical_questions.sql`: his own words 1.0, documents 0.6, calendar 0.4, health 0.15) and per-domain bars and half-lives in `question_domains`.
- **He confirms or rejects**: `BR/understanding/verdict.ts`.
- **Hard gates a model can't talk past**: `BR/hypotheses/validate.ts` (closed catalogue, never clinical).

### The design: five steps

```
 sources ──► FIND ──► BANK WITH PROOF ──► VALIDATE ──► OBSERVE ACROSS ──► TELL
             one finder  probable items,     "are we sure?"  insights that      director picks,
             per bucket   each with proof    code gates,     rest on 2+         episodes and
             (4 lanes)    and a confidence   a skeptic, time, buckets           sessions tell it
                                             then him
   ▲                                                                               │
   └──────────── his answers in sessions, new data, confirmations ◄────────────────┘
```

1. **Find.** One finder per bucket: goals, patterns, entertainment, research interests. Each runs one full pass over the person's data after onboarding and the first integrations, with its own lens and prompt, and must cite every item. After that, the finder re-reads on a schedule (reuse the ambient researcher's economies: only buckets with new material, small batches).
2. **Bank with proof.** Every result is a **finding**: one plain sentence, a confidence counted from its evidence (weights × distinct sources, decayed by the bucket's half-life), and the proof (quotes, counts, dates, source ids). Status starts at `candidate` and becomes `probable` once it clears the bucket's bar.
3. **Validate ("are we sure?").** A probable finding becomes `validated` only if all of these pass, each recorded as a check row:
   - **Citations**: every cited id exists and belongs to him; every quote is a real substring of the source.
   - **Enough and varied**: at least N distinct sources (per bucket), not all from one item or one day; a source connected last week can't make something look new (same coverage rule as `brain/run-trajectory.ts`).
   - **Never clinical**, reusing `hypotheses/validate.ts` word lists.
   - **Skeptic**: a second, separate model call is given the finding and the evidence and asked only to refute it: counter-evidence, a simpler explanation, a one-off. A strong refutation sends it back to `candidate` with the reason.
   - **Holds over time**: still at or above the bar on two re-reads on different days.
   - Then **him**: the top validated findings are raised in a session ("I think this is true, here's why. Right?"). Yes makes it `confirmed`; no makes it `rejected`, kept as a tombstone so it never comes back.
4. **Observe across.** An observer reads only validated or confirmed findings from all buckets and proposes **insights**: each must link findings from **at least two buckets**, and its own proof is the union of theirs. Insights go through the same validation (citations, skeptic, never clinical); any why stays register `asked`.
5. **Tell.** The director (from the four-layer plan) reads goals, insights and open loops and writes today's agenda; episodes and sessions tell it as a story. **Stories are the output, not a bucket**: a story is made from insights and goals, it does not infer from raw data.

### Example on the demo persona (Eli), every fact from `demo-persona/CONTEXT-PACK.md`

| Bucket | A validated finding | Proof |
|---|---|---|
| Goals | Build Kitchen Table, software for community meal programs | 61 ChatGPT threads on it; one-pager rewritten 9 times; "Bea notes" doc, 23 entries since March 2025 |
| Patterns | He keeps the Saturday build block only when Bea has just shown him something broken | Kept 4 of 26 since June; all 4 on mornings Bea showed him a problem (13 Jun, 25 Jul, 12 Sep, 31 Oct) |
| Entertainment | The Bear, rewatched twice; Sundays 9 pm to midnight are his longest screen nights | Netflix export |
| Research | Tools over users: Supabase vs Firebase asked 4 times, zero threads on what Bea needs | ChatGPT export |
| Research | "Am I behind at 31" asked 6 times this year | ChatGPT export, each after a night under 6 hours of sleep |

Insights the observer could propose (each rests on 2+ buckets):
- **Patterns + entertainment + goals**: on 6 of the 7 Saturdays he skipped the build block, he watched The Bear that night.
- **Research + goals**: he researches the tools for Kitchen Table, not the person it's for, and his own notes already answer three of the five questions he saved for Bea.
- **Research + patterns**: "am I behind" only gets asked after short nights; never rested.

### How this fits the four-layer plan

The buckets sit **under** the four layers. The goals bucket's validated and confirmed findings become rows in `goals` (through `goals/bridge.ts`), which the goals layer then gives milestones, promises and blockers. Patterns and insights feed blockers and the long-term layer. The director reads insights. Nothing above changes; this adds the floor it stands on.

### Data model for the buckets

```sql
create table findings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  bucket text not null check (bucket in ('goals','patterns','entertainment','research')),  -- add buckets later (people, health) without a new table
  statement text not null,                    -- one plain sentence
  detail jsonb not null default '{}',         -- bucket-specific: e.g. show titles, topic, target date
  confidence numeric not null,                -- counted, never a model's number
  distinct_sources int not null,
  status text not null default 'candidate'
    check (status in ('candidate','probable','validated','confirmed','rejected','retired')),
  register text not null default 'asked' check (register in ('stated','asked')),
  pattern_id uuid, goal_id uuid,              -- mirror rows that already exist elsewhere
  first_found_at timestamptz default now(), last_moved_at timestamptz,
  validated_at timestamptz, confirmed_at timestamptz,
  superseded_by uuid references findings(id)
);

create table finding_evidence (
  finding_id uuid not null references findings(id),
  user_id uuid not null,
  source_item_id uuid, assertion_id uuid, pattern_id uuid,
  evidence_kind text not null,                -- evidence_kinds.id, for its weight
  quote text, count_value numeric, happened_at timestamptz,
  weight numeric not null
);

create table finding_checks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  subject_kind text not null check (subject_kind in ('finding','insight')),
  subject_id uuid not null,
  check_kind text not null check (check_kind in ('citations','quotes','enough_sources','varied_sources','coverage','never_clinical','skeptic','holds_over_time','person')),
  passed boolean not null, detail jsonb, checked_at timestamptz default now()
);

create table bucket_passes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, bucket text not null,
  kind text not null check (kind in ('first','reread')),
  items_read int, found int, moved int, cost_usd numeric,
  ran_at timestamptz default now()
);

create table insights (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  statement text not null,
  confidence numeric not null,
  status text not null default 'candidate'
    check (status in ('candidate','validated','confirmed','rejected','retired')),
  register text not null default 'asked' check (register in ('stated','asked')),
  created_at timestamptz default now()
);

create table insight_links (
  insight_id uuid not null references insights(id),
  finding_id uuid not null references findings(id),
  primary key (insight_id, finding_id)
);
-- An insight is valid only if its linked findings span at least two buckets: enforce in code and in a check function.
```

### Where it plugs in

| Piece | Folder in retrospect-agent | Reuses |
|---|---|---|
| Bucket finders | `src/buckets/goals.ts`, `patterns.ts`, `entertainment.ts`, `research.ts`, plus `run-pass.ts` | `questions/first-pass.ts` (citation rules), `questions/research.ts` (re-read economies), `understanding/content-groups.ts`, `brain/promoter.ts` |
| Confidence | `src/buckets/confidence.ts` | `evidence_kinds` weights, `question_domains` half-lives |
| Validation | `src/buckets/validate.ts`, `skeptic.ts` | `hypotheses/validate.ts`, `writer/claim-guard.ts`, `brain/run-trajectory.ts` coverage rule |
| He confirms | extend `understanding/verdict.ts` to findings and insights | |
| Observer | `src/observer/propose.ts`, `run-observer.ts` | `hypotheses/propose.ts` shape (model proposes, code decides) |
| Routes | `src/routes/buckets.ts`, `insights.ts` | for the You page and an admin view of each bucket with its proof |
| Crons | `src/jobs/crons/` | `jobs/job-lease.ts`, `pipelines/spend-ledger.ts` |

### Revised build order

1. `findings`, `finding_evidence`, `finding_checks`, `bucket_passes` tables, plus a read that shows each bucket with its proof (an admin page is enough at first).
2. Goals and patterns finders (mostly wiring what exists), then entertainment and research finders.
3. Validation: code gates, then the skeptic, then "holds over time".
4. Confirm or reject in sessions.
5. Observer and insights.
6. Then the four-layer plan's build order, starting from goal structure.

### Decisions for Shaurya (buckets)

1. Buckets to start with: the four he named, or also people and health now.
2. Should he see each bucket with its proof in the app (a "what Retro thinks" page), or only hear findings in sessions?
3. How many items Retro asks him to confirm per session (suggest one, at most two).

## What the research says about this design (checked 7 Dec 2026)

No paper tests this exact pipeline. These are the closest results, and what each one means for it.

**Supports it**
- Models get a usable picture from personal data fast. Liked pages: about 90 to 100 likes predicted personality as well as a friend did (r 0.56 vs 0.49; Youyou, Kosinski, Stillwell, PNAS 2015). Social posts: GPT inferred Big Five at an average r of 0.29, and about 20 posts got most of that (Peters and Matz, PNAS Nexus 2024). Reddit comments: GPT-4 inferred personal attributes with up to 85% top-1 accuracy (Staab et al., ICLR 2024). So the first pass will produce plenty. The hard part is accuracy, not volume.
- Asking the person beats inferring. In a study of 1,052 people, models built from interviews or surveys were about 9 points more accurate than models built from demographics, and combining both did best (Park et al., 2024). This supports the "then him" step and using sessions to confirm.
- A reflection step over memories makes an agent more coherent. Removing reflection dropped believability from 29.9 to 26.9 TrueSkill (Park et al., Generative Agents, 2023). The observer layer is that step.
- Checking claims separately cuts hallucination. Chain-of-Verification has the model answer its check questions independently so the original draft can't sway them (Dhuliawala et al., 2023). This supports a skeptic that only argues against.
- Models are overconfident when they state their own confidence (Xiong et al., ICLR 2024). This supports counting confidence from evidence.
- Models are poor at tracking a person who changes over long histories: frontier models scored about 50% on PersonaMem, and 30 to 50% at applying the latest state (Jiang et al., 2025). Retrieval helped. This supports an explicit bank with status and dates over dumping history into context.

**Cautions**
- Individual-level accuracy is modest. A correlation of 0.3 is fine for a population and shaky for one person, so any trait or why stays "asked".
- Passive sensing generalizes poorly to inner states: depression detectors trained on phone data struggled across users and years (GLOBEM, Xu et al., 2022). This matches the brain's low weight on health data and its "never a feeling from a record" rule.
- Each extra gate removes some true findings and adds time. "Most quickly" and "most correct" pull against each other. Our own account showed why the gates exist: on 19 Oct, 8 of 8 "strengthening" patterns on the founder's account were artifacts.

**What this means for speed**
Run all four finders in parallel on day one and show results right away, labeled as guesses. Then use the first sessions to confirm the top few. The Park results suggest his answers move the profile further than another inference pass does. Measure it: days until 10 confirmed findings, his yes rate, and how many findings got overturned.

Sources: https://pubmed.ncbi.nlm.nih.gov/25583507/ · https://pmc.ncbi.nlm.nih.gov/articles/PMC11211928/ · https://arxiv.org/abs/2310.07298 · https://arxiv.org/abs/2411.10109 · https://arxiv.org/abs/2304.03442 · https://arxiv.org/abs/2309.11495 · https://arxiv.org/abs/2306.13063 · https://arxiv.org/abs/2504.14225 · https://arxiv.org/abs/2211.02733

## Questions that raise confidence fastest (Shaurya, 7 Dec 1:05 PM)

His ask: "Can we ask people specific questions that like drastically increase the confidence of accuracy?" Yes. A question picker chooses the one or two questions per session that would move the most findings the furthest.

Three kinds of question, in order of yield:
1. **Confirm a probable finding.** One yes takes it straight to confirmed. Pick findings just under or just over the bar that feed a goal or an insight.
2. **Split two explanations.** When the evidence fits two readings, ask the one question whose answer rules one out (the expected information gain idea from Bayesian experimental design). `questions/understanding.ts` already marks answers where the evidence is split.
3. **Ask what data can't show.** Why a goal matters, how something feels, how he wants to be spoken to. Records never answer these.

Rules: lead with what Retro knows, then ask one question about what it means to him. Never ask what the data already answers. At most one or two per session, ordered by the reception weights in `learning/reception.ts`.

Example (Eli): "You've kept the Saturday build block four times since June, each time on a morning Bea showed you something broken. Is having her problem in front of you what gets you building?" A yes confirms the pattern and its why, links it as a blocker on Kitchen Table, and unlocks an insight.

Score for each candidate question = findings it would move × how far each would move × how much those findings matter (a goal, an insight) × reception weight. New table `ask_queue` (user_id, question, finding_ids, kind confirm|split|unknowable, score, asked_at, answer_source_id, outcome). Lives in `src/buckets/ask.ts`; the director puts the top item on the agenda as a "hold" or "session" item.

Evidence: models that ask people questions found out what they wanted as well as or better than people writing it down themselves, often with less effort (Li, Tamkin, Goodman, Andreas, "Eliciting Human Preferences with Language Models", ICLR 2025, https://arxiv.org/abs/2310.11589). Interviews made models of people about 9 points more accurate than demographics (Park et al., 2024, https://arxiv.org/abs/2411.10109).

### The theory behind adaptive questions (7 Dec 1:05 PM)

His hypothesis: find where confidence is lowest and fill it with adaptive questions. This is a known, well-supported idea:
- **Adaptive testing.** Tests that choose each next question from the answers so far (item response theory) match a full questionnaire with far fewer items. In one study, 5 adaptive items matched a 28-item bank at r 0.96 (https://pmc.ncbi.nlm.nih.gov/articles/PMC2832176). They also stop once an area is measured precisely enough: the same as stopping once a finding clears its bar.
- **Expected information gain.** The theory (Bayesian experimental design) says to ask the question whose answer is expected to shrink uncertainty the most. LLMs planned this way completed information-seeking tasks 38% more often on average, with fewer questions (Uncertainty of Thoughts, NeurIPS 2024, https://arxiv.org/abs/2402.03271).
- **Models that ask** learned what people wanted as well as or better than people writing it themselves (https://arxiv.org/abs/2310.11589).

Two corrections the theory adds:
1. **Lowest confidence is not always the best question.** Pick by expected gain times how much it matters (value of information). A vague guess about his favourite genre isn't worth a question; a split reading on why he stalls on his main goal is.
2. **He is the best source for some things and the worst for others.** People know their own inner states best (anxiety, wants, why it matters); others and records are better on visible behaviour and on flattering traits like intelligence (Vazire 2010, https://source.washu.edu/2010/03/others-may-know-us-better-than-we-know-ourselves-study-finds/). So ask him about meaning, feelings and wants. Don't ask about behaviour the data already shows, which matches the persona rule.

Picker score: expected gain (current uncertainty × how much his answer can move it, low for behaviour) × value (feeds a goal or insight) × reception weight. Stop asking about an area once it clears its bar.

## The first session is the magic moment (Shaurya, 7 Dec 1:07 to 1:08 PM)

His plan: integrations give the base data, the system finds where it is least sure, Retro asks very specific, already-contextualized questions, then shows him findings about himself. He said yes to making this the first session after onboarding.

His context for it:
- The intro, privacy screen, ticket and sign-in carry the message: private, safe, yours, exclusive, worth not missing.
- First users come from his TikTok audience: high intent. Convert them first; design for low-intent users later.
- He is not worried about questions feeling too invasive for now, and expects a hybrid with local AI to keep data private later.

The flow:
1. **Onboarding** (order already decided: ticket, Face ID, intro, privacy, sign in, questions, integrations, dreaming). Onboarding questions stay simple, because integration data hasn't arrived yet.
2. **Dreaming.** All four finders run in parallel on the first data. The question picker scores the gaps: expected gain × how much it matters, aimed at meaning, wants and reasons, never at behaviour the data already shows.
3. **Call back** (the notification dreaming already promises) opens the first session.
4. **First session**: three to five questions, each opening with something Retro noticed and where it saw it. Every answer confirms or kills a finding on the spot.
5. **The reveal**: the session ends by showing what he just confirmed, as the first entries in his bank, each with its proof.
6. **Thin data fallback**: if only one source is connected, use the general questions, and add sharper ones as data arrives.

Build note: the picker, finders and bank must run before the first session, so dreaming's backend job is where the first bucket pass lives. Measure: confirmed findings after session one, his yes rate, and whether he comes back for session two.

Honesty note: today the brain sends data to cloud models (OpenAI and Anthropic APIs). Until local processing exists, intro and privacy copy should only claim what is checked and true today (for example what is encrypted, what can be deleted, and the providers' training terms), not that nothing leaves the phone.

## Privacy architecture (Shaurya, 7 Dec 1:10 to 1:15 PM)

His question: can a person's data stay encrypted and private while inference still runs in the cloud? Yes: confidential computing.

**Today** (checked in the code): core-app transcription is already on-device. GPT-Live streams raw audio to OpenAI. Retro's lines go to ElevenLabs. The brain runs on Claude; embeddings go to OpenAI; everything is stored readable in Supabase.

**Now, for launch (private by contract):**
1. Zero data retention with OpenAI (`/v1/realtime` is listed as eligible; API data isn't used for training by default) and Anthropic.
2. Strip names, emails, phone numbers and places on the phone before text leaves it, and put them back on the phone.
3. Prefer an audio-stays-on-phone voice path (on-device speech-to-text, then text to the cloud, then voice) where the latency cost is acceptable.
4. Encrypt the bank at rest with a key per person.
5. Privacy copy claims only what is true today.

**Later (private by cryptography: "even we can't see it"):**
- **The vault:** each person's bank is stored encrypted. The key is created on the phone and protected by the Secure Enclave and Face ID (this fits the Face ID onboarding step).
- **The sealed room:** the brain runs as an open model inside confidential-computing GPUs (Google Cloud confidential G4, NVIDIA confidential computing). The phone checks a hardware-signed proof of the exact code before sending anything.
- **Proactive while the app is closed:** a key service releases the key only to an attested enclave, and only for that person's scheduled jobs (attestation-based key release exists on Google Cloud and Azure). Nothing readable is kept after each job.
- **Hybrid:** sensitive work (finders, the bank, raw transcripts) runs in the enclave on an open model. Claude gets only de-identified pieces, under zero retention.
- **Not practical:** computing directly on encrypted data (homomorphic encryption) is far too slow for language models.
- **Costs:** confidential GPUs cost more than standard ones, and the brain model is a step down from Claude today. Expect a few weeks of focused backend work.
- **Local option for power users:** a "home base" mode where a person's own Mac (32 GB or more) runs their Retro: a local full-duplex voice model (PersonaPlex 7B, about 5.3 GB) plus a 14 to 30B brain model.

## Reversible by design (Shaurya, 7 Dec 2:11 PM)

His ask: "Is there a way to make all of these changes that we have to the backend reversible? So like I want to test like what the difference is between our backend now and our like the backend with these changes."

Yes. The brain already works this way: the new episode planner sits behind `plannerV2For` (`src/pipelines/podcast.ts`) and the daily brief behind `DAILY_PLANNER=v2` / `DAILY_PLANNER_V2_USERS` (`src/briefs/run-daily-brief-v2.ts`), with the old path kept for comparison. Do the same for everything here:

1. **Additive migrations only.** New tables and nullable columns. No renames, no drops, no rewrites of existing rows. Each migration ships with a written undo (drop what it added). With the switch off, today's code never reads the new tables.
2. **One per-person switch.** `STRUCTURE_V1=on` for everyone, or `STRUCTURE_V1_USERS=<id,id>` for a few, like the planner switches. Off means today's exact path, byte for byte.
3. **Shadow mode first.** With the switch in `shadow`, the finders, checks, observer and director run and write only to their own tables. Nothing they produce reaches Retro's words, so it can run on real accounts with no risk.
4. **Side by side.** A compare route (`GET /compare/:userId`) builds the same output both ways: today's planner pick and episode script next to the director's agenda and script, plus the profile each path knows. It's the same kind of check as the founder audio check done for podcast-v2.
5. **Staging.** Both repos have `render.staging.yaml`. Run the new brain on staging against a copy of the founder's and the Eli persona's data before touching production.
6. **Kill switch.** Turning the switch off reverts instantly. The new rows stay, unread, so turning it back on loses nothing.
7. **One layer per PR**, so any single piece can be reverted on its own.

What to compare, old against new, per person:
- **Depth:** confirmed findings, and how many areas of life Retro may speak about.
- **Accuracy:** his yes rate on findings, rejections, and corrections in sessions.
- **Usefulness:** whether he finishes episodes and comes back for sessions.
- **Cost and speed:** model spend per person per day (spend ledger) and time to the first sharp question.

## Rules Codex must keep

- Facts and sources are never rewritten. New layers write derived rows with evidence ids.
- No claim without ids. A layer row with no live evidence renders empty.
- Only his words confirm a goal, start a commitment or start an action.
- Any why, blocker cause or future is register `asked`. Futures are spoken as questions, never predictions. Never tell him to quit his job.
- A model may propose and phrase. Selection and state changes are code.
- Speak from knowing: never ask what the data already answers.
- Every new job takes a lease, retries at most twice, and books spend in `spend_ledger`.
- Nothing destructive: no hard deletes, no force pushes.

## Decisions for Shaurya

1. Which option: A (recommended), B or C, or A with C's readable view.
2. Life areas: the fixed six above, or his own list per person from onboarding.
3. Proactive share: start at 80%?
4. Should horizons be visible in the app (a "where this could go" page) or only spoken in sessions?
5. Commitments from live sessions: save automatically and show him, or ask "want me to hold you to that?" each time.
