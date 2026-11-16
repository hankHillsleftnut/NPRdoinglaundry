/**
 * When does a new journal message start a new thread? (change 36, F137)
 *
 * The journal is one endless thread on the phone. The server cuts it into
 * topics: a message starts a new thread after a long gap, or when it is
 * clearly about something else. Cut wrongly and a thought is split in two,
 * which is the failure people notice, so the topic rule leans hard towards
 * "same":
 *
 *   no earlier thread                      -> new ('first')
 *   gap since the thread's last message    -> new ('gap')        by the person's clock
 *   fewer than MIN_WORDS words             -> same               ("ok", "haha": distance is noise)
 *   embedding distance < GATE              -> same               no model call
 *   otherwise one small-model check        -> its verdict ('topic' when new)
 *   the check failed or timed out          -> distance >= FALLBACK ? new : same
 *
 * The bar this was held to, and the numbers, are in
 * tests/fixtures/gates/thread-breaks.json and scripts/eval-thread-breaks.ts.
 * The numbers are tuned there, nowhere else. Nothing here logs or stores the
 * words: `detail` carries numbers and the verdict only.
 *
 * Local-AI note: both checks are behind `BreakModels`, so an on-device or
 * self-hosted embedder and judge can replace OpenAI and Anthropic without
 * touching the rule.
 */

export type BreakReason = 'first' | 'gap' | 'topic' | 'manual';

export interface BreakDetail {
  /** Seconds since the thread's last message, by the person's clock; null for a first thread. */
  gapSeconds: number | null;
  /** 1 - cosine similarity between the thread's recent words and the new message; null when not measured. */
  distance: number | null;
  /** The small model's verdict, when it was asked. */
  judge: 'same' | 'new' | 'failed' | null;
  /** Which rule decided. */
  rule: 'first' | 'gap' | 'short' | 'gate' | 'judge' | 'fallback' | 'no_embedding' | 'topic_off' | 'spend_capped';
}

export interface BreakDecision {
  /** True: the message starts a new thread. */
  breaks: boolean;
  reason: BreakReason | null;
  detail: BreakDetail;
  /** What the model calls cost (for the spend cap and ledger); empty when none was made. */
  cost?: CostLine[];
}

/** One model call's price, as the brain's spend ledger records it. */
export interface CostLine { model: string; usd: number }

/** The tail of the person's journal: the thread a message joins unless it breaks. */
export interface JournalTail {
  threadId: string;
  /** The latest moment in the thread (the person's own moment on their messages), ISO. */
  lastAtIso: string;
  /** The person's most recent messages in it, oldest first (at most CONTEXT_MESSAGES). */
  recent: string[];
}

export interface BreakModels {
  /** One vector per input, same order. `onCost` hears the call's price once it is known. */
  embed(texts: string[], opts: { signal: AbortSignal; onCost?: (line: CostLine) => void }): Promise<number[][]>;
  /** Is `next` clearly about something other than `thread`? */
  judge(thread: string[], next: string, opts: { signal: AbortSignal; onCost?: (line: CostLine) => void }): Promise<'same' | 'new'>;
}

export const BREAK_RULES = {
  /** A gap this long by the person's clock starts a new thread. */
  gapSeconds: 6 * 3600,
  /** Under this many words a message never breaks on topic. */
  minWords: 4,
  /** How many of the person's recent messages stand for the thread's topic. */
  contextMessages: 3,
  /** Below this distance the message is the same topic, and no model is asked. */
  gate: 0.45,
  /** When the model check fails, break only at or above this distance. */
  fallback: 0.75,
  /** Time budgets for the send path (the bar: p95 added latency <= 1.5 s). */
  embedTimeoutMs: 1500,
  judgeTimeoutMs: 2500,
} as const;

export type BreakRules = { -readonly [K in keyof typeof BREAK_RULES]: number };

export const wordCount = (text: string) => text.trim().split(/\s+/u).filter(Boolean).length;

export function cosineDistance(a: number[], b: number[]): number {
  if (a.length === 0 || a.length !== b.length) throw new Error('cosineDistance: vectors differ in length');
  let dot = 0, na = 0, nb = 0;
  for (let i = 0; i < a.length; i += 1) {
    const x = a[i]!, y = b[i]!;
    dot += x * y; na += x * x; nb += y * y;
  }
  if (na === 0 || nb === 0) return 1;
  return 1 - dot / Math.sqrt(na * nb);
}

