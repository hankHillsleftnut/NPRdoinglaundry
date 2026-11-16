# interaction patterns · which motion goes with which situation

**Bottom line:** the tokens say how fast; the patterns say which. Eight principles sit above [motion-system.md](./motion-system.md) section 1 and do not replace it. Fourteen named patterns sit on top of the tokens, each one a modifier or a component, so later work picks a name instead of making a choice. Everything here feels like a physical object: it follows the finger, keeps its momentum, can be caught mid-flight, and honours Reduce Motion.

Plan: `pipeline/state/interaction-patterns-plan-5nov.md`. The founder signs patterns off by feeling them on the lab page (`-DesignLab -DesignLabPage patterns`, a segmented switch for page slide, sheet rise, drawer slide and press); a PR that uses a pattern names it and attaches a simulator film strip.

**How later work must use this.** A bite spec names its pattern. The PR description has a `Pattern:` line and the reviewer checks it. A new situation means a new pattern block here first, then code ("write the rule first": [process.md](../process.md)). The Codex brief includes this file.

**Status key.** EXISTS keep as is. FINISH exists, needs work. NEW to build. **Proposed** marks a value or rule that is new and needs the founder's yes; everything else already exists in tokens.

## Principles

1. **Things have weight.** What moves, moves on a spring. What only appears, fades. Heavy things are slow and settled. Bounce is earned: controls barely, delight rarely.
2. **Follow the finger.** While you hold it, it is yours, 1:1, with no lag and no easing.
3. **Keep momentum.** Letting go hands your speed to the object. A flick lands faster than a nudge, and where it lands comes from where it was heading.
4. **Can be interrupted.** A touch catches a moving thing where it is. It never jumps, restarts or queues.
5. **Come from where they go.** Everything has a home and leaves the way it arrived. The sheet goes down, the drawer goes left, a menu shrinks into its source.
6. **Edges dissolve, never cut (edge rule).** Where scrolling meets something fixed, use one Soft Edge preset. No clips, no hand gradients. The last row always rests clear of the band.
7. **One height, one shadow (elevation rule).** Height comes from the [surfaces](./surfaces.md) ladder. Each surface uses its level's stack, and a shadow is never clipped by a parent. Dragging lifts one level. Nothing else changes level.
8. **Meaning stays, distance goes (Reduce Motion rule).** Spatial motion becomes a 140ms cross-fade: no scale, blur or bounce. Gestures still work, haptics stay, and the gate lives in one place.

## The shared engine

`RGesture` (DesignSystemV2/RGesture.swift) is pure math with unit tests, used by Sheet Rise and Drawer Slide, and later by Dock.

