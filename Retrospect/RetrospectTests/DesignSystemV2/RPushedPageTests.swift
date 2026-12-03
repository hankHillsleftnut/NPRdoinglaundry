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

    @Test("a held page holds every swipe back the stack has (from iOS 26, the one from anywhere on the page too)")
    func heldEverywhere() {
        let (nav, window) = stack()
        nav.pushViewController(UIHostingController(rootView: Text("page").rPushedPage(canSwipeBack: false)), animated: false)
        nav.view.layoutIfNeeded()
        let swipes = RPopGestureHold.Holder.popRecognizers(of: nav)
        let edge = nav.interactivePopGestureRecognizer
        let holdsEdge = swipes.contains { $0 === edge }
        #expect(holdsEdge)
        if #available(iOS 26.0, *), let content = nav.interactiveContentPopGestureRecognizer {
            let holdsContent = swipes.contains { $0 === content }
            #expect(holdsContent, "a mid-page swipe can't leave a held page either")
        }
        let allOff = swipes.allSatisfy { !$0.isEnabled }
        #expect(allOff)
        nav.popViewController(animated: false)
        nav.view.layoutIfNeeded()
        let allOn = swipes.allSatisfy { $0.isEnabled }
        #expect(allOn)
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
