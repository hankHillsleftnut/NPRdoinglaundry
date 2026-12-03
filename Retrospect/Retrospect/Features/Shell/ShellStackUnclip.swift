//
//  ShellStackUnclip.swift
//  f281 (F267, F83 change 7): the journal box's shadow was cut by a hard line at the tab bar's top. The
//  journal sits in a NavigationStack, and UIKit's navigation views clip what they hold to the stack's
//  bounds, which end at the bar's top (f194). The box rests 16 above that line and its shadow falls ~50
//  below it, so the stack cut it square. This releases that clip, from the stack's content up to the
//  navigation controller's own host, so what a page lets fall past its foot (the box's shadow) lies over the
//  shell's page feet and fades into the bar's room. Hit testing is unchanged (UIKit never hits outside a
//  view's bounds), and nothing is moved or added: the page's own layers just stop being cut.
//
import SwiftUI
import UIKit

extension View {
    /// Lets this NavigationStack's content draw past the stack's foot (f281). Put it on the stack's root.
    func shellStackUnclipped() -> some View {
        background(ShellStackUnclip().allowsHitTesting(false).accessibilityHidden(true))
    }
}

private struct ShellStackUnclip: UIViewRepresentable {
    func makeUIView(context _: Context) -> ShellStackUnclipView { ShellStackUnclipView() }
    func updateUIView(_ view: ShellStackUnclipView, context _: Context) { view.release() }
}

final class ShellStackUnclipView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        release()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        release()
    }

    /// Unclips every view from here up to the navigation controller's view and the host that holds it.
    func release() {
        guard window != nil, let navigation = Self.navigation(from: self) else { return }
        let stop = navigation.view.superview
        var view = superview
        while let current = view {
            if current.clipsToBounds {
                current.clipsToBounds = false
            }
            if current === stop {
                break
            }
            view = current.superview
        }
    }

    private static func navigation(from view: UIView) -> UINavigationController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let navigation = current as? UINavigationController {
                return navigation
            }
            responder = current.next
        }
        return nil
    }
}

/// F556 (founder, 3 Dec: "get rid of all of the clipping shadows between pages"): in the shell the pages lie side by
/// side over the shell's own canvas, the later tab on top, so a page that paints its own canvas covers the shadows
/// the page to its left lets fall past its edge, cut square at the seam mid-swipe. In the shell a tab page leaves its
/// canvas to the shell; out of it (launcher, a pushed copy) it paints its own. Its navigation container goes clear
/// too, so the stack's opaque plate doesn't paint over them instead. Touches are unchanged: a clear background never
/// took them.
private struct ShellPageCanvas: ViewModifier {
    @Environment(\.rShellTabEdge) private var shellTabEdge

    func body(content: Content) -> some View {
        if shellTabEdge == nil {
            content.background(RColor.backgroundCanvas.ignoresSafeArea())
        } else {
            content.containerBackground(Color.clear, for: .navigation)
        }
    }
}

extension View {
    /// A tab page's canvas: the shell's own in the shell, so the neighbours' shadows lie over it (F556).
    func shellPageCanvas() -> some View {
        modifier(ShellPageCanvas())
    }
}
