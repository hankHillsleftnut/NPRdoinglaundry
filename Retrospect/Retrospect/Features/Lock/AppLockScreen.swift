//
//  AppLockScreen.swift
//  LOCK: the page over a locked app. A purpose page built from design-system parts, as PX is: the canvas, the
//  mark, the title, one line, and the lit "unlock" as the one lit object. The system's own Face ID prompt opens
//  over it by itself; the button is for after a cancel or a miss. Shown in its own window (`AppLockWindow`), so
//  nothing the app has presented (a sheet, a cover) can sit above it.
//
import SwiftUI

struct AppLockScreen: View {
    enum Status: Equatable {
        /// Waiting, or the system prompt is up.
        case rest
        /// Face ID and the passcode were not passed: the button stays and says so under it.
        case failed
    }

    let method: AppLock.Method
    var status: Status = .rest
    let unlock: () -> Void
    @Environment(\.rCompactHeight) private var compact

    private var margin: CGFloat {
        compact ? RDimension.space5 : RDimension.spaceScreenMargin
    }

    var body: some View {
        ZStack {
            RColor.backgroundCanvas.ignoresSafeArea()
            GeometryReader { proxy in
                ScrollView {
                    page
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height) // min, so tall text at AX sizes scrolls
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: RDimension.space0) {
            RButton(title: AppLock.button, status: status == .failed ? .error(AppLock.failedLine) : .rest, action: unlock)
                .accessibilityIdentifier("applock.unlock")
                .padding(.horizontal, margin)
                .padding(.bottom, compact ? RDimension.space4 : RDimension.space6)
        }
        .accessibilityIdentifier("screen.LOCK")
    }

    private var page: some View {
        VStack(spacing: compact ? RDimension.space5 : RDimension.space6) {
            RMark(style: .glyphDisc)
            VStack(spacing: RDimension.space3) {
                Text(AppLock.title)
                    .rText(.inkTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(AppLock.line(method))
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The cover while the app is only out of sight (the app switcher, Control Center, the background inside the grace
/// period): the canvas and nothing else. It is not the lock page, so the app never says "locked" when it isn't,
/// and nothing lit flashes on the way back in.
struct AppLockShield: View {
    var body: some View {
        RColor.backgroundCanvas
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
