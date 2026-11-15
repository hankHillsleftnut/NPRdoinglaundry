
/**
 * A source's name and kind, in plain words (Y.source-names; change 22, F102).
 * Pure: no I/O, no clock, no model. A search row reads "<title>" over
 * "<kind> · <month year>": the title is the stored one (a Google Doc's title, a
 * mail's subject) or, failing that, the first line of the text that says
 * something, with its markdown marks taken off. It is never empty, never starts
 * with "#" and is never the word "unknown".
 */

/** UTF-16 code units, matching Zod's string.max() in both search response schemas. */
export const MAX_TITLE_CHARS = 80;

/** What kind of thing an entry is, from the brain's `raw_content.content_type`. Anything unlisted is `item`. */
const KIND_BY_CONTENT_TYPE: Readonly<Record<string, string>> = {
  text_entry: 'your note',
  journal_entry: 'your note',
  manual_journal: 'your note',
  note: 'your note',
  voice_recording: 'voice note',
  voice_journal: 'voice note',
  video_entry: 'voice note',
  conversation: 'conversation',
  calendar: 'calendar',
  google_calendar: 'calendar',
  healthkit: 'health',
  google_docs: 'doc',
  document: 'doc',
  file_upload: 'file',
  upload: 'file',
  resume: 'resume',
  gmail: 'mail',
  imessage: 'message',
  slack: 'message',
  whatsapp: 'message',
  chatgpt: 'chat',
  claude: 'chat',
  grok: 'chat',
  shared_link: 'saved link',
  link: 'saved link',
  reference: 'saved link',
  twitter_bookmarks: 'saved link',
  youtube: 'youtube',
  spotify: 'spotify',
  apple_music: 'music',
  netflix: 'netflix',
  reddit: 'reddit',
  tiktok: 'tiktok',
  x: 'x',
  linkedin: 'linkedin',
  pinterest: 'pinterest',
  screen_time: 'screen time',
  photos: 'photos',
  contacts: 'contacts',
  onboarding_profile: 'about you',
  onboarding_answer: 'about you',
  daily_summary: 'summary',
  social_web_research: 'web',
};

/** The door's source kinds that are not entries. */
const KIND_BY_SOURCE: Readonly<Record<string, string>> = { fact: 'fact', answer: 'answer', saved: 'saved link' };

export const UNKNOWN_KIND_LABEL = 'item';

/** "doc", "your note", "mail": the kind word for a source. `sourceKind` is the door's (entry, fact, answer, saved, unknown). */
export function kindLabelFor(sourceKind: string, contentType: string | null | undefined): string {
  if (sourceKind !== 'entry') return Object.prototype.hasOwnProperty.call(KIND_BY_SOURCE, sourceKind) ? KIND_BY_SOURCE[sourceKind]! : UNKNOWN_KIND_LABEL;
  if (typeof contentType !== 'string') return UNKNOWN_KIND_LABEL;
  return Object.prototype.hasOwnProperty.call(KIND_BY_CONTENT_TYPE, contentType) ? KIND_BY_CONTENT_TYPE[contentType]! : UNKNOWN_KIND_LABEL;
}

/** Whether the door knows this content type's kind word (the via table decides `unknown`, this one only names). */
export const hasKindLabel = (contentType: string): boolean => Object.prototype.hasOwnProperty.call(KIND_BY_CONTENT_TYPE, contentType);

const PLACEHOLDER = /^(untitled( document| doc)?|unknown|no (title|subject)|\(no subject\)|null|undefined)$/i;
const MAIL_HEADER = /^(from|to|cc|bcc|date|sent|reply-to)\s*:/i;

