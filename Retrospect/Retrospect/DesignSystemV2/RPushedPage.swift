//
//  RPushedPage.swift
//  Page Slide (design-system/principles/interaction-patterns.md): a page pushed onto a navigation
//  stack, laid on top of the last and pulled off from the left edge. The motion is the system push,
//  which is interactive, follows the finger, keeps its speed and can be cancelled, so there is no custom
//  transition. `.rPushedPage()` is the one place a feature hides the navigation bar (our pages draw their
//  own header), and the one place the edge swipe is held when a page must not be left by accident
//  (`canSwipeBack: false`, e.g. an entry with unsaved words).
//
//  From iOS 26 the system also goes back on a swipe from anywhere on the page's content
//  (`interactiveContentPopGestureRecognizer`); that is what a mid-page swipe does on every pushed page here (the
//  journal's entry, "what I know", a goal), and a held page holds it together with the edge swipe.
//
//  The pop gesture's own delegate is never replaced: UIKit's already refuses to begin at the stack's
//  root, so a swipe there can't freeze the stack (replacing it with an always-true one is the way that
//  happens). This only switches the gesture off while a page that holds it is showing, and back on when
//  that page goes, never mid-gesture.
//
import SwiftUI
import UIKit

extension View {
    /// Hides the navigation bar (the page draws its own header) and keeps the swipes back on (from the edge, and
    /// from iOS 26 from anywhere on the page), or off while `canSwipeBack` is false.
    func rPushedPage(canSwipeBack: Bool = true) -> some View {
        toolbar(.hidden, for: .navigationBar)
            .background { RPopGestureHold(allowed: canSwipeBack).frame(width: RDimension.space0, height: RDimension.space0) }
    }
}

/// Tells the enclosing navigation controller whether its swipes back may begin while this page shows.
struct RPopGestureHold: UIViewControllerRepresentable {
    let allowed: Bool

    func makeUIViewController(context _: Context) -> Holder {
        Holder(allowed: allowed)
    }

    func updateUIViewController(_ controller: Holder, context _: Context) {
        controller.allowed = allowed
        controller.apply()
    }

    final class Holder: UIViewController {
        var allowed: Bool

        init(allowed: Bool) {
            self.allowed = allowed
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        /// Whether the swipe can be set right now, or has to wait for the end of a transition.
        enum Timing: Equatable {
            case now
            case afterTransition
        }

        /// A swipe in flight is the very gesture being switched: turning it off cancels the pop it is
        /// driving (swiping from page B back onto a held page A runs A's `viewWillAppear` as the gesture
        /// starts). So while a transition is interactive the change waits for it to finish.
        static func timing(transitionIsInteractive: Bool) -> Timing {
            transitionIsInteractive ? .afterTransition : .now
        }

        func apply() {
            guard viewIfLoaded?.window != nil else { return }
            settle(to: allowed)
        }

        /// The stack's swipes back: from the leading edge, and from iOS 26 from anywhere on the page's content.
        /// A page held against the one and not the other could still be left by accident.
        static func popRecognizers(of navigation: UINavigationController?) -> [UIGestureRecognizer] {
            var recognizers = [navigation?.interactivePopGestureRecognizer]
            if #available(iOS 26.0, *) {
                recognizers.append(navigation?.interactiveContentPopGestureRecognizer)
            }
            return recognizers.compactMap { $0 }
        }

        private func settle(to value: Bool, whenDone: Bool = false) {
            let recognizers = Self.popRecognizers(of: navigationController).filter { $0.isEnabled != value }
            guard !recognizers.isEmpty else { return }
            let coordinator = transitionCoordinator
            switch whenDone ? .now : Self.timing(transitionIsInteractive: coordinator?.isInteractive == true) {
            case .now:
                for recognizer in recognizers {
                    recognizer.isEnabled = value
                }
            case .afterTransition:
                // a swipe that finishes lands on this page, which then sets it; one that is cancelled
                // leaves the page it came from showing, which sets it when it reappears
                coordinator?.animate(alongsideTransition: nil) { [weak self] context in
                    guard let self, !context.isCancelled else { return }
                    settle(to: allowed, whenDone: true)
                }
            }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            settle(to: allowed)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if !allowed {
                settle(to: true)
            }
        }
    }
}
