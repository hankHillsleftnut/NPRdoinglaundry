//
//  CaptureStrip.swift
//  L-live (change 53, F163): the capture slip inside the app. While the app is open the system
//  hides our own Live Activity, so the same slip (`CaptureSlip`, the Live Activity's view) rides
//  at the top of the shell while a thought is taken down, processed and filed, then leaves.
//  It rises in and leaves upward (pattern Rise, never back on Z); its words blur-replace; the
//  stamp lands on pop. Haptics: recordStart, recordStop, confirm. Reduce Motion: cross-fades.
//  DEBUG builds add one mono line under it (the last capture attempt), and on returning to the app
//  list the attempts made while it was away for 8 s (the LA0 phone test; tap to hide).
//
import SwiftUI

struct CaptureStrip: View {
    var capture = Platform.Capture.Controller.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible: CaptureActivityAttributes.ContentState?
    @State private var leaving: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @State private var unseen: [Platform.Capture.Attempt] = []
    #endif

    /// The slip's corner: the Live Activity card's (Paper board D: 24).
    static let radius = RDimension.radiusCard + RDimension.space1
    /// How long a filed or saved slip stays in the app before it leaves.
    static let linger: Duration = .seconds(2.4)

    var body: some View {
        VStack(spacing: RDimension.space1) {
            if let visible {
                CaptureSlip(state: visible)
                    .background(RColor.surfaceSecondaryAction, in: RShape.rect(Self.radius))
                    .rBoxShadows(RElevation.tierFloating, radius: Self.radius)
                    .padding(.horizontal, RDimension.space3)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                #if DEBUG
                debugLine
                #endif
            }
            #if DEBUG
            if visible == nil, !unseen.isEmpty {
                unseenAttempts
            }
            #endif
        }
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationBase) : RMotion.sheet, value: visible?.phase)
        .sensoryFeedback(trigger: visible?.phase) { _, phase in
            switch phase {
            case .recording: RHaptic.recordStart
            case .processing: RHaptic.recordStop
            case .filed: RHaptic.confirm
            default: nil
            }
        }
        .onChange(of: capture.lastState, initial: true) { _, state in show(state) }
        #if DEBUG
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                showUnseenAttempts()
            }
        }
        #endif
    }

    private func show(_ state: CaptureActivityAttributes.ContentState?) {
        let ends = state.map { [.filed, .saved, .kept, .failed].contains($0.phase) } ?? false
        // an ending is only shown as the end of a slip already up (never on its own when the app opens later)
        guard !(ends && visible == nil && state?.phase != .failed) else { return }
        leaving?.cancel()
        visible = state
        guard ends else { return }
        leaving = Task { @MainActor in
            try? await Task.sleep(for: Self.linger)
            guard !Task.isCancelled else { return }
            visible = nil
        }
    }

    #if DEBUG
    /// LA0: attempts made while the app was away (Action button, Control), shown once on return.
    private var unseenAttempts: some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            ForEach(Array(unseen.enumerated()), id: \.offset) { _, attempt in
                Text(Platform.Capture.AttemptLog.line(attempt)).lineLimit(1)
            }
        }
        .font(.system(.caption2, design: .monospaced))
        .foregroundStyle(RColor.textSecondary)
        .padding(RDimension.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RColor.backgroundRaised, in: RShape.rect(RDimension.radiusField))
        .padding(.horizontal, RDimension.space3)
        .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationBase)))
        .onTapGesture { unseen = [] }
        .accessibilityHidden(true)
    }

    private func showUnseenAttempts() {
        let key = "capture.attempts.seen"
        let seen = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        let fresh = Platform.Capture.AttemptLog.read().filter { $0.at > seen }
        guard !fresh.isEmpty else { return }
        UserDefaults.standard.set(Date(), forKey: key)
        unseen = Array(fresh.suffix(4))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            unseen = []
        }
    }

    private var debugLine: some View {
        Text(Platform.Capture.AttemptLog.read().last.map(Platform.Capture.AttemptLog.line) ?? "")
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(RColor.textLabel)
            .lineLimit(1)
            .accessibilityHidden(true)
    }
    #endif
}
