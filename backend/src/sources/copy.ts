// The fifteen new providers are draft copy for the founder’s batch walk.
export interface SourceCopy { name: string; purpose: string; reads: string | null; helpsMeSee: string | null }
export const SOURCE_COPY: Readonly<Record<string, SourceCopy>> = {
  "google_calendar": {
    "name": "calendar",
    "purpose": "so your brief knows your day",
    "reads": "your events: when, how long, and who was there.",
    "helpsMeSee": "what your weeks are really like, and what fills them."
  },
  "healthkit": {
    "name": "health",
    "purpose": "how you slept, how you moved",
    "reads": "sleep, steps and workouts, by day.",
    "helpsMeSee": "how rest and movement line up with how your days go."
  },
  "youtube": {
    "name": "youtube",
    "purpose": "what you watch to learn",
    "reads": "the videos you like and save.",
    "helpsMeSee": "what you're curious about lately."
  },
  "chatgpt": {
    "name": "chatgpt",
    "purpose": "what you've asked an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the questions you keep coming back to."
  },
  "screen_time": {
    "name": "screen time",
    "purpose": "how you spend time on your phone",
    "reads": "time spent in apps, by day.",
    "helpsMeSee": "where your attention goes."
  },
  "google_docs": {
    "name": "google docs",
    "purpose": "what you put into words",
    "reads": "the documents you choose to share.",
    "helpsMeSee": "the ideas and projects taking shape."
  },
  "calendar": {
    "name": "apple calendar",
    "purpose": "how you spend your days",
    "reads": "your events: when, how long, and who was there.",
    "helpsMeSee": "what fills your weeks."
  },
  "apple_music": {
    "name": "apple music",
    "purpose": "what you listen to",
    "reads": "your listening history and library.",
    "helpsMeSee": "the music you keep coming back to."
  },
  "photos": {
    "name": "photos",
    "purpose": "the moments you keep",
    "reads": "when and where your photos were taken.",
    "helpsMeSee": "the places and moments that fill your days."
  },
  "contacts": {
    "name": "contacts",
    "purpose": "the people in your life",
    "reads": "the contacts you choose to share.",
    "helpsMeSee": "who is part of your world."
  },
  "spotify": {
    "name": "spotify",
    "purpose": "what you listen to",
    "reads": "your listening history and saved music.",
    "helpsMeSee": "how your listening changes with your days."
  },
  "reddit": {
    "name": "reddit",
    "purpose": "the communities you follow",
    "reads": "your posts, comments and saved threads.",
    "helpsMeSee": "the interests you spend time with."
  },
  "gmail": {
    "name": "gmail",
    "purpose": "what lands in your inbox",
    "reads": "the messages you choose to share.",
    "helpsMeSee": "the people and commitments in your days."
  },
  "tiktok": {
    "name": "tiktok",
    "purpose": "what catches your attention",
    "reads": "the videos you share through your account.",
    "helpsMeSee": "the interests you keep exploring."
  },
  "x": {
    "name": "x",
    "purpose": "what you follow and share",
    "reads": "your posts and account activity.",
    "helpsMeSee": "the ideas you return to."
  },
  "linkedin": {
    "name": "linkedin",
    "purpose": "your working life",
    "reads": "the work history you choose to share.",
    "helpsMeSee": "how your work and connections change."
  },
  "grok": {
    "name": "grok",
    "purpose": "what you ask an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the questions you keep coming back to."
  },
  "netflix": {
    "name": "netflix",
    "purpose": "what you watch",
    "reads": "the viewing history in an export you choose.",
    "helpsMeSee": "the stories you make time for."
  },
  "claude": {
    "name": "claude",
    "purpose": "what you work through with an assistant",
    "reads": "the conversations in an export you choose.",
    "helpsMeSee": "the ideas and projects you return to."
  }
};

export const SHARED_GRANTS: Readonly<Record<string, string>> = { google_calendar: 'google', google_docs: 'google', gmail: 'google', youtube: 'google' };
