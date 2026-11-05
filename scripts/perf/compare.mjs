import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export const floors = {
  launchMs: 100,
  'journalScroll.hitchMsPerS': 1, 'journalScroll.durationMs': 200,
  'drawerScroll.hitchMsPerS': 1, 'drawerScroll.durationMs': 200,
  'libraryScroll.hitchMsPerS': 1, 'libraryScroll.durationMs': 200,
  tapToPlayingMs: 50,
};
const value = (run, key) => key.split('.').reduce((v, k) => v?.[k], run?.metrics);
const valid = v => typeof v === 'number' && Number.isFinite(v) && v >= 0;

export function compare(today, week, yesterday) {
  const lines = [`# Performance nightly ${today.date}`, '', `SHA: ${today.sha}`, `Device: ${today.device}`, `Load average: ${today.loadAverage ?? 'unavailable'}`, ''];
  const errors = [];
  for (const [label, run] of [['today', today], ['last week', week]]) {
    if (!run) continue;
    for (const key of Object.keys(floors)) if (!valid(value(run, key))) errors.push(`${label} missing metric: ${key}`);
  }
  if (week && (Date.parse(`${today.date}T00:00:00Z`) - Date.parse(`${week.date}T00:00:00Z`) !== 7 * 86400000 || today.device !== week.device)) {
    errors.push('last week must be exactly 7 days earlier on the same device');
  }
  if (errors.length) return { code: 2, alarms: [], report: lines.concat(errors).join('\n') + '\n' };
  const noisy = today.loadAverage > 4;
  if (noisy) lines.push('noisy host, no alarm', '');
  if (!week) lines.push('baseline week, no alarm', '');
  lines.push('| Metric | Today | Last week | Change | Yesterday | Result |', '| --- | ---: | ---: | ---: | ---: | --- |');
  const alarms = [];
  for (const [key, floor] of Object.entries(floors)) {
    const now = value(today, key), old = value(week, key);
    const delta = week ? now - old : 0;
    const percent = week ? (old === 0 ? (now > 0 ? Infinity : 0) : delta / old * 100) : 0;
    const alarm = week && !noisy && percent > 20 && delta > floor;
    if (alarm) alarms.push({ metric: key, percent: Number.isFinite(percent) ? Math.round(percent) : 'infinity' });
    const result = alarm ? 'ALARM' : week && percent > 20 && delta <= floor ? 'within floor' : 'ok';
    lines.push(`| ${key} | ${now} | ${week ? old : '—'} | ${week ? `${Number.isFinite(percent) ? percent.toFixed(1) : 'infinity'}%` : '—'} | ${valid(value(yesterday, key)) ? value(yesterday, key) : '—'} | ${result} |`);
  }
  // Machine-readable numbers let the offline tick consume the exact report attached to the issue.
  const record = { date: today.date, sha: today.sha, metrics: today.metrics, alarms };
  lines.push('', `<!-- perf ${JSON.stringify(record)} -->`, '');
  return { code: alarms.length ? 1 : 0, alarms, report: lines.join('\n') };
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [todayPath, weekPath, flag, yesterdayPath] = process.argv.slice(2);
  if (!todayPath) throw new Error('usage: compare.mjs <today.json> <lastWeek.json> [--yesterday y.json]');
  const read = path => {
    try { return JSON.parse(readFileSync(path, 'utf8')); }
    catch (error) { if (error.code === 'ENOENT') return null; throw error; }
  };
  const today = read(todayPath);
  if (!today) throw new Error('today.json is required');
  const result = compare(today, weekPath ? read(weekPath) : null, flag === '--yesterday' ? read(yesterdayPath) : null);
  writeFileSync(join(dirname(todayPath), 'report.md'), result.report);
  writeFileSync(join(dirname(todayPath), 'alarms.json'), JSON.stringify(result.alarms));
  process.exitCode = result.code;
}
