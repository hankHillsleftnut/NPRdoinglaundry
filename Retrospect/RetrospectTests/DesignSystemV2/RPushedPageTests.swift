@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// Page Slide: `.rPushedPage` hides the bar and holds the edge swipe only when a page asks, leaving UIKit's
/// own delegate (which refuses at the stack's root) in place.
@MainActor
struct RPushedPageTests {
    private func stack() -> (UINavigationController, UIWindow) {
        let nav = UINavigationController(rootViewController: UIHostingController(rootView: Text("root").rPushedPage()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        return (nav, window)
    }

    @Test("a pushed page leaves the edge swipe on by default")
    func onByDefault() {
        let (nav, window) = stack()
        nav.pushViewController(UIHostingController(rootView: Text("page").rPushedPage()), animated: false)
        nav.view.layoutIfNeeded()
        #expect(nav.interactivePopGestureRecognizer?.isEnabled == true)
        _ = window
    }

    @Test("a page that holds it switches the swipe off while it shows, and back on when it goes")
    func heldThenReleased() {
        let (nav, window) = stack()
        nav.pushViewController(UIHostingController(rootView: Text("page").rPushedPage(canSwipeBack: false)), animated: false)
        nav.view.layoutIfNeeded()
        #expect(nav.interactivePopGestureRecognizer?.isEnabled == false)
        nav.popViewController(animated: false)
        nav.view.layoutIfNeeded()
        #expect(nav.interactivePopGestureRecognizer?.isEnabled == true)
        _ = window
    }

    @Test("the pop gesture's delegate is never replaced")
    func delegateUntouched() {
        let (nav, window) = stack()
        let before = nav.interactivePopGestureRecognizer?.delegate
        nav.pushViewController(UIHostingController(rootView: Text("page").rPushedPage(canSwipeBack: false)), animated: false)
        nav.view.layoutIfNeeded()
        #expect(nav.interactivePopGestureRecognizer?.delegate === before)
        _ = window
    }
}

@MainActor
struct RPushedPageTimingTests {
    @Test("a swipe in flight is never switched: the change waits for the transition to end")
    func waitsForAnInteractiveTransition() {
        #expect(RPopGestureHold.Holder.timing(transitionIsInteractive: true) == .afterTransition)
        #expect(RPopGestureHold.Holder.timing(transitionIsInteractive: false) == .now)
    }
}