/** The clock rules alone (pure): first thread, gap, short message. null: the topic check decides. */
export function clockDecision(tail: JournalTail | null, nextAtIso: string, nextText: string, rules: BreakRules = BREAK_RULES): BreakDecision | null {
  if (!tail) return { breaks: true, reason: 'first', detail: { gapSeconds: null, distance: null, judge: null, rule: 'first' } };
  const gapSeconds = Math.max(0, Math.round((Date.parse(nextAtIso) - Date.parse(tail.lastAtIso)) / 1000));
  if (gapSeconds >= rules.gapSeconds) return { breaks: true, reason: 'gap', detail: { gapSeconds, distance: null, judge: null, rule: 'gap' } };
  if (wordCount(nextText) < rules.minWords || tail.recent.length === 0) {
    return { breaks: false, reason: null, detail: { gapSeconds, distance: null, judge: null, rule: 'short' } };
  }
  return null;
}

async function withTimeout<T>(ms: number, work: (signal: AbortSignal) => Promise<T>): Promise<T> {
  const controller = new AbortController();
  let timer: NodeJS.Timeout | undefined;
  try {
    return await Promise.race([
      work(controller.signal),
      new Promise<never>((_, reject) => { timer = setTimeout(() => { controller.abort(); reject(new Error('timeout')); }, ms); }),
    ]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/**
 * The whole decision. Never throws: a failed embedding keeps the message in the
 * thread (a missed break is the cheap mistake), a failed judge falls back to the
 * distance alone.
 */
export async function detectBreak(input: { tail: JournalTail | null; nextText: string; nextAtIso: string }, models: BreakModels, rules: BreakRules = BREAK_RULES): Promise<BreakDecision> {
  const clock = clockDecision(input.tail, input.nextAtIso, input.nextText, rules);
  if (clock) return clock;
  const cost: CostLine[] = [];
  const onCost = (line: CostLine) => { cost.push(line); };
  const decided = await topicDecision(input, models, rules, onCost);
  return { ...decided, cost };
}

async function topicDecision(input: { tail: JournalTail | null; nextText: string; nextAtIso: string }, models: BreakModels, rules: BreakRules, onCost: (line: CostLine) => void): Promise<BreakDecision> {
  const tail = input.tail!;
  const gapSeconds = Math.max(0, Math.round((Date.parse(input.nextAtIso) - Date.parse(tail.lastAtIso)) / 1000));
  const thread = tail.recent.slice(-rules.contextMessages);

  let distance: number;
  try {
    const [a, b] = await withTimeout(rules.embedTimeoutMs, (signal) => models.embed([thread.join('\n'), input.nextText], { signal, onCost }));
    if (!a || !b) throw new Error('embed: missing vector');
    distance = Math.round(cosineDistance(a, b) * 1000) / 1000;
  } catch {
    return { breaks: false, reason: null, detail: { gapSeconds, distance: null, judge: null, rule: 'no_embedding' } };
  }
  if (distance < rules.gate) return { breaks: false, reason: null, detail: { gapSeconds, distance, judge: null, rule: 'gate' } };

  try {
    const verdict = await withTimeout(rules.judgeTimeoutMs, (signal) => models.judge(thread, input.nextText, { signal, onCost }));
    return { breaks: verdict === 'new', reason: verdict === 'new' ? 'topic' : null, detail: { gapSeconds, distance, judge: verdict, rule: 'judge' } };
  } catch {
    const breaks = distance >= rules.fallback;
    return { breaks, reason: breaks ? 'topic' : null, detail: { gapSeconds, distance, judge: 'failed', rule: 'fallback' } };
  }
}

/** The judge's instructions. Leans to "same": only a clear change of subject is "new". */
export const JUDGE_SYSTEM = `You sort a person's private journal into threads. You see their recent messages in the current thread and their new message.
Answer "new" only if the new message is clearly about a different subject, so it belongs in a thread of its own.
Answer "same" if it continues, reacts to, follows up on, or is a next step of the thread, or if you are unsure.
Reply with exactly one word: same or new.`;

export function judgePrompt(thread: string[], next: string): string {
  return `CURRENT THREAD (oldest first)\n${thread.map((t) => `- ${t}`).join('\n')}\n\nNEW MESSAGE\n${next}`;
}

/** The model's one word; anything else reads as "same" (the cheap mistake). */
export function parseVerdict(text: string): 'same' | 'new' {
  return /^\W*new\b/i.test(text.trim()) ? 'new' : 'same';
}
