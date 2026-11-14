import type { PGlite } from '@electric-sql/pglite' with { 'resolution-mode': 'import' };
import type { BriefDbClient, BriefFilter, BriefQueryResult } from '../../src/briefs/store.js';

/**
 * The supabase-js builder calls the brief store makes, answered by real SQL on
 * PGlite: `from().select().eq().lt().order().limit().maybeSingle()` and
 * `from().update().eq().select().maybeSingle()`. One code path in tests and in
 * production; a filter the store adds is a WHERE clause here, so a dropped
 * `eq('user_id')` shows up as another person's rows, never as a passing test.
 * Anything outside that subset throws.
 */
export function pgliteQuery(db: PGlite): BriefDbClient {
  const ident = (s: string) => {
    if (!/^[a-z_][a-z0-9_]*$/.test(s)) throw new Error(`pglite-query: bad identifier ${s}`);
    return `"${s}"`;
  };
  // A PostgREST column: `col`, `col->key` (one jsonb key) or `alias:col->key`, rendered as the SQL PostgREST would run.
  const column = (c: string) => {
    const m = /^(?:([a-z_][a-z0-9_]*):)?([a-z_][a-z0-9_]*)(?:->([a-z_][a-z0-9_]*))?$/.exec(c.trim());
    if (!m) throw new Error(`pglite-query: bad column ${c}`);
    const [, alias, col, key] = m;
    return `${ident(col!)}${key ? `->'${key}'` : ''}${alias ? ` AS ${ident(alias)}` : ''}`;
  };
  const columns = (cols: string) => cols.split(',').map(column).join(', ');
  const asResult = async (sql: string, params: unknown[], single: boolean): Promise<BriefQueryResult> => {
    try {
      const { rows } = await db.query<Record<string, unknown>>(sql, params);
      if (single) {
        if (rows.length > 1) return { data: null, error: { code: 'PGRST116', message: 'more than one row' } };
        return { data: rows[0] ?? null, error: null };
      }
      return { data: rows, error: null };
    } catch (e) {
      return { data: null, error: { code: (e as { code?: string }).code ?? 'unknown' } };
    }
  };

  function filter(table: string, cols: string): BriefFilter {
    const where: string[] = [];
    const params: unknown[] = [];
    const order: string[] = [];
    let limitN: number | null = null;
    const bind = (v: unknown) => { params.push(v); return `$${params.length}`; };
    const sql = () => `SELECT ${columns(cols)} FROM ${ident(table)}${where.length ? ` WHERE ${where.join(' AND ')}` : ''}${order.length ? ` ORDER BY ${order.join(', ')}` : ''}${limitN !== null ? ` LIMIT ${limitN}` : ''}`;
    const self: BriefFilter & { not(column: string, operator: 'is', value: null): BriefFilter; in(column: string, values: unknown[]): BriefFilter; is(column: string, value: null): BriefFilter } = {
      in(c, values) { where.push(`${ident(c)} = ANY(${bind(values)})`); return self; },
      is(c, value) { if (value !== null) throw new Error('pglite-query: unsupported is filter'); where.push(`${ident(c)} IS NULL`); return self; },
      eq(c, v) { where.push(`${ident(c)} = ${bind(v)}`); return self; },
      not(c, operator, value) {
        if (operator !== 'is' || value !== null) throw new Error('pglite-query: unsupported not filter');
        where.push(`${ident(c)} IS NOT NULL`);
        return self;
      },
      lt(c, v) { where.push(`${ident(c)} < ${bind(v)}`); return self; },
      order(c, o) { order.push(`${ident(c)} ${o.ascending ? 'ASC' : 'DESC'}`); return self; },
      limit(n) { limitN = Math.max(0, Math.floor(n)); return self; },
      maybeSingle() { return asResult(sql(), params, true); },
      then(onFulfilled, onRejected) { return asResult(sql(), params, false).then(onFulfilled, onRejected); },
    };
    return self;
  }

  return {
    from(table) {
      return {
        select: (cols) => filter(table, cols),
        update(values) {
          return {
            eq(column, value) {
              return {
                select(cols) {
                  return {
                    maybeSingle() {
                      const keys = Object.keys(values);
                      const sets = keys.map((k, i) => `${ident(k)} = $${i + 1}`).join(', ');
                      return asResult(`UPDATE ${ident(table)} SET ${sets} WHERE ${ident(column)} = $${keys.length + 1} RETURNING ${columns(cols)}`, [...keys.map((k) => values[k]), value], true);
                    },
                  };
                },
              };
            },
          };
        },
      };
    },
  };
}
