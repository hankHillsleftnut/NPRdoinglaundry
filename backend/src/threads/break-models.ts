import type Anthropic from '@anthropic-ai/sdk';
import type OpenAI from 'openai';
import { JUDGE_SYSTEM, judgePrompt, parseVerdict, type BreakModels } from './breaks.js';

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
    async embed(texts, { signal }) {
      const r = await clients.openai.embeddings.create({ model: models.embedding, input: texts }, { signal });
      return [...r.data].sort((a, b) => a.index - b.index).map((d) => d.embedding);
    },
    async judge(thread, next, { signal }) {
      const r = await clients.anthropic.messages.create({
        model: models.judge,
        max_tokens: 5,
        system: JUDGE_SYSTEM,
        messages: [{ role: 'user', content: judgePrompt(thread, next) }],
      }, { signal });
      const text = r.content.map((c) => (c.type === 'text' ? c.text : '')).join('');
      return parseVerdict(text);
    },
  };
}

