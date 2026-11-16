//
//  CaptureLiveActivity.swift
//  L-live (change 53, F163, F170, F280): the capture Live Activity in the slip look. The views are the
//  shared slip family (Retrospect/LiveActivities/SlipViews.swift); this file places them on the
//  system's surfaces, as the spec board does (state/research/live-activity-spec-board.png):
//  - Lock screen: the slip's paper as the tint. StandBy: the same view, default background (the system
//    scales it 2x). Watch and CarPlay: the .small view, no buttons.
//  - Island: always black, light ink. Expanded wraps the camera (.leading rec, .trailing time,
//    .bottom the tear, the slip and stop). Compact and minimal carry the live time; the iOS 27
//    limited-width circle shows the leading side only.
//
import ActivityKit
import SwiftUI
import WidgetKit

struct CaptureLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CaptureActivityAttributes.self) { context in
            CaptureLockScreen(state: context.state, stale: context.isStale)
                .widgetURL(CaptureCopy.link(for: context.state))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CaptureIslandExpandedLeading(state: context.state).environment(\.colorScheme, .dark)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CaptureIslandExpandedTrailing(state: context.state).environment(\.colorScheme, .dark)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    CaptureIslandExpandedBottom(state: context.state, stale: context.isStale).environment(\.colorScheme, .dark)
                }
            } compactLeading: {
                LimitedWidth { CaptureIslandLimited(state: context.state) } full: { CaptureIslandLeading(state: context.state) }
                    .environment(\.colorScheme, .dark)
            } compactTrailing: {
                LimitedWidth { EmptyView() } full: { CaptureIslandTrailing(state: context.state) }
                    .environment(\.colorScheme, .dark)
            } minimal: {
                LimitedWidth { CaptureIslandLimited(state: context.state) } full: { CaptureIslandMinimal(state: context.state) }
                    .environment(\.colorScheme, .dark)
            }
            .widgetURL(CaptureCopy.link(for: context.state))
            .keylineTint(SlipPalette.statusDanger)
        }
        .supplementalActivityFamilies([.small])
    }
}

/// Lock screen, StandBy, and the Watch / CarPlay .small family.
struct CaptureLockScreen: View {
    let state: CaptureActivityAttributes.ContentState
    let stale: Bool
    @Environment(\.isActivityFullscreen) private var standBy
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            CaptureSmall(state: state, stale: stale)
        } else {
            CaptureSlip(state: state, stale: stale, surface: standBy ? .standBy : .lockScreen)
                .activityBackgroundTint(standBy ? nil : SlipPalette.surfaceSecondaryAction)
                .activitySystemActionForegroundColor(SlipPalette.textPrimary)
        }
    }
}

/// The iOS 27 limited-width island (landscape, two or more activities): a 28 pt circle.
/// `isDynamicIslandLimitedInWidth` is in the iOS 27 SDK only (Xcode 27, Swift 6.4). An older Xcode
/// (CI builds with 26) has no such island, so it compiles the full view alone.
struct LimitedWidth<Limited: View, Full: View>: View {
    @ViewBuilder let limited: () -> Limited
    @ViewBuilder let full: () -> Full

    var body: some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            LimitedWidthReader(limited: limited, full: full)
        } else {
            full()
        }
        #else
        full()
        #endif
    }
}

#if compiler(>=6.4)
@available(iOS 27.0, *)
private struct LimitedWidthReader<Limited: View, Full: View>: View {
    let limited: () -> Limited
    let full: () -> Full
    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimited

    var body: some View {
        if isLimited {
            limited()
        } else {
            full()
        }
    }
}
#endif
