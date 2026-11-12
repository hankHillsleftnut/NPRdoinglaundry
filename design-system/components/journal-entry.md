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

3. **control** (only when folded): a quiet `label` "more" in `text.label`, left-aligned under the words; "less" once open. Entries of five lines or fewer have none.

## Long entries
An entry that measures over 5 lines at the current width and text size starts folded at 5: the last line fades out and "more" sits under it. Tap opens it in place (height only, `motion.curve.standard` at `motion.duration.base`, no bounce; Reduce Motion gives the 140ms cross-fade through `rAnimation`) and the control reads "less". Lines are measured as rendered (a whole copy against a copy limited to 5 lines), so Dynamic Type and width changes re-fold on their own. The open state is per row: it holds while the entry is on screen and is gone after relaunch. The full text stays in the view, so VoiceOver reads all of it and a long-press copy takes all of it; the control is labelled "expand entry" / "collapse entry".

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
4. **MUST** measure rendered lines, never count characters. *Because* the same words fold differently at another width or text size.
