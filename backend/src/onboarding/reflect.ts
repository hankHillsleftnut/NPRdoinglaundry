import { z } from 'zod';
import { MAX_ANSWER_UNITS } from './profile.js';

/**
 * WK.onboarding-voice: the short line Retro says back after a spoken onboarding answer, before the next
 * question (founder, 12 Nov: "it speaks back to you as a little reflection of what you said").
 *
 * v0 is a PLACEHOLDER: plain templated code, no model call, nothing stored, nothing logged. It stays under
 * 20 words and never quotes more than 8 of the person's words. The app waits at most 3 s for it and says its
 * own "got it. thank you." otherwise, so this can never stall the conversation.
 *
 * TODO(O8): the brain fills this in. Replace `placeholderReflection` with a call to the brain's reflect route
 * (scopes/P2.O8.md), keep the same response shape with `placeholder: false`, keep the word cap and the
 * verbatim-quote cap as a check on what the brain returns, and fall back to the placeholder on any failure.
 * The same brain call feeds O8's "what we heard" summary.
 */

export const MAX_REFLECTION_WORDS = 20;
export const MAX_QUOTED_WORDS = 8;
/** The question line the app asked (the app owns the copy); long enough for any of them. */
export const MAX_QUESTION_UNITS = 500;

export const ReflectBody = z.object({
  question: z.string().trim().min(1).max(MAX_QUESTION_UNITS),
  answer: z.string().transform((s) => s.trim()).pipe(z.string().min(1).max(MAX_ANSWER_UNITS)),
}).strict();
export type ReflectBody = z.infer<typeof ReflectBody>;

export const ReflectResponse = z.object({ reflection: z.string(), placeholder: z.boolean() }).strict();
export type ReflectResponse = z.infer<typeof ReflectResponse>;

const FILLERS = new Set(['um', 'umm', 'uh', 'uhh', 'er', 'erm', 'hmm', 'hm', 'mm', 'ah', 'eh']);
const FILLER_WORDS = /\b(?:um+|uh+|erm?|hmm?|mm|ah|eh)\b[,.]?/g;
const DONT_KNOW = ["i don't know", 'i dont know', 'dunno', 'no idea', 'not sure', "i'm not sure", 'no clue'];
/** Self-corrections: the words after the last one are what the person meant. */
const CORRECTIONS = [/\bactually,? no\b/g, /\bno,? wait\b/g, /\bi mean\b/g, /\bscratch that\b/g, /\bsorry\b/g];
/** First person to second, so the line is said back to them ("i'm in london" -> "you're in london"). */
const SWAP: Record<string, string> = {
  i: 'you', "i'm": "you're", im: "you're", "i've": "you've", "i'd": "you'd", "i'll": "you'll", me: 'you', my: 'your',
  mine: 'yours', myself: 'yourself', am: 'are', was: 'were', we: 'you', "we're": "you're", our: 'your', us: 'you',
};

function words(text: string): string[] {
  return text.toLowerCase().replace(/’/g, "'").split(/\s+/).filter(Boolean);
}

function plain(word: string): string {
  return word.replace(/^[^a-z0-9']+|[^a-z0-9']+$/g, '');
}

/** What the person meant: after the last self-correction, without fillers, the first clause only. */
export function meant(answer: string): string[] {
  let text = answer.toLowerCase().replace(/\u2019/g, "'");
  let cut = 0;
  for (const marker of CORRECTIONS) {
    for (const match of text.matchAll(marker)) cut = Math.max(cut, (match.index ?? 0) + match[0].length);
  }
  if (cut > 0 && text.slice(cut).trim() !== '') text = text.slice(cut);
  text = text.replace(FILLER_WORDS, ' ');
  const clause = text.split(/[.!?;,\n]|\s(?:and|but|so|because)\s/).map((c) => c.trim()).find((c) => c !== '') ?? '';
  return words(clause).map(plain).filter((w) => w !== '' && !FILLERS.has(w));
}

/** The placeholder reflection: under 20 words, at most 8 of theirs, in Retro's lowercase voice. */
export function placeholderReflection(answer: string): string {
  const said = words(answer).map(plain).filter((w) => w !== '' && !FILLERS.has(w)).join(' ');
  if (said === '' || DONT_KNOW.includes(said)) return "that's okay. not knowing is an answer too.";
  const gist = meant(answer);
  if (gist.length === 0) return 'got it. thank you.';
  const quoted = gist.slice(0, MAX_QUOTED_WORDS).map((w) => SWAP[w] ?? w);
  if (gist.length <= 3) return `${quoted.join(' ')}. got it.`;
  return `so, ${quoted.join(' ')}. thank you for sharing that.`;
}

export function reflect(body: ReflectBody): ReflectResponse {
  return { reflection: placeholderReflection(body.answer), placeholder: true };
}
