# Spacing system

Decided 3 Dec 2026 (F620): spacing by relationship on a 2/4/8 scale, respecting headers, footers, cards and layouts.
This page mirrors `pipeline/SPACING.md` in the handover folder, which is the source of truth; change that first.
In code: `RSpace`, `RInset` and `RScaledSpace` (`RSpace.swift`), from the tokens `space.level.*`, `inset.*` and
`edge.*` in `design-system/tokens/tokens.json`.

> The gap between two things is larger than any gap inside either.

## 1. The scale
- **Base:** 4 pt, with an 8 pt rhythm. 2 is optical only.
- **Allowed values:** 0 · 2 · 4 · 8 · 12 · 16 · 20 · 24 · 28 · 32 · 40 · 48 · 64.
- **Never at a call site:** 6, 10, 14, 18, 22 or 30 as a literal. A component that truly needs one gets a named
  component token (the goal calendar's 6 pt grid is `sizeGoalDayGap`). The scaled levels (`RScaledSpace`) are the one
  exception: under larger text they land between steps, up to their caps of 6, 12 and 18.

## 2. Gaps: six levels by relationship
| Level | pt | Between | Swift |
|---|---|---|---|
| optical | 2 | lines of one tiny unit: a row's title and its second line | `RSpace.optical` |
| inside | 4 | parts of one element: icon ↔ label | `RSpace.inside` |
| pair | 8 | two things that belong together: title ↔ subtitle, action ↔ cancel | `RSpace.pair` |
| item | 12 | siblings in one group: card ↔ card, row ↔ row | `RSpace.item` |
| group | 24 | one group and the next; equals the page margin | `RSpace.group` |
| section | 40 | major sections, and before a screen's main action | `RSpace.section` |

- At the default text size each level is at least 1.5× the one below, so the levels read apart. Under larger text
  the scaled levels close in (item reaches its 18 cap while group stays 24, 1.33×) but always stay in order.
- **Dynamic Type:** inside, pair and item grow with their text (`RScaledSpace`, or `RSpace.pair(at:)`), capped at
  6, 12 and 18. Optical, group and section stay fixed.
- **Journal thread:** 12 inside a turn (his entry ↔ Retro's reply), 24 between turns.
- Gaps never use 16, 20 or 28: those are insets.

## 3. Insets (not gaps)
| Inset | pt | Swift |
|---|---|---|
| Row | 12 | `RInset.row` |
| Card | 16 | `RInset.card` |
| Large card (the You answer card only) | 20 | `RInset.cardLarge` |
| Page margin (gutter 24 / 378) | 24 | `RInset.page` |
| Sheet | 28 | `RInset.sheet` |
| Dialog (delete account), every side | 24 | `RInset.dialog` |

## 4. Structure: headers, footers, sheets, cards
- **Pages:** the first row rests at `REdgeAnchor.firstRowRest`. The scroll foot is 40 on every page
  (`RDimension.edgeScrollFoot`).
- **Floating rest above the tab bar:** 16 for the message box and the mini player (`RDimension.edgeFloatRest`).
- **Sheets:**
  - They fit their content, except the player and brief, which are full-height reading pages.
  - The first line sits on the close-circle line, 39 under the grabber (`RDimension.edgeSheetHeaderLine`).
  - The foot sits 8 above the safe area (`RDimension.edgeFootBottom`).
  - Titled sheets keep "cancel" under the main action, at pair 8.
  - The share sheet uses a compose header: cancel · title · save.
  - Full-height sheets keep their 10 pt strip of page above.
- **Step pages:** the main action is pinned, and the content block sits 40 above it, with slack above the block.
- **Delete account:** stays a dialog, 24 all round.
- **Slack:** never between content and its action.

## 5. Checklist for any new page or component
1. Name every gap's level: optical, inside, pair, item, group or section. Never a raw number.
2. Insets come from §3. Gaps never borrow an inset value.
3. Start on the top line and end on the foot. Sheets fit their content.
4. Check the rule: outer gap > inner gap, everywhere.
5. Check composition: one focal point, at most one lit object, at most 3 type sizes, radii nest.
6. Check alignment: every edge on a shared line.
7. Show before and after.

`node design-system/tools/check-spacing-levels.mjs` lists every `spacing:` argument that is not a level (warning
only until the spacing sweep). A line can opt out with `// spacing-ok: <reason>`.
