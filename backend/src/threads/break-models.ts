import type Anthropic from '@anthropic-ai/sdk';
import type OpenAI from 'openai';
import { JUDGE_SYSTEM, judgePrompt, parseVerdict, type BreakModels } from './breaks.js';

/**
 * USD per million tokens, for the spend ledger. Haiku 5.5 as the brain's price table has it
 * (retrospect-agent src/pipelines/trace.ts); embeddings at OpenAI's list prices. An unknown model is
 * priced high on purpose, so it can't slip under the cap.
 */
export const BREAK_PRICES: Record<string, { in: number; out: number }> = {
  'claude-haiku-5-5': { in: 0.1, out: 0.5 },
  'text-embedding-3-small': { in: 0.02, out: 0 },
  'text-embedding-3-large': { in: 0.13, out: 0 },
};
const FALLBACK_PRICE = { in: 5, out: 25 };
export const priceOf = (model: string, inTokens: number, outTokens: number) => {
  const p = BREAK_PRICES[model] ?? FALLBACK_PRICE;
  return (inTokens * p.in + outTokens * p.out) / 1_000_000;
};

/**
 * The two checks behind break detection, on today's providers (OpenAI for the
 * embedding, as everywhere else in this repo; a small Claude model for the
 * judge). Chosen by scripts/eval-thread-breaks.ts against the bar.
 */
export const BREAK_MODELS = {
  embedding: 'text-embedding-3-small',
  judge: 'claude-haiku-5-5',
} as const;

export function providerBreakModels(clients: { openai: Pick<OpenAI, 'embeddings'>; anthropic: Pick<Anthropic, 'messages'> }, models: { embedding: string; judge: string } = BREAK_MODELS): BreakModels {
  return {
    async embed(texts, { signal, onCost }) {
      const r = await clients.openai.embeddings.create({ model: models.embedding, input: texts }, { signal });
      onCost?.({ model: models.embedding, usd: priceOf(models.embedding, r.usage?.total_tokens ?? 0, 0) });
      return [...r.data].sort((a, b) => a.index - b.index).map((d) => d.embedding);
    },
    async judge(thread, next, { signal, onCost }) {
      const r = await clients.anthropic.messages.create({
        model: models.judge,
        max_tokens: 5,
        system: JUDGE_SYSTEM,
        messages: [{ role: 'user', content: judgePrompt(thread, next) }],
      }, { signal });
      onCost?.({ model: models.judge, usd: priceOf(models.judge, r.usage?.input_tokens ?? 0, r.usage?.output_tokens ?? 0) });
      const text = r.content.map((c) => (c.type === 'text' ? c.text : '')).join('');
      return parseVerdict(text);
    },
  };
}

