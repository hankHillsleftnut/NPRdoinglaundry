/** Shared confidence thresholds for contract 02 §6 and contract 05 §3. */
export const SURENESS = [
  { below: 0.5, label: 'just a hunch' },
  { below: 0.8, label: 'fairly sure' },
  { below: Infinity, label: 'very sure' },
] as const;

type Sureness = typeof SURENESS[number]['label'];
interface TookItem {
  kind: 'fact' | 'answer' | 'pattern';
  id: string;
  text: string;
  sureness: Sureness;
}

export interface AgentTook {
  reading: string;
  items: unknown[];
}

/** Keep the brain's take order, leaving unnamed kinds and empty text out and counted. */
export function mapTook(raw: AgentTook): { response: { items: TookItem[]; reading: 'read' | 'waiting' }; dropped: number } {
  const items: TookItem[] = [];
  let dropped = 0;
  const reading = raw.reading === 'read' ? 'read' : 'waiting';
  for (const value of reading === 'read' ? raw.items : []) {
    const item = (value && typeof value === 'object' ? value : {}) as Record<string, unknown>;
    if ((item.kind !== 'fact' && item.kind !== 'answer' && item.kind !== 'pattern') || typeof item.text !== 'string' || !item.text.trim() || typeof item.id !== 'string') {
      dropped++;
      continue;
    }
    const confidence = typeof item.confidence === 'number' && Number.isFinite(item.confidence) ? item.confidence : 0;
    const sureness = SURENESS.find((level) => confidence < level.below)!.label;
    items.push({ kind: item.kind, id: item.id, text: item.text, sureness });
  }
  return { response: { items, reading }, dropped };
}
