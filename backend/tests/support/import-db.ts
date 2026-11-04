import assert from 'node:assert/strict';
import type { PGlite } from './database.js';
import type { ImportDbClient, ImportQuery } from '../../src/imports/store.js';

/** The imports store's PostgREST subset, executed on real SQL (including uniqueness races). */
export function importDb(db: PGlite): ImportDbClient {
  const ident = (name: string) => { assert.match(name, /^[a-z_][a-z0-9_]*$/); return `"${name}"`; };
  return { from(table) {
    assert.ok(['integration_connections', 'integration_imports'].includes(table));
    function query(operation: 'select' | 'insert' | 'update' | 'upsert', values: Record<string, unknown> = {}, options?: { onConflict: string; ignoreDuplicates: boolean }, initialColumns = '*'): ImportQuery {
      const params: unknown[] = [];
      const where: string[] = [];
      let cols = initialColumns;
      const bind = (value: unknown) => { params.push(value); return `$${params.length}`; };
      const keys = Object.keys(values);
      const bound = keys.map((key) => bind(values[key]));
      const execute = async (single: boolean) => {
        const columns = cols === '*' ? '*' : cols.split(',').map(ident).join(',');
        const condition = where.length ? ` WHERE ${where.join(' AND ')}` : '';
        let sql: string;
        if (operation === 'select') sql = `SELECT ${columns} FROM ${ident(table)}${condition}`;
        else if (operation === 'update') sql = `UPDATE ${ident(table)} SET ${keys.map((key, i) => `${ident(key)}=${bound[i]}`).join(',')}${condition} RETURNING ${columns}`;
        else sql = `INSERT INTO ${ident(table)} (${keys.map(ident).join(',')}) VALUES (${bound.join(',')})${options ? ` ON CONFLICT (${options.onConflict.split(',').map(ident).join(',')}) DO NOTHING` : ''} RETURNING ${columns}`;
        try {
          const { rows } = await db.query(sql, params);
          if (single && rows.length > 1) return { data: null, error: { code: 'PGRST116' } };
          return { data: single ? rows[0] ?? null : rows, error: null };
        } catch (err) { return { data: null, error: { code: (err as { code?: string }).code } }; }
      };
      const q: ImportQuery = {
        eq(key, value) { where.push(`${ident(key)}=${bind(value)}`); return q; },
        in(key, values) { where.push(`${ident(key)} IN (${values.map(bind).join(',')})`); return q; },
        select(columns) { cols = columns; return q; },
        maybeSingle: () => execute(true),
        then: (ok, fail) => execute(false).then(ok, fail),
      };
      return q;
    }
    return {
      select: (cols) => query('select', {}, undefined, cols),
      insert: (values) => query('insert', values),
      upsert: (values, options) => query('upsert', values, options),
      update: (values) => query('update', values),
    };
  } };
}
