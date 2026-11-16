# Progressive blur: the build spec

The one source of truth for every progressive blur in the app. It supersedes the scattered notes in `ios-build-notes.md`; where they disagree, this file wins.

**Founder, 20 Oct:** "make sure the progressive blur docs here are very good, because Paper's implementation is bad."

Paper can't draw a true variable blur. On the boards, every blurred edge is approximated: either a backdrop blur at one radius faded in with a mask, or (in older boards) a second blurred copy of the content. **Build the intent described here, never the Paper layers.**

**Founder, 14 Nov (F138):** picked "B1 material steps ×5" on his iPhone Air: 120 fps and no hitch on every scroll but one (3 ms/s). That is the build below. The research, the options and the phone numbers are in `pipeline/state/research/progressive-blur-perf-14nov.md`.

## What it is

A progressive blur is a blur whose **strength** grows smoothly from none to its maximum across a band at the edge of a scrolling area. Content sliding into the band softens gradually: text goes soft before it fades, with no visible line where the blur starts. It is not:

- a colour fade or gradient overlay on its own (sharp text fading out is a fade, not a blur);
- a material plate with a hard top edge (the system tab-bar plate);
- one full-strength material faded in by a mask (sharp cross-fades to very blurred: it reads as a fade);
- a blurred second copy of the content (it doubles text mid-ramp, costs twice the layout, and goes out of sync while scrolling);
- anything that redraws the scrolling content inside the app on each frame (a SwiftUI `layerEffect` shader ran at 2 to 5 fps on the phone, f085).

## Where it's used, and its values

