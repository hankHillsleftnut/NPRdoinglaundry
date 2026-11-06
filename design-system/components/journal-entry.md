---
name: journal-entry
kind: component
platform: iOS (SwiftUI)
drawn: not yet in Paper; built from the founder's comment of 5 Nov
---

# journal entry

A journal you completed, in the journal's thread: your words as plain page text, not a message.

## Use when
- Your own finished entries on the journal page (`RJournalEntry`).

## Don't use when
- A conversation with Retro: use the [message](./message.md).

## Anatomy (top to bottom)
1. **meta**: one `label` line in `text.label`: date, time and saving state ("today · 9:41 · saved"). `space2` above the words.
2. **words**: the composer's text style in `text.primary`, leading-aligned at full column width. No fill, no bubble.

## Saving state
| delivery | words |
|---|---|
| sent | saved |
| sending | saving… |
| waiting | waiting to send |
| not sent | not sent · tap to retry (`status.dangerText`; the line is the retry) |

## Rules
1. **MUST** always show the saving state. *Because* nobody should wonder whether their words were kept.
2. **NEVER** put a reply in the thread after an entry. *Because* a journal doesn't answer back. VoiceOver says "saved" once.
3. **MUST** arrive with Set Down ([interaction patterns](../principles/interaction-patterns.md) 14).