- `RGesture.release(velocity:distance:)` turns the finger's speed into a spring's start speed (`Spring` built from the token's own response and damping, so **no new numbers**).
- `RGesture.rubberBand(overshoot:range:)` (**proposed formula**): `(1 - 1/(x·c/d + 1))·d`, the way iOS scrolling stiffens, with `c` = `motion.gesture.rubberBand` (0.55). The pull gets harder the further it goes and never passes `range`.
- `RGesture.commits(projected:travel:share:)` is the one rule for "did it go or spring back".
- `View.rAnimation(_:value:)` and `RMotion.gated(_:reduceMotion:)` are the one place the animation is chosen for Reduce Motion: they swap the spring for the 140ms fade curve. They do not turn a move into a fade: the caller still drops the offset or scale and fades opacity instead (as `RSheetHost` and `DrawerHost` do), so the gate is half of principle 8, not all of it.

Limit: SwiftUI does not expose an in-flight animated value, so a touch that lands in the last few frames of a settle takes over from the target, not from the exact point. Past that, a true catch needs a display-link value (a later spike).

## The patterns

### 1. Page Slide: FINISH
- **For:** moving deeper: entry, settings page, goal page.
- **Metaphor:** a page laid on top of the last. Pull it off from the left edge.
- **Tokens:** none. The system push is the most Apple-like motion there is, and it stays. No custom push.
- **Gesture:** interactive, velocity-aware, cancellable, all from the system. Off when there is nothing to pop.
- **Reduce Motion:** system behaviour.
- **Applies:** every pushed page, through `.rPushedPage(canSwipeBack:)`: it hides the navigation bar and re-arms the edge swipe with a depth guard (a swipe on the stack's root does nothing, it never freezes the stack). A page with unsaved words passes `canSwipeBack: false`.
- **Retire:** a bare `.toolbar(.hidden, for: .navigationBar)` in a feature (lint: the list only shrinks).

### 2. Sheet Rise: FINISH
- **For:** anything temporary over a page: a node, sign-out, a long text. The full-screen player (episode and brief) is Player Open, below.
- **Metaphor:** a heavy card slid up from below, with the page stepping back.
- **Tokens:** rise `sheet` 0.40/0.86; leave `sheetDismiss` 0.32/0.90; behind `motion.scale.behindSheet` 0.94 + `radius.behindSheet` + `background.scrim`, all on one progress value. Close past 140pt or 800pt/s. Haptic `sheetSnap` at rest.
- **Gesture:** 1:1 drag; past the top it stiffens (`RGesture.rubberBand`); release carries the finger's speed into the spring; the drag defers to a scroll view unless it is at its top.
- **Reduce Motion:** 140 fade; the drag still works and fades with the finger.
- **Applies:** `RSheetHost`, all detents. One `rMenuHost()` lives at the sheet's own level, so a menu's veil reaches the sheet's edges (W30).
- **One-way-out:** a surface with a grabber has no collapse chevron. The `.page` detent has none, so it keeps its collapse.

### 2b. Player Open: NEW (F313, founder 16 Nov: "copy the recording")
- **For:** the full-screen player only: an episode and the brief. The one exception to "nothing moves back on the Z axis" (DESIGN-TASTE F313).
- **Metaphor:** the player is a card that is simply there, over the page it came from; the page steps back to make room and comes forward again as the card is pulled away.
- **Open:** the card appears in place at full size, never sliding: the display's corners, content at `opacity.playerContentFrom` (0.2). After `motion.duration.playerOpenHold` (100) the content fades in and the bottom corners settle square over `motion.duration.playerOpenFade` (300); the artwork's colours bloom behind the header (`rPlayerBloom`: `size.playerBloom`, `blur.playerBloom.max`, `opacity.playerBloom`).
- **Behind:** the page eases to `motion.scale.behindSheet` (0.94), the display's corners (`RDisplayCorner`), its top just under the status bar, dimmed by `background.behindPlayer`, on one progress value with the card.
- **Gesture:** a downward drag that starts off the words (or with the words at their top) moves the card 1:1 and rounds its corners at once; the page behind grows back and un-dims with the same number. Past its top the card follows `motion.gesture.playerRubberBand` (0.15) of the pull. A drag more across than down (a scrub) never starts it, and a touch that became the drag never fires a tap (F311).
- **Release:** past `motion.gesture.playerDismissShare` (0.3 of the height) or faster than `motion.gesture.playerDismissVelocity` (900pt/s) it leaves on `playerDismiss` 0.35/0.90 and the page returns to full; otherwise it returns on `playerReturn` 0.40/0.82. Both carry the finger's speed.
- **Reduce Motion:** a 140 cross-fade; nothing scales or slides, the page behind only dims.
- **Applies:** `RSheetHost`'s `.player` detent; the maths is `RPlayerPresentation` (pure, tested). Used by the episode route, the brief route and the journal's brief.

### 3. Drawer Slide: FINISH
- **For:** the journal's index.
- **Metaphor:** the journal is a card on the desk. Slide it right and the index underneath shows. It is the top card that moves.
- **Tokens:** `sheet` spring; travel = width − `layout.drawerPeek` (74); commit at `motion.gesture.drawerCommit` (a third of travel) on the projected end; `rOverlay` while pushed; edge width `space5`; the card's corners are the phone's own corner (`RDisplayCorner`, a table keyed by screen size; `radius.display`, 62, when the size is unknown) times drag progress held to 0...1, so they grow with the finger from square (closed) to the display corner (fully open).
- **Gesture:** 1:1, open from the leading edge, close from the peek. **Proposed:** rubber band past fully open and past closed, release carries speed.
- **Reduce Motion:** fade the drawer, jump the journal.
- **Applies:** `DrawerHost`.

### 4. Place Swap: FINISH (F315, founder 16 Nov: a tap moves the pages the way a swipe would)
- **For:** changing tab. **Metaphor:** the four pages lie side by side on one strip; a swipe or a tap turns the strip.
- **Tokens:** the `sheet` spring, for a swipe's landing and a tap alike. A tap turns the strip in the swipe's direction, across any page between in one continuous move; the bar's highlight goes to the tapped tab at once, and the mini player goes to its rest on that page with the pages. Never a cross-fade.
- **Gesture:** swipe (1:1, `ShellSwipeRule`) or tap; re-tap scrolls to top on `gentle`. **Reduce Motion:** the switch, nothing slides.

### 5. Soft Edge: FINISH
- **For:** any scroll meeting something fixed. **Metaphor:** paper going out of focus as it slides under something.
- **Tokens:** presets: `tabBarBlend`, `tabEdge`, `journalTop`, `drawerFoot`, `transcriptTop/Bottom`, and `pageTop`, the edge under a page's title.
- **A page's edges are anchored to the screen (founder's pick, 14 Nov, F160 and F177):** `pageTop` is strongest at the status bar and clear 20 below the title; the shell's bottom edge is strongest behind the tabs and clear 36 above the mini-player (F276: a little further, 15 Nov; was 12 and 24). Clear to strongest over 64 (`blur.edge.ramp`), never solid (`blur.edge.peak` 0.92 at the top, `blur.edge.peakBottom` 0.94 at the bottom; F241, then F276: very slightly see-through at the very edge), so content stays barely visible. The blur never changes the colour of what is under it: every material step is drawn neutral, no saturation boost (F241). The page draws its title above its scroll view and leaves the scroll unclipped.
- **Every page, every sheet (F244):** a pushed page takes `.rPageEdges()` on its scroll view and draws its top bar above it (`.zIndex(1)`); a sheet or a list between fixed controls takes `.rInsetEdges(surface:)`. Same ramp, same strength, the page's own colour.
- **Build (founder's pick, 14 Nov, F138):** five material steps per edge under the colour ramp (`docs/design/progressive-blur.md`). Tokens added 14 Nov: `blur.steps.scale1…5` (0.08, 0.12, 0.18, 0.26, 0.36), `blur.steps.feather` (1.6), `blur.steps.overscan` (8), `blur.steps.wake` (64, the journal's top), `blur.edge.ramp` (64), `blur.edge.peak` (0.85, raised to 0.95 for F241), `blur.edge.peakBottom` (0.97, F241), `blur.edge.clearTop` (12), `blur.edge.clearBottom` (24). F276 (15 Nov): peak 0.92, peakBottom 0.94, clearTop 20, clearBottom 36; the Edge Lab (`-DesignLab -DesignLabPage edges`) tunes them live.
- **Rules:** a preset, never `.clipped()` or a hand gradient; the last row always rests clear; the first row rests clear of the top edge, so a page at rest is crisp; tint matches the surface behind; never a mask, a filter or part opacity on a view above an edge (the blur switches off).
- **Reduce Motion:** unchanged. **Reduce Transparency:** tint only, opaque at the edge.

### 6. Press: FINISH
- **For:** every tappable thing. **Metaphor:** a key under your finger: down at once, back with a little give.
- **Tokens:** three kinds in one `RPressStyle(kind:)`.
  - `.scale`: 0.98 large, 0.94 small. In 80 `curve.standard`, out `snappy`.
  - `.dim`: `opacity.pressed` for text, tabs, links. In 80, out 240.
  - `.wash`: row fills. In 80, out 240.
- **Rule:** cards and buttons scale, words dim, rows wash. Haptic `press` on lit objects only.
- **Reduce Motion:** scale becomes dim; dim and wash fade over 140ms.
- **In code:** `.rPress()` / `.rPress(small: true)`, `.rPress(kind: .dim)`, `.rPress(kind: .wash(color, radius:))`. A button style with real extras of its own (a lit surface, a hit shape, a font) reuses `RPressEffect(kind:pressed:)` inside it; a feature never writes its own opacity-and-animation pair.

### 7. Settle In Place: FINISH
- **For:** something changing where it stands: loading to content, a text swap, a busy button, a number. **Metaphor:** ink coming into focus on the same spot. Nothing jumps.
- **Tokens:** `rBlurReplace` in 280 `standard`, out 200 `exit`; skeleton waits 400; numbers `numericText` + monospaced.
- **Busy button:** the label stays in layout and in VoiceOver but is fully invisible under the dots. The width stays and nothing overlaps (changes [button](../components/button.md) rule 3).
- **Reduce Motion:** 140 fade.

### 7b. Question Rise: EXISTS (F50, reworked 5 Nov)
- **For:** the next onboarding question replacing the last. **First use of Step Turn (pattern 8):** Step Turn is onboarding steps and questions, and this is the first piece of it to be built, for questions. Pages and steps turn as before until they get their own piece. **Metaphor:** one scroll going up: the old question lifts away while the new one rises into its place. No gap, nothing slides sideways.
- **Motion:** both move together, not one after the other. Old: shrinks to 0.96, blurs to 8, fades to 0 and moves up 32. New: starts 32 below, 0.96, blur 8, opacity 0, and does the opposite into the same position. The answer that was given dissolves (opacity 0, blur 6) on `motion.duration.fast` 140 `exit` as the old question leaves.
- **Tokens:** `RMotion.sheetDismiss` spring (0.32, 0.9, no overshoot), about 300 ms; space.8 for the move; never linear.
- **Reduce Motion:** a short fade (`motion.duration.fast` 140 on `standard`), no movement, scale or blur.
- **In code:** `.rQuestionRise()` on the question column (keyed with `.id`), both kept in one `ZStack(alignment: .topLeading)`, and `.animation(RMotion.sheetDismiss, value:)` on the key; `.rDissolveWhenLeaving()` on the answer text inside. The pose numbers are `RRisePose`. Settle In Place stays for a line changing where it stands without being replaced.

### 8. Step Turn: FINISH, waits on the founder (W15)
- **For:** onboarding steps and questions. **Metaphor:** turning a page in a notebook; back turns it the other way. Values as today. **First use built:** Question Rise (7b) for the next question; the other steps wait for their own piece.

### 9. Keyboard Ride: NEW, waits (W2 and the mini player)
- **For:** anything near the keyboard. Use the system's keyboard animation only, never our own.

### 10. Dock: FINISH, after the mini player
- **For:** what is playing, always in reach. Swipe left/right skips and swipe down hides (in spec, unbuilt); never covers input.

### 11. Try Again: FINISH
- **For:** failures and retries. **Metaphor:** nothing dramatic. The line appears, and the handle to fix it sits right there.
- **Rules:** `rBlurReplace` in; `haptic.error` once per episode; the pill is `.raised`, not neutral (retry is a raised pill), and retrying uses the pill's own pending state with the error staying until the answer arrives; words are lowercase; every failure has a next step, or says there is none and why. `rShake` only on rejected input.

### 12. Reflow: NEW
- **For:** largest text sizes (`dynamicTypeSize.isAccessibilitySize`). **Metaphor:** the page gets longer and the furniture does not get squeezed.
- **Rules:** nothing pinned covers reading text; the one next action stays pinned only if the pinned zone fits within **proposed** `layout.pinnedMaxShare` 0.4 of the height; no frames sized by share of the screen; no `lineLimit(1)` + `minimumScaleFactor` on labels; row icons top-align; scroll pages get Soft Edge. Type size change is never animated.

### 13. Grow From Source: EXISTS
- **For:** menus, dialogs, toasts. **Metaphor:** it swells out of what you touched and shrinks back into it.
- **Tokens:** source dims 66; from 0.86, blur 8 to 0, `popover` 0.30/0.74; closes 110 `exit`.

### 14. Set Down: NEW
- **For:** completing something you wrote: the journal's checkmark. **Metaphor:** a finished page laid on the pile. It is not sent anywhere; it comes to rest.
- **Tokens:** the writing page closes on `sheet`, the page's own rise; the entry arrives `motion.duration.fast` later on `settle`, from `space3` low, `motion.scale.enter` and transparent. Haptic `press` on the checkmark, `confirm` once the entry is safely in (M08). The keyboard leaves with it, on the system's own animation.
- **Rules:** one settle per entry, only on the entry you finished; everything already on the page stays put. The saving state changes in place (Settle In Place), never as a reply.
- **Reduce Motion:** 140 fade; the haptics stay.
- **In code:** `.transition(.rSetDown(reduceMotion:))`, component [journal entry](../components/journal-entry.md).

Kept, unused: `rFloat`, `rScrollLag`. Leave them in the lab and do not build on them.

## Lint

`design-system/tools/check-motion.mjs` holds each of these as a list that only shrinks (a count above or below the list fails): a bare `.toolbar(.hidden, for: .navigationBar)` in a feature (use `.rPushedPage()`), and `.move(edge: .bottom)` slide-ups (use `rSheet`).
