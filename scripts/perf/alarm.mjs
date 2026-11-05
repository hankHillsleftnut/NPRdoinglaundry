import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export function alarm(today, alarms, reportPath, gh) {
  if (!alarms.length) return;
  const labels = JSON.parse(gh(['label', 'list', '--limit', '1000', '--json', 'name']));
  if (!labels.some(label => label.name === 'perf')) gh(['label', 'create', 'perf', '--description', 'Nightly app performance regression']);
  const issues = JSON.parse(gh(['issue', 'list', '--state', 'open', '--label', 'perf', '--limit', '1000', '--json', 'number,title']));
  for (const { metric, percent } of alarms) {
    if (!/^[A-Za-z0-9.]+$/.test(metric)) throw new Error('invalid metric');
    const title = `perf: ${metric} +${percent}% vs last week (nightly ${today.date})`;
    const existing = issues.find(issue => issue.title.startsWith(`perf: ${metric} +`));
    if (existing) {
      gh(['issue', 'comment', String(existing.number), '--body-file', reportPath]);
      // The tick reads the latest body; the comment also records this run in the timeline.
      gh(['issue', 'edit', String(existing.number), '--title', title, '--body-file', reportPath]);
    } else {
      gh(['issue', 'create', '--title', title, '--label', 'perf', '--body-file', reportPath]);
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [todayPath, alarmsPath, reportPath] = process.argv.slice(2);
  alarm(JSON.parse(readFileSync(todayPath)), JSON.parse(readFileSync(alarmsPath)), reportPath,
    args => execFileSync('gh', args, { encoding: 'utf8' }));
}