/** One line with its markdown marks taken off; '' when nothing is left. */
export function plainLine(line: string): string {
  let s = line;
  s = s.replace(/!\[[^\]]*\](\([^)]*\)|\[[^\]]*\])?/g, ' '); // images
  s = s.replace(/\[([^\]]*)\]\((?:[^()]|\([^)]*\))*\)/g, '$1'); // [text](url)
  s = s.replace(/\[([^\]]+)\]\[[^\]]*\]/g, '$1'); // [text][ref]
  s = s.replace(/^\s*\[[^\]]+\]:\s+\S.*$/, ''); // [ref]: url
  s = s.replace(/^\s{0,3}(?:>\s*)*/, ''); // quote marks
  // a heading's #s, or one list mark (a numbered heading keeps its number: "## 2. Group 6")
  s = /^#{1,6}(\s|$)/.test(s) ? s.replace(/^#{1,6}\s*/, '') : s.replace(/^(?:[-*+]\s+|\d{1,3}[.)]\s+)/, '');
  s = s.replace(/^\s*\[[ xX]?\]\s*/, ''); // task box
  s = s.replace(/\[\s*\]/g, ' '); // a bare []
  s = s.replace(/(\*\*|__|~~|`)/g, ''); // strong, strike, code marks
  s = s.replace(/(^|[\s(])[*_]([^*_\s][^*_]*)[*_](?=$|[\s).,;:!?])/g, '$1$2'); // *emphasis*
  s = s.replace(/\s*#+\s*$/, ''); // closing #s of an ATX heading
  s = s.replace(/^[\s|:=_*~#>-]+$/, ''); // a rule or a table divider
  return s.replace(/\s+/g, ' ').trim();
}

const says = (s: string): boolean => (s.match(/[\p{L}\p{N}]/gu)?.length ?? 0) >= 2 && !PLACEHOLDER.test(s);

function cut(s: string): string {
  if (s.length <= MAX_TITLE_CHARS) return s;
  let head = s.slice(0, MAX_TITLE_CHARS - 1);
  // Leave room for the ellipsis without cutting an astral character's surrogate pair in half.
  if (/[\uD800-\uDBFF]$/.test(head)) head = head.slice(0, -1);
  const at = head.lastIndexOf(' ');
  return `${(at >= MAX_TITLE_CHARS / 2 ? head.slice(0, at) : head).replace(/[\s.,;:!?-]+$/, '')}…`;
}

/** The first line of `text` that says something, markdown off; '' when none does. */
export function firstMeaningfulLine(text: string | null | undefined): string {
  if (!text) return '';
  let subject = '';
  for (const raw of text.split(/\r?\n/).slice(0, 40)) {
    const m = /^\s*subject\s*:\s*(.*)$/i.exec(raw);
    if (m) { const s = plainLine(m[1]!); if (says(s) && !subject) subject = s; continue; }
    if (MAIL_HEADER.test(raw.trim())) continue;
    const line = plainLine(raw);
    if (says(line)) return subject || line;
  }
  return subject;
}

export interface TitleInput {
  /** The stored title or subject (`raw_content.metadata`, a saved link's title), when there is one. */
  stored?: string | null;
  /** The source's text or its snippet: where the fallback line comes from. */
  text?: string | null;
  /** The kind word: the last resort, so a title is never empty. */
  kindLabel: string;
}

/** The title a person sees: the stored one, else the first meaningful line, else the kind word. */
export function titleFor(input: TitleInput): string {
  const stored = plainLine((input.stored ?? '').split(/\r?\n/)[0] ?? '');
  if (says(stored)) return cut(stored);
  const line = firstMeaningfulLine(input.text);
  return line ? cut(line) : input.kindLabel;
}

/** The body without a first marked heading that only repeats the title (the page draws the title itself). Anything else is left as it is. */
export function bodyWithoutTitle(body: string, title: string): string {
  const lines = body.split(/\r?\n/);
  const at = lines.findIndex((l) => l.trim().length > 0);
  if (at === -1 || !/^\s{0,3}#{1,6}\s/.test(lines[at]!)) return body;
  const first = plainLine(lines[at]!);
  const same = first.localeCompare(title, undefined, { sensitivity: 'accent' }) === 0 || (title.endsWith('…') && first.startsWith(title.slice(0, -1)));
  return same ? lines.slice(at + 1).join('\n').replace(/^(\s*\n)+/, '') : body;
}
