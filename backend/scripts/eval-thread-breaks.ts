/**
 * Break detection against its bar (change 36). Reads the frozen test set in
 * tests/fixtures/gates/thread-breaks.json, runs the real models once per case,
 * and prints the scores for: the baseline (gap rule only), embedding only
 * (several cut-offs), judge only, and the shipped rule (gate + judge).
 *
 *   OPENAI_API_KEY=... ANTHROPIC_API_KEY=... npx tsx scripts/eval-thread-breaks.ts [embeddingModel] [judgeModel]
 *   BGE_DIR=<bge-small snapshot> npx tsx scripts/eval-thread-breaks.ts local-bge none    (no API, no keys)
 *
 * `local-bge` runs BAAI/bge-small-en-v1.5 on this machine (scripts/local-bge.ts);
 * judge `none` skips the model check (the judge rows then read as "never new").
 *
 * Invented messages only. Prints numbers and case ids, never keys.
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import Anthropic from '@anthropic-ai/sdk';
import OpenAI from 'openai';
import { BREAK_RULES, cosineDistance, wordCount } from '../src/threads/breaks.js';
import { providerBreakModels } from '../src/threads/break-models.js';
import { LocalBge } from './local-bge.js';

interface Case { id: string; label: 'same' | 'new'; thread: string[]; next: string }
interface Gates { bars: { falseBreaksMax: number; caughtBreaksMinRate: number; accuracyMin: number; addedLatencyP95MsMax: number }; cases: Case[] }

const gates = JSON.parse(readFileSync(join(__dirname, '..', 'tests', 'fixtures', 'gates', 'thread-breaks.json'), 'utf8')) as Gates;
const embeddingModel = process.argv[2] ?? 'text-embedding-3-small';
const judgeModel = process.argv[3] ?? 'claude-haiku-5-5';
const needsOpenAI = embeddingModel !== 'local-bge';
const needsAnthropic = judgeModel !== 'none';
const provider = providerBreakModels({
  openai: needsOpenAI ? new OpenAI() : ({} as OpenAI),
  anthropic: needsAnthropic ? new Anthropic() : ({} as Anthropic),
}, { embedding: embeddingModel, judge: judgeModel });
const local = needsOpenAI ? null : new LocalBge(process.env.BGE_DIR ?? '');
const models = {
  embed: local ? async (texts: string[]) => texts.map((t) => local.embed(t)) : provider.embed,
  judge: needsAnthropic ? provider.judge : async () => 'same' as const,
};

function score(name: string, predict: (c: Case & { d: number; j: 'same' | 'new' }) => boolean, rows: Array<Case & { d: number; j: 'same' | 'new' }>) {
  const same = rows.filter((r) => r.label === 'same'), fresh = rows.filter((r) => r.label === 'new');
  const falseBreaks = same.filter(predict).map((r) => r.id);
  const missed = fresh.filter((r) => !predict(r)).map((r) => r.id);
  const caught = (fresh.length - missed.length) / fresh.length;
  const accuracy = (rows.length - falseBreaks.length - missed.length) / rows.length;
  const pass = falseBreaks.length <= gates.bars.falseBreaksMax && caught >= gates.bars.caughtBreaksMinRate && accuracy >= gates.bars.accuracyMin;
  return { name, falseBreaks: falseBreaks.length, caught: Number(caught.toFixed(3)), accuracy: Number(accuracy.toFixed(3)), pass, falseBreakIds: falseBreaks, missedIds: missed };
}

const p95 = (xs: number[]) => [...xs].sort((a, b) => a - b)[Math.ceil(xs.length * 0.95) - 1] ?? 0;

async function main() {
  const rows: Array<Case & { d: number; j: 'same' | 'new'; embedMs: number; judgeMs: number }> = [];
  for (const c of gates.cases) {
    const signal = new AbortController().signal;
    const thread = c.thread.slice(-BREAK_RULES.contextMessages);
    const t0 = Date.now();
    const [a, b] = await models.embed([thread.join('\n'), c.next], { signal });
    const t1 = Date.now();
    const j = await models.judge(thread, c.next, { signal });
    const t2 = Date.now();
    rows.push({ ...c, d: Math.round(cosineDistance(a!, b!) * 1000) / 1000, j, embedMs: t1 - t0, judgeMs: t2 - t1 });
  }
  const short = (r: Case) => wordCount(r.next) < BREAK_RULES.minWords;
  const results = [
    score('baseline: gap rule only', () => false, rows),
    ...[0.45, 0.5, 0.55, 0.6, 0.65].map((t) => score(`embedding only, distance >= ${t}`, (r) => !short(r) && r.d >= t, rows)),
    score('judge only (every message)', (r) => !short(r) && r.j === 'new', rows),
    ...[0.35, 0.4, 0.45, 0.5].map((g) => score(`gate ${g} then judge`, (r) => !short(r) && r.d >= g && r.j === 'new', rows)),
  ];
  // Latency the shipped rule adds to a send: embedding always, judge only past the gate.
  const shipped = rows.map((r) => r.embedMs + (!short(r) && r.d >= BREAK_RULES.gate ? r.judgeMs : 0));
  const judged = rows.filter((r) => !short(r) && r.d >= BREAK_RULES.gate).length;
  const out = {
    ranAt: new Date().toISOString(), embeddingModel, judgeModel, cases: rows.length, rules: BREAK_RULES,
    distances: { same: rows.filter((r) => r.label === 'same').map((r) => [r.id, r.d]), new: rows.filter((r) => r.label === 'new').map((r) => [r.id, r.d]) },
    judgeSaidNew: rows.filter((r) => r.j === 'new').map((r) => r.id),
    latencyMs: { embedP95: p95(rows.map((r) => r.embedMs)), judgeP95: p95(rows.map((r) => r.judgeMs)), shippedAddedP95: p95(shipped), bar: gates.bars.addedLatencyP95MsMax },
    judgeCallsShare: Number((judged / rows.length).toFixed(3)),
    results,
  };
  const file = join(__dirname, '..', 'tests', 'fixtures', 'gates', `thread-breaks.result.${embeddingModel}.json`);
  writeFileSync(file, `${JSON.stringify(out, null, 2)}\n`);
  for (const r of results) console.log(`${r.pass ? 'PASS' : 'fail'}  ${r.name.padEnd(34)} falseBreaks=${r.falseBreaks} caught=${r.caught} accuracy=${r.accuracy}  missed=[${r.missedIds.join(',')}] false=[${r.falseBreakIds.join(',')}]`);
  console.log('latency', out.latencyMs, 'judge calls share', out.judgeCallsShare);
}

main().catch((err) => { console.error((err as Error).message.slice(0, 300)); process.exit(1); });
