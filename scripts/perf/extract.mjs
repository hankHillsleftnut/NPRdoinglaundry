import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { floors } from './compare.mjs';

export const median = values => {
  const sorted = values.filter(v => typeof v === 'number' && Number.isFinite(v)).sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length ? sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2 : undefined;
};
const unwrap = obj => {
  if (obj?._value !== undefined) return obj._value;
  if (obj?._values) return obj._values.map(unwrap);
  if (Array.isArray(obj)) return obj.map(unwrap);
  if (obj && typeof obj === 'object') return Object.fromEntries(Object.entries(obj).filter(([key]) => key !== '_type').map(([key, val]) => [key, unwrap(val)]));
  return obj;
};
const get = (object, path) => path.split('.').reduce((v, key) => v?.[key], object);
const set = (object, path, val) => {
  const parts = path.split('.');
  let parent = object;
  for (const key of parts.slice(0, -1)) parent = parent[key] ??= {};
  parent[parts.at(-1)] = val;
};

export function extract(input, metadata = {}) {
  const samples = {}, fallback = {};
  const append = (key, numbers) => { (samples[key] ??= []).push(...numbers); };
  function walk(node, test = '') {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach(n => walk(n, test)); return; }
    const name = node.testIdentifier ?? node.identifier ?? node.name ?? '';
    const match = String(name).match(/test(Launch|JournalScroll|DrawerScroll|LibraryScroll|TapToPlaying)/i);
    if (match) test = match[1][0].toLowerCase() + match[1].slice(1);
    if (node.name === 'perf.json' && node.content) {
      for (const line of node.content.trim().split('\n')) {
        const item = unwrap(JSON.parse(line));
        if (item.metrics) for (const key of [...Object.keys(floors), ...['journalScroll', 'drawerScroll', 'libraryScroll'].map(k => `${k}.hitchCount`)]) {
          const v = get(item.metrics, key);
          if (typeof v === 'number' && Number.isFinite(v)) fallback[key] = v;
        }
        if (item.measurements) walk(item.measurements, item.test);
      }
    }
    if (node.measurements && (node.displayName || node.identifier)) {
      const label = `${node.identifier ?? ''} ${node.displayName ?? ''}`.toLowerCase();
      let key;
      if (test === 'launch' && /launch/.test(label)) key = 'launchMs';
      if (test === 'tapToPlaying' && /clock|duration/.test(label)) key = 'tapToPlayingMs';
      if (test.endsWith('Scroll')) {
        if (/hitch.*(ratio|ms.*s)|hitchtime.*ratio/.test(label)) key = `${test}.hitchMsPerS`;
        else if (/hitch.*count|hitch.*number|number.*hitch/.test(label)) key = `${test}.hitchCount`;
        else if (/wall.*clock|clock.*time/.test(label)) key = `${test}.durationMs`;
      }
      if (key) {
        const unit = node.unitOfMeasurement ?? node.unit ?? '';
        const factor = key.endsWith('Ms') && /^(s|sec|seconds)$/i.test(unit) ? 1000 : 1;
        append(key, node.measurements.map(v => typeof v === 'object' ? v.value : v)
          .filter(v => v !== null && v !== '' && Number.isFinite(Number(v))).map(v => Number(v) * factor));
      }
    }
    Object.values(node).forEach(child => walk(child, test));
  }
  walk(unwrap(input));
  const metrics = {};
  for (const key of new Set([...Object.keys(samples), ...Object.keys(fallback), ...Object.keys(floors)])) {
    const number = median(samples[key] ?? []) ?? fallback[key];
    if (number === undefined) throw new Error(`missing metric: ${key}`);
    set(metrics, key, number);
  }
  return { date: new Date().toISOString().slice(0, 10), sha: '', device: 'iPhone 17 Pro', ...metadata, metrics };
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [bundle, output] = process.argv.slice(2);
  if (!bundle || !output) throw new Error('usage: extract.mjs <xcresult> <out/perf.json>');
  const getObject = id => JSON.parse(execFileSync('xcrun', ['xcresulttool', 'get', 'object', '--legacy', '--format', 'json', '--path', bundle, ...(id ? ['--id', id] : [])], { maxBuffer: 64 * 1024 * 1024 }));
  const documents = [], seen = new Set();
  const visit = object => {
    documents.push(object);
    const scan = node => {
      if (!node || typeof node !== 'object') return;
      for (const [key, val] of Object.entries(node)) {
        const id = val?.id?._value;
        if (['testsRef', 'summaryRef'].includes(key) && id && !seen.has(id)) { seen.add(id); visit(getObject(id)); }
        scan(val);
      }
    };
    scan(object);
  };
  visit(getObject());
  // Attachment payloads have their own object IDs. Export them even when the metrics schema changes.
  const attachments = [];
  const scanAttachments = node => {
    if (!node || typeof node !== 'object') return;
    if (node.name?._value === 'perf.json' && node.payloadRef?.id?._value) {
      const id = node.payloadRef.id._value;
      const path = join(dirname(output), `attachment-${attachments.length}.json`);
      execFileSync('xcrun', ['xcresulttool', 'export', 'object', '--legacy', '--type', 'file', '--path', bundle, '--id', id, '--output-path', path]);
      attachments.push({ name: 'perf.json', content: readFileSync(path, 'utf8') });
    }
    Object.values(node).forEach(scanAttachments);
  };
  mkdirSync(dirname(output), { recursive: true });
  documents.forEach(scanAttachments);
  const metadata = JSON.parse(readFileSync(join(dirname(output), 'run.json'), 'utf8'));
  writeFileSync(output, JSON.stringify(extract({ documents, attachments }, metadata), null, 2) + '\n');
}
