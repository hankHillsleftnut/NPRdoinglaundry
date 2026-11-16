//
//  SessionLiveActivity.swift
//  L-live (change 54, F164, F169, F170, F280): the session ticket in the slip look ("admit one ·
//  saturday session"). Started locally for now (DEBUG); push-to-start waits on the APNs key.
//  The whole ticket opens the episode; play and pause are real buttons (AudioPlaybackIntent).
//  Same placement rules as the capture slip (CaptureLiveActivity.swift).
//
import ActivityKit
import SwiftUI
import WidgetKit

struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            SessionLockScreen(attributes: context.attributes, state: context.state, stale: context.isStale)
                .widgetURL(SessionCopy.link(context.attributes))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SessionIslandExpandedLeading(attributes: context.attributes, state: context.state).environment(\.colorScheme, .dark)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SessionIslandExpandedTrailing(attributes: context.attributes, state: context.state, stale: context.isStale)
                        .environment(\.colorScheme, .dark)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SessionIslandExpandedBottom(attributes: context.attributes, state: context.state, stale: context.isStale)
                        .environment(\.colorScheme, .dark)
                }
            } compactLeading: {
                LimitedWidth { SessionIslandLimited() } full: { SessionIslandLeading(state: context.state) }
                    .environment(\.colorScheme, .dark)
            } compactTrailing: {
                LimitedWidth { EmptyView() } full: { SessionIslandTrailing(attributes: context.attributes, state: context.state) }
                    .environment(\.colorScheme, .dark)
            } minimal: {
                LimitedWidth { SessionIslandLimited() } full: { SessionIslandMinimal(attributes: context.attributes, state: context.state) }
                    .environment(\.colorScheme, .dark)
            }
            .widgetURL(SessionCopy.link(context.attributes))
            .keylineTint(SlipPalette.accentDefault)
        }
        .supplementalActivityFamilies([.small])
    }
}

struct SessionLockScreen: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    let stale: Bool
    @Environment(\.isActivityFullscreen) private var standBy
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            SessionSmall(attributes: attributes, state: state, stale: stale)
        } else {
            SessionSlip(attributes: attributes, state: state, stale: stale, surface: standBy ? .standBy : .lockScreen)
                .activityBackgroundTint(standBy ? nil : SlipPalette.surfaceSecondaryAction)
                .activitySystemActionForegroundColor(SlipPalette.textPrimary)
        }
    }
}
