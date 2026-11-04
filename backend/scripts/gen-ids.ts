import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import {
  DIAGNOSTIC_CONTROLS, DIAGNOSTIC_FAILURES, DIAGNOSTIC_SCREENS,
  DIAGNOSTIC_SHEETS, V2_ROUTE_TEMPLATES,
} from '../src/diagnostics/ids.js';

export const IDS = {
  routes: V2_ROUTE_TEMPLATES,
  screens: DIAGNOSTIC_SCREENS,
  sheets: DIAGNOSTIC_SHEETS,
  controls: DIAGNOSTIC_CONTROLS,
  failures: DIAGNOSTIC_FAILURES,
};

type Lists = { [Key in keyof typeof IDS]: readonly string[] };

export const OUTPUT_PATHS = {
  fixture: 'docs/team/contracts/fixtures/00/diagnostics.ids.json',
  swift: 'Retrospect/Retrospect/Platform/Diagnostics/DiagnosticsIds.generated.swift',
};

const keywords = new Set(`associatedtype class deinit enum extension fileprivate func import init
  inout internal let open operator private precedencegroup protocol public rethrows static struct
  subscript typealias var break case catch continue default defer do else fallthrough for guard if
  in repeat return throw switch where while as Any catch false is nil rethrows self Self super
  throw throws true try _ actor any async await borrowing consuming distributed dynamic final
  get indirect infix isolated lazy left macro mutating nonisolated nonmutating optional override
  package postfix prefix required right set some sending Type unowned weak willSet didSet
  convenience associativity higherThan lowerThan assignment Protocol`.split(/\s+/));

/** The separators are contract syntax; rejecting empty parts catches typos before Swift is written. */
export function deriveName(id: string, route = false): string {
  const invalid = () => new Error(`Cannot derive Swift case for id: ${id}`);
  if (route && !id.startsWith('/v2/')) throw invalid();
  const parts = route
    ? id.slice('/v2/'.length).split('/').flatMap(segment =>
      segment.startsWith(':') ? ['by', ...segment.slice(1).split('-')] : segment.split('-'))
    : id.split(/[._]/);
  if (parts.some(part => !/^[A-Za-z][A-Za-z0-9]*$/.test(part))) throw invalid();
  const name = parts.map((part, index) => index === 0
    ? part[0]!.toLowerCase() + part.slice(1)
    : part[0]!.toUpperCase() + part.slice(1)).join('');
  if (keywords.has(name)) throw new Error(`Swift keyword for id: ${id}`);
  return name;
}

function enumText(name: string, ids: readonly string[], docs: readonly string[]): string {
  const seen = new Map<string, string>();
  const cases = ids.map(id => {
    const derived = deriveName(id, name === 'Route');
    if (seen.has(derived)) {
      throw new Error(`Swift case collision for id: ${id} (also ${seen.get(derived)})`);
    }
    seen.set(derived, id);
    return `        case ${derived}${derived === id ? '' : ` = ${JSON.stringify(id)}`}`;
  });
  return [
    ...docs.map(line => `    /// ${line}`),
    `    enum ${name}: String, CaseIterable, Codable, Sendable {`,
    ...cases,
    '    }',
  ].join('\n');
}

/** Pure byte generation, shared by the CLI and the backend's drift check. */
export function generate(lists: Lists = IDS): { fixture: string; swift: string } {
  const enums = [
    enumText('Screen', lists.screens, ["A screen the report may name: Beta 1's screens, the old ones as one id each."]),
    enumText('Sheet', lists.sheets, ['A sheet the report may name.']),
    enumText('Control', lists.controls, ['A named control: its id, never its text.']),
    enumText('Route', lists.routes, [
      "Every `/v2` route a report may name, as templates: the backend's closed",
      'list (`fixtures/00/diagnostics.ids.json`; a test holds them equal).',
      '`Backend.PathTemplate` is the subset the app calls so far.',
    ]),
  ];
  return {
    fixture: JSON.stringify({
      routes: lists.routes, screens: lists.screens, sheets: lists.sheets,
      controls: lists.controls, failures: lists.failures,
    }, null, 2) + '\n',
    swift: [
      '// written by P.gen-ids from backend/src/diagnostics/ids.ts; do not edit;',
      '// run `npm --prefix backend run gen:ids`',
      '//',
      '// The closed id lists a report may name (`Platform.Diagnostics`).',
      '// `Route.init(_:)` lives in `Diagnostics+RouteMapping.swift`.',
      '',
      'extension Platform.Diagnostics {',
      enums.join('\n\n'),
      '}',
      '',
    ].join('\n'),
  };
}

function main(): void {
  const args = process.argv.slice(2);
  if (args.some(arg => arg !== '--check')) throw new Error('Usage: gen:ids [--check]');
  const check = args.includes('--check');
  const root = resolve(__dirname, '../..');
  const generated = generate();
  for (const key of ['fixture', 'swift'] as const) {
    const path = resolve(root, OUTPUT_PATHS[key]);
    let current: string | undefined;
    try {
      current = readFileSync(path, 'utf8');
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
    }
    if (current === generated[key]) continue;
    if (check) {
      console.error(`Stale generated file: ${OUTPUT_PATHS[key]}`);
      process.exitCode = 1;
    } else {
      writeFileSync(path, generated[key], 'utf8');
    }
  }
}

if (require.main === module) main();
