//
//  RFeedback.swift
//  P.state-coverage: the one facade for state haptics (a message landed, a send failed, the page went
//  offline, listening started or stopped). Each event maps onto an existing `RHaptic` token; offline is quiet
//  by design (nil). `View.rFeedback` fires the haptic exactly as `.sensoryFeedback` did (same token, same
//  trigger rule) and, in DEBUG only, reports the event to `RFeedback.spy` so a test can pin it. No animation,
//  no new token. Component-local taps, ticks and reveals stay on `.sensoryFeedback`.
//
import SwiftUI

enum RFeedback {
    enum Event: String, CaseIterable {
        case landed, failed, offline, listenStart, listenStop
    }

    /// The haptic for an event; nil means quiet (offline).
    static func haptic(for event: Event) -> SensoryFeedback? {
        switch event {
        case .landed: RHaptic.confirm
        case .failed: RHaptic.error
        case .offline: nil
        case .listenStart: RHaptic.listenStart
        case .listenStop: RHaptic.listenStop
        }
    }

    /// Once per arrival: a new non-nil value (an entry id) after a different one.
    static func landedFires(old: String?, new: String?) -> Bool { old != new && new != nil }

    /// Once per failure: the flag turns true.
    static func failedFires(old: Bool, new: Bool) -> Bool { !old && new }

    /// Once per outage: the flag turns true (a person is offline now).
    static func offlineFires(old: Bool, new: Bool) -> Bool { !old && new }

    #if DEBUG
    /// Records the events that fired. Tests install one and clear it in `defer`; nil outside tests.
    @MainActor
    final class Spy {
        private(set) var events: [Event] = []
        func record(_ event: Event) { events.append(event) }
    }

    @MainActor static var spy: Spy?
    #endif
}

private struct RFeedbackModifier<Trigger: Equatable>: ViewModifier {
    let event: RFeedback.Event
    let trigger: Trigger
    let fires: (Trigger, Trigger) -> Bool

    func body(content: Content) -> some View {
        let base = content.sensoryFeedback(trigger: trigger) { old, new in
            fires(old, new) ? RFeedback.haptic(for: event) : nil
        }
        #if DEBUG
        base.onChange(of: trigger) { old, new in
            if fires(old, new) {
                RFeedback.spy?.record(event)
            }
        }
        #else
        base
        #endif
    }
}

extension View {
    /// The state haptic for `event`, when `fires(old, new)` holds as `trigger` changes.
    func rFeedback<Trigger: Equatable>(
        _ event: RFeedback.Event,
        trigger: Trigger,
        when fires: @escaping (Trigger, Trigger) -> Bool
    ) -> some View {
        modifier(RFeedbackModifier(event: event, trigger: trigger, fires: fires))
    }
}
