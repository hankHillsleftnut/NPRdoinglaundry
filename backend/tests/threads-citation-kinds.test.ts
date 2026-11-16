/**
 * Review 4 (H3): the same leak came back three times through a citation kind no check knew
 * (turn, fact, saved). thread_reply_finish (041) now fails closed: only allow-listed kinds can be
 * stored, each checked against the table its id lives in. This fails when the backend can pass a
 * kind (mapUsed's SOURCE_KINDS) that the finish neither checks nor refuses.
 * The brain has the same test against its conversation_reply_save (retrospect-agent tests/citation-kinds.test.ts).
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { SOURCE_KINDS, sourceKindOf, storableUsed } from '../src/conversation/doors.js';

const sql = readFileSync(join(__dirname, '..', '..', 'supabase', 'migrations', '041_journal_threads.sql'), 'utf8');
const start = sql.indexOf('CREATE OR REPLACE FUNCTION thread_reply_finish(');
const finish = sql.slice(start, sql.indexOf('\n$$;', start));
/** Kinds that can never be checked: refused (stored as silent). */
const REFUSED = new Set(['turn']);
const TABLE: Record<string, string> = { entry: 'raw_content', fact: 'assertions', answer: 'question_answers', pattern: 'behavior_patterns', saved: 'reference_items' };

test('every kind the backend can store is either checked against its table or refused; unknown kinds are refused', () => {
  const allow = finish.match(/NOT IN \(([^)]*)\)/);
  assert.ok(allow, 'thread_reply_finish has an allow-list');
  const allowed = [...allow[1]!.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]!);
  for (const kind of SOURCE_KINDS) {
    if (REFUSED.has(kind)) { assert.ok(!allowed.includes(kind), `${kind} is refused`); continue; }
    assert.ok(allowed.includes(kind), `${kind} is on the allow-list`);
    assert.ok(TABLE[kind], `${kind} has a table to check (add it here and in 041)`);
    const checked = kind === 'entry'
      ? /'entry'[^]*?NOT EXISTS \(SELECT 1 FROM raw_content\b[^]*?entry_tombstones/.test(finish)
      : new RegExp(`\\('${kind}', '${TABLE[kind]}'\\)`).test(finish);
    assert.ok(checked, `${kind} is checked against ${TABLE[kind]}`);
  }
  for (const kind of allowed) assert.ok(TABLE[kind], `allow-listed ${kind} is checked`);
});

test('review 5 M6: every kind the brain can cite (the shared contract fixture) maps to a kind the finish checks or refuses', () => {
  const fixture = JSON.parse(readFileSync(join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02', 'citation-kinds.json'), 'utf8')) as { kinds: string[] };
  assert.ok(fixture.kinds.length > 0);
  for (const kind of fixture.kinds) {
    const mapped = sourceKindOf(kind);
    assert.ok(mapped, `the brain's ${kind} maps to an app kind (add it to sourceKindOf, and a check to 041)`);
    assert.ok((SOURCE_KINDS as readonly string[]).includes(mapped));
    assert.deepEqual(storableUsed([{ kind, id: 'x1' }]), [{ kind: mapped, id: 'x1' }]);
  }
});

test('review 5 M6: a reply whose used has an unknown kind, no id, or isn\'t a list can\'t be stored as is', () => {
  for (const bad of [[{ kind: 'goal', id: 'g1' }], [{ kind: 'fact', id: 'f1' }, { kind: 'goal', id: 'g1' }], [{ kind: 'fact' }], [{ id: 'f1' }], [null], {}, 'x', null, undefined]) {
    assert.equal(storableUsed(bad), null, JSON.stringify(bad));
  }
  assert.deepEqual(storableUsed([]), []);
  assert.deepEqual(storableUsed([{ kind: 'raw_content', id: 'r1' }, { kind: 'item', id: 'r1' }]), [{ kind: 'entry', id: 'r1' }], 'raw_content and item are entries');
});
