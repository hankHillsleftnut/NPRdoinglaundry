// DRAFT: every row marked `draft: true` below (the fifteen providers outside fixtures/06/sources.json)
// is unapproved copy. The founder approves all fifteen on his walk list (PR body, Founder steps);
// tests/sources-list.test.ts pins the list of ids, so clearing a flag is a visible, reviewed change.
// `draft` is never sent: toSource drops it.
export interface SourceCopy { draft: boolean; name: string; purpose: string; reads: string | null; helpsMeSee: string | null }
export const SOURCE_COPY: Readonly<Record<string, SourceCopy>> = {
  "google_calendar": {
    "draft": false,
    "name": "calendar",
    "purpose": "so your brief knows your day",
    "reads": "your events: when, how long, and who was there.",
    "helpsMeSee": "what your weeks are really like, and what fills them."
  },
  "healthkit": {
    "draft": false,
    "name": "health",
    "purpose": "how you slept, how you moved",
    "reads": "sleep, steps and workouts, by day.",
    "helpsMeSee": "how rest and movement line up with how your days go."
  },
  "youtube": {
    "draft": false,
    "name": "youtube",
    "purpose": "what you watch to learn",
    "reads": "the videos you like and save.",
    "helpsMeSee": "what you're curious about lately."
  },
  "chatgpt": {
    "draft": false,
    "name": "chatgpt",
    "purpose": "what you've asked an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the questions you keep coming back to."
  },
  "screen_time": {
    "draft": true,
    "name": "screen time",
    "purpose": "how you spend time on your phone",
    "reads": "time spent in apps, by day.",
    "helpsMeSee": "where your attention goes."
  },
  "google_docs": {
    "draft": true,
    "name": "google docs",
    "purpose": "what you put into words",
    "reads": "the google docs in your drive.",
    "helpsMeSee": "the ideas and projects taking shape."
  },
  "calendar": {
    "draft": true,
    "name": "apple calendar",
    "purpose": "how you spend your days",
    "reads": "your events: when, how long, and who was there.",
    "helpsMeSee": "what fills your weeks."
  },
  "apple_music": {
    "draft": true,
    "name": "apple music",
    "purpose": "what you listen to",
    "reads": "your listening history and library.",
    "helpsMeSee": "the music you keep coming back to."
  },
  "photos": {
    "draft": true,
    "name": "photos",
    "purpose": "the moments you keep",
    "reads": "when and where your photos were taken.",
    "helpsMeSee": "the places and moments that fill your days."
  },
  "contacts": {
    "draft": true,
    "name": "contacts",
    "purpose": "the people in your life",
    "reads": "the contacts on your phone.",
    "helpsMeSee": "who is part of your world."
  },
  "spotify": {
    "draft": true,
    "name": "spotify",
    "purpose": "what you listen to",
    "reads": "your listening history and saved music.",
    "helpsMeSee": "how your listening changes with your days."
  },
  "reddit": {
    "draft": true,
    "name": "reddit",
    "purpose": "the communities you follow",
    "reads": "your posts, comments and saved threads.",
    "helpsMeSee": "the interests you spend time with."
  },
  "gmail": {
    "draft": true,
    "name": "gmail",
    "purpose": "what lands in your inbox",
    "reads": "the sender, subject and date of your emails.",
    "helpsMeSee": "the people and commitments in your days."
  },
  "tiktok": {
    "draft": true,
    "name": "tiktok",
    "purpose": "what catches your attention",
    "reads": "your account activity.",
    "helpsMeSee": "the interests you keep exploring."
  },
  "x": {
    "draft": true,
    "name": "x",
    "purpose": "what you follow and share",
    "reads": "your posts and account activity.",
    "helpsMeSee": "the ideas you return to."
  },
  "linkedin": {
    "draft": true,
    "name": "linkedin",
    "purpose": "your working life",
    "reads": "your profile and work history.",
    "helpsMeSee": "how your work and connections change."
  },
  "grok": {
    "draft": true,
    "name": "grok",
    "purpose": "what you ask an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the questions you keep coming back to."
  },
  "netflix": {
    "draft": true,
    "name": "netflix",
    "purpose": "what you watch",
    "reads": "the viewing history in an export you choose.",
    "helpsMeSee": "the stories you make time for."
  },
  "claude": {
    "draft": true,
    "name": "claude",
    "purpose": "what you work through with an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the ideas and projects you return to."
  }
};

export const SHARED_GRANTS: Readonly<Record<string, string>> = { google_calendar: 'google', google_docs: 'google', gmail: 'google', youtube: 'google' };

export const DRAFT_IDS: readonly string[] = Object.entries(SOURCE_COPY).filter(([, c]) => c.draft).map(([id]) => id);
