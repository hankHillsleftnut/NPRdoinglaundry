import type { PGlite } from '@electric-sql/pglite' with { 'resolution-mode': 'import' };
import type { ConversationDbClient } from '../../src/conversation/store.js';
import { pgliteRpc } from './pglite-rpc.js';

/**
 * The brain's `conversation_turns` (retrospect-agent `150_conversation_turns.sql`,
 * plus brain165's nullable client key/completion/pointer columns, matching
 * their checks and foreign key), which the conversation door reads to
 * recover a send whose answer was lost. The backend's migration 031 (the
 * `conversation_sends` table and functions) is applied by freshDatabase; the
 * person's words also go to `raw_content` in the brain, a table the backend's
 * own migrations already create.
 */
export const AGENT_CONVERSATION_TABLES_SQL = `
  CREATE TABLE IF NOT EXISTS conversation_turns (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role        TEXT NOT NULL CHECK (role IN ('person', 'companion')),
    text        TEXT NOT NULL,
    raw_content_id UUID REFERENCES raw_content(id) ON DELETE SET NULL,
    client_turn_id UUID,
    reply_state TEXT CHECK (reply_state IN ('pending', 'complete')),
    reply_turn_id UUID REFERENCES conversation_turns(id) ON DELETE SET NULL,
    used        JSONB NOT NULL DEFAULT '[]',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX IF NOT EXISTS idx_conversation_turns_user_time ON conversation_turns (user_id, created_at DESC);
  ALTER TABLE conversation_turns ENABLE ROW LEVEL SECURITY;
  REVOKE ALL ON conversation_turns FROM PUBLIC, anon, authenticated;
  GRANT SELECT, INSERT, UPDATE, DELETE ON conversation_turns TO service_role;
`;

export async function createAgentConversationTables(db: PGlite): Promise<void> {
  await db.exec(AGENT_CONVERSATION_TABLES_SQL);
}

/** Writes turns the way the brain's `converse` does (the person's words, then its reply 1 ms later). */
export async function insertTurn(db: PGlite, turn: { userId: string; role: 'person' | 'companion'; text: string; at: string; used?: unknown }): Promise<void> {
  await db.query(
    `INSERT INTO conversation_turns (user_id, role, text, used, created_at) VALUES ($1, $2, $3, $4::jsonb, $5)`,
    [turn.userId, turn.role, turn.text, JSON.stringify(turn.used ?? []), turn.at],
  );
}

/**
 * The supabase-js calls the conversation store makes, on real SQL: `rpc` with
 * named arguments (the functions of migration 031) and owner-scoped
 * selects on `conversation_turns`, `raw_content` and `entry_tombstones`
 * (`eq`, `ilike`, `gte`, `order`, `limit`). Every `eq`
 * is a WHERE clause, so a dropped `eq('user_id')` shows up as another person's
 * turns. `asService` runs each call as service_role, as production does.
 */
export function pgliteConversation(db: PGlite, asService: <T>(fn: () => Promise<T>) => Promise<T>): ConversationDbClient {
  const rpc = pgliteRpc(db);
  const ident = (s: string) => {
    if (!/^[a-z_][a-z0-9_]*$/.test(s)) throw new Error(`pglite-conversation: bad identifier ${s}`);
    return `"${s}"`;
  };
  return {
    rpc: (fn, args) => asService(async () => rpc.rpc(fn, Object.fromEntries(Object.entries(args).map(([k, v]) => [k, v !== null && typeof v === 'object' ? JSON.stringify(v) : v])))),
    from(table) {
      if (table !== 'conversation_turns' && table !== 'raw_content' && table !== 'entry_tombstones') throw new Error(`pglite-conversation: ${table} is not read`);
      return {
        select(columns) {
          const cols = columns.split(',').map((c) => ident(c.trim())).join(', ');
          const where: string[] = [];
          const params: unknown[] = [];
          const order: string[] = [];
          let max: number | null = null;
          const run = () => asService(async () => {
            const sql = `SELECT ${cols} FROM ${ident(table)}${where.length ? ` WHERE ${where.join(' AND ')}` : ''}${order.length ? ` ORDER BY ${order.join(', ')}` : ''}${max !== null ? ` LIMIT ${max}` : ''}`;
            try {
              const { rows } = await db.query(sql, params);
              return { data: rows as unknown, error: null };
            } catch (e) {
              return { data: null, error: { code: (e as { code?: string }).code ?? 'unknown' } };
            }
          });
          const self = {
            eq(c: string, v: unknown) { params.push(v); where.push(`${ident(c)} = $${params.length}`); return self; },
            ilike(c: string, v: string) { params.push(v); where.push(`${ident(c)} ILIKE $${params.length}`); return self; },
            gte(c: string, v: unknown) { params.push(v); where.push(`${ident(c)} >= $${params.length}`); return self; },
            order(c: string, o: { ascending: boolean }) { order.push(`${ident(c)} ${o.ascending ? 'ASC' : 'DESC'}`); return self; },
            limit(n: number) { max = Math.max(0, Math.floor(n)); return self; },
            then: <A, B>(f?: ((v: { data: unknown; error: { code?: string } | null }) => A | PromiseLike<A>) | null, r?: ((e: unknown) => B | PromiseLike<B>) | null) => run().then(f, r),
          };
          return self;
        },
      };
    },
  };
}