| Surface | Edge | Band height (17 Pro / SE) | Max blur | Tint on top | Notes |
|---|---|---|---|---|---|
| Player transcript (PC-2, ON-11 tease, JR-2 brief) | top | 96 / 64 pt | 8 pt | sheet colour (`background.raised`), 0 → 100% over the top 30% of the band | the spoken line always sits in the clear middle; on SE the column scrolls so it does |
| Player transcript | bottom, into the transport | 140 / 80 pt | 8 pt | sheet colour, solid for the bottom 15%, easing out by the top | never covers "correct this part" or the scrubber |
| Tab screens (journal, podcasts, goals, you) | bottom, above the tab bar | **~70 / 60 pt** (shortened 20 Oct, c-81biud) | 14 pt, saturation ×1 (no boost, F241) | canvas, opacity.disabled, only the bottom ~56 pt | colour unchanged (never grey, never warmer); under the tab bar itself the page is opaque canvas |
| A tab page's bottom edge inside the shell (`tabBarBlend`; founder's pick 14 Nov, F160 and F177) | bottom, **anchored to the screen's bottom edge** | from 36 pt (`blur.edge.clearBottom`, F276) above whatever floats over the page's end (the mini-player, the journal's box; the tab bar when nothing does) down to the screen's edge; the ramp is **64 pt** (`blur.edge.ramp`), then it holds | 14 pt, saturation ×1 (no boost, F241) | canvas, 0 → **94%** (`blur.edge.peakBottom`, F276) on `gradient.fadeToCanvas` over the ramp, then 94% to the screen's edge. Never solid | replaces the tab screens' edge inside the shell (`\.rShellTabEdge`), so there is one edge; rows stay barely visible behind the mini-player and the tabs (F241); the last row rests clear of the band |
| Journal (JR-1) | top, under the bar | grows with scroll, up to ~80 pt | 8 pt | canvas | appears only once content has scrolled under the bar |
| Page top (`pageTop`: podcasts, goals, you, sign-in; F160 and F177) | top, **anchored to the screen's top edge** | from the status bar down to 20 pt below the title (`blur.edge.clearTop`, F276); the ramp is **64 pt**, then it holds to the top | 14 pt | the page's surface, 0 → **92%** (`blur.edge.peak`, F276) over the ramp, then 92% to the top; none on a wash | at rest the first row sits just below the band, so the page is crisp; rows pass under the title, softening, and are strongest at the status bar |
| Drawer (JR-3) | bottom, under the foot | 56 pt | 6 pt | canvas | |
| Pushed pages (`rPageEdges`: an entry, a goal, the goals read, a source, what I know, every settings page; F244) | top and bottom, **anchored to the screen's edges** | as `pageTop` and the shell's bottom edge | 14 pt | the page's surface: 92% at the top, 94% at the bottom (`blur.edge.peak` / `blur.edge.peakBottom`, F276) | the top bar is drawn above the scroll view (`zIndex`) and the scroll is unclipped, so rows pass under the bar and under the page's foot (a delete row, a button) |
| Sheets and clipped lists (`rInsetEdges`: the brief, a You node, why this is here; first-run pages between their bar and their controls; F244) | top and bottom, **at the scroll view's own edges** | the 64 pt ramp; the top wakes with the scroll | 14 pt | the sheet's surface (`background.raised`) or the page's (canvas on first run): 0 → 92% at the top, 0 → 94% at the bottom (F276) | a sheet doesn't reach the screen's edges, so it isn't anchored; a row is at its faintest where the clip cuts it |

"Max blur" is the strength at the outer edge. **The blur never changes the colour of what is under it (founder, 14 Nov, F241: "the blur should not change the color of the content").** Saturation is ×1 on every preset (`blur.tab.saturation`, was ×1.5), and each material step is drawn neutral: its colour plate cleared and its own saturation boost set to 1 (`RPlainBlurView`, below). Content under an edge keeps its hue; it is only softened and veiled by the page colour. No extra filter is put over the steps, because a filter on a view above a material switches its blur off. The steps are tuned at 14 pt (`blur.tab.max`); a lighter edge (8 or 6) draws every step lighter in proportion.

**Founder decision F286:** keep the saturation-to-1 tweak for **TestFlight**, with a fail-safe guard. The existing filter must expose `inputKeys` and list `inputAmount`; its value must be a finite number. All filter reads, the layer key-path write and a read-back run inside `RObjCTry`'s Objective-C `@try`/`@catch` boundary. Clear colour plates only after the read-back equals 1. If metadata is missing, any access raises or verification fails, retain the system material and its original colour plates. This fallback can retain Apple's colour cast. **Re-decide before App Store**; F286 does not approve the tweak for the store.

**A page's edges are anchored to the screen (F160, F177).** The founder's first note on the prototype ("the readable area is too small") was built as shorter bands; that was a misread (f111). What he wanted, and picked on his phone from ramps of 64, 96 and 128: the blur sits at the screen's own edges. The top band is strongest at the status bar and fades down past the title; the bottom band is strongest behind the tabs and fades up to just above the mini-player. Each goes from clear to its strongest over 64 pt (`blur.edge.ramp`) and is **never solid**, so content stays barely visible through it.

**F241 (14 Nov, from his phone):** "the top and the bottom of that blur need to be more opaque. You can see through them way too much, especially the bottom area." The page colour now peaks at **95% at the status bar** (`blur.edge.peak`, was 85%) and **97% behind the mini-player and the tabs** (`blur.edge.peakBottom`), still on the same 64 pt ramp. His screenshot: `pipeline/state/references/blur-too-clear-tinted-14nov.webp`.

**F276 (15 Nov, items 11 and 12):** on podcasts and the journal the colour should reach a little further, and the very edge should never be fully solid, top and bottom. `blur.edge.clearTop` 12 → 20, `blur.edge.clearBottom` 24 → 36, `blur.edge.peak` 0.95 → 0.92, `blur.edge.peakBottom` 0.97 → 0.94. The Edge Lab (`-DesignLab -DesignLabPage edges`, REdgeLab.swift) shows the real shell with live sliders per edge and exports Swift tokens for him to send back.

For this the page must let its rows reach the screen's edges: the title bar is drawn above the scroll view (`zIndex`), and the scroll view is left unclipped (`scrollClipDisabled`). Podcasts, goals and you do this. The band's height is measured from the screen (`REdgeAnchor`), not set by a token.

**Across the whole app (founder, 14 Nov, F244):** "the top and bottom blur must be across the whole app, not just podcasts." Every scrolling page has the same two edges with the same strength and no colour change: the tab pages (podcasts, goals, you, the journal), every pushed page (`rPageEdges`), and every sheet or list between fixed controls (`rInsetEdges`). Left as they are, on purpose: the journals list (its day headers pin at the top on an opaque strip, and a band would veil them; its foot is `drawerFoot`), the player's transcript (its own per-line fade), the paywall (its own 64 pt fade to the canvas, approved as is, F154), the invite (a wallpaper, not one colour, so no tint can match), the share extension (not in the app yet), the diagnostics sheet and the force-update screen.

The journal's top edge (`journalTop`) is still a band under its brief card that grows with the scroll, over the first 64 pt of travel (`blur.steps.wake`); the brief card is pinned there, so there is nothing to pass under. Its bottom edge is anchored like every other page's.

## How it's built: material steps

The same build on every iOS we support. All of it lives in `RProgressBlur.swift` and `RBlurSteps.swift`; screens only ever call `.rProgressiveBlur(<preset>)`.

1. **Five materials per edge.** Each step is one `UIVisualEffectView` that only blurs.
   - **Light:** the thinnest system material (`systemUltraThinMaterialLight`), the one picked on the phone.
   - **Dark:** the older dark blur (`UIBlurEffect(style: .dark)`). The thin material can't be used in dark: it carries a filter that lifts dark colours, and five of them turned the canvas (17) into a grey stripe (41) above the mini-player (f098). The older blur is blur plus a colour boost only. In light it is the other way round: the older blur turns the warm canvas yellow, the thin material leaves it alone.
   - **Both are drawn neutral when supported (`RPlainBlurView`, F241, F286).** A material changes colour in two ways, and both are taken out: its colour plate (cleared), and its backdrop's saturation boost (`colorSaturate`, set to 1). The boost compounds: five steps overlap, each saturating what the one below already saturated, which is what turned warm artwork red-brown and orange under the edges on his phone. The material re-applies both whenever it rebuilds itself (a new effect, light to dark), so `RPlainBlurView` takes them out again on every change and layout. F286 requires one matching filter, advertised `inputKeys` and a finite numeric `inputAmount`. Metadata alone cannot make KVC safe: `RObjCTry` catches Objective-C exceptions around the filter reads, layer key-path write and read-back. Only a verified value of 1 permits plate clearing. Missing metadata, an exception or a read-back mismatch keeps the system material and its colour plates. `RBlurStepsTests.neutralColour`, `guardedSaturation`, `saturationFallback`, `throwingSaturation`, `saturationReadBack` and the view-level `materialSurvivesSaturationFailure`/`materialSurvivesSaturationMismatch` tests pin these paths.
2. **Each drawn smaller, so it blurs less.** A step is laid out at 1/s of its place and drawn back down with a plain `transform` of s. Its blur on screen shrinks by s. The scales are tokens:

   | Token | Value | Looks like |
   |---|---|---|
   | `blur.steps.scale1` | 0.08 | text just softens |
   | `blur.steps.scale2` | 0.12 | |
   | `blur.steps.scale3` | 0.18 | |
   | `blur.steps.scale4` | 0.26 | |
   | `blur.steps.scale5` | 0.36 | text dissolves |

   No step is ever drawn below `scale1`: it is the smallest one proven on a phone.
3. **Each fades in.** A step starts a little further out than the last and fades in over 1.6 step spacings (`blur.steps.feather`) on a smoothstep, through the effect view's own `mask`. UIKit keeps a copy of a mask view, so it is set again after every size change. **Never mask a view above an effect view** (a SwiftUI `.mask`, `.opacity` under 1, or a layer mask on a parent): the blur switches off (f076).
4. **They overlap towards the outer edge**, so the blur adds up there. Where the colour turns solid, every step runs on 8 pt past that point (`blur.steps.overscan`), so no step ends in sight.
5. **The colour ramp goes on top**, per the table. It is not optional: where five steps overlap with no colour over them the material leaves a faint grey. An edge with no tint (sign-in's wash) shows it faintly. Where the colour never turns solid (a page's edges), the steps run on to the band's outer end.
6. **The system's own scroll edge is switched off** on the scroll views inside (`scrollEdgeEffectHidden`), or iOS 26 and later would draw theirs over ours. On iOS 27 Apple's edge only blurs inside a scroll view's own bars, and it changes between releases.

Every step is a backdrop layer drawn by the system's compositor. Nothing runs in the app while a page scrolls, which is why it holds 120 fps.

**If the trick stops working.** Scaling a material's blur with a transform is public API but not documented behaviour. If a future iOS stops doing it, each step draws the plain material and the edge becomes a soft fade into one blur: plainer, never broken (`RBlurStepsTests.degradesToAFade`). To take the blur out altogether, set `\.rForceBlurFallback` at the root: every edge becomes the colour ramp alone. Probe the edge on each new iOS (f090: the old paused-animator trick died silently on iOS 26).

**Do not:**

- use the private `CAFilter` "variableBlur", by any route, including copying filters off a public effect view's layer. It is what Telegram and the open-source variable-blur libraries ship, and it would be the cheapest true ramp, but it is private API: App Review risk, and it can break in any release. It needs the founder's explicit OK even for a prototype (f073);
- blur with a SwiftUI shader (`layerEffect`), `drawingGroup`, Core Image or a snapshot: all of them redraw the content in the app each frame;
- hold a material at part strength with a paused `UIViewPropertyAnimator`: ignored since iOS 26 (f090);
- blur a second copy of the content (what the older Paper boards do);
- reach into an effect view's layer to change its filters, beyond the one exception above: the saturation boost set to 1 (F241, F286). That exception only sets a validated input on a filter the material already has; it adds, removes or copies no filter and names no private class. **F286 keeps this guarded exception for TestFlight; re-decide before App Store.** The thin material's grey lift in dark is still not to be removed that way;
- add steps per row or per card. One stack per edge.

## Accessibility and performance

- **Reduce Transparency on:** drop the blur and keep only the tint gradient, ending fully opaque at the outer edge so text never sits on blurred noise.
- **Reduce Motion:** no change (the blur doesn't move by itself).
- **Reduce Transparency, tested:** `RBlurStepsTests.colourOnly` (the views stay, every material is dropped).
- **Performance:** one stack of five steps per edge, never per row. A bottom edge is switched off (`active: false`, every effect nil) when its page doesn't overflow. A page's top edge is always in place (its clear end is where the first row rests), so nothing pops as a scroll starts. The bar is 120 fps with hitches under 5 ms/s on the founder's phone, with before/after numbers for any change here.
- **120 Hz:** the app's Info.plist sets `CADisableMinimumFrameDurationOnPhone`, without which an iPhone caps every app at 60 (f082). `RBlurStepsTests.highRefresh` pins it.
- **Contrast:** text that is fully inside the band is decorative (it's leaving). The interactive elements next to the band (the tab bar, transport, correct pill) must pass contrast on the tinted end of the band.

## Checking it in the app

1. Scroll slowly through each surface. There must be no visible line where the blur starts, no stair between steps, no grey band, and no doubled glyphs mid-ramp.
2. Under an edge, content keeps its own hue: no warmer, no redder, no greyer, only softer and veiled by the page colour (F241). Sample a pixel of artwork in the clear and under the band: the hue matches.
3. On SE, the spoken line or the last row must still be in the clear area.
4. At rest at the top of a page, the first row is crisp: nothing blurred or greyed before a scroll.
5. In dark, over strongly coloured artwork, look at the status bar and behind the tabs: content should be barely visible there (95% and 97%), with no warm cast.
6. Film it (light, dark, the largest text, Reduce Transparency) and check the strip frame by frame. Films of this build: `pipeline-work/videos/strips/E.blur-steps/`.
