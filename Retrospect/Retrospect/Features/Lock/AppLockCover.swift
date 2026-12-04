//
//  AppLockCover.swift
//  LOCK: the lock on the new root. The modifier feeds `AppLock.Gate` the session, the scene and the clock; the
//  model asks the phone (LocalAuthentication, `.deviceOwnerAuthentication`, so the passcode is the fallback) and
//  shows the lock page (the You map, F570) in a window of its own above the app's, so a sheet or cover the app has
//  up can't sit over it. At yes the gate lifts at once and the page stays up, untouchable, until the map has gone
//  through. While the app is only out of sight (the app switcher, the background) that window holds a plain cover
//  (`AppLockShield`), so the switcher's picture is never the journal and never a lock page that isn't true.
//
import LocalAuthentication
import SwiftUI
import UIKit

extension View {
    /// The Face ID lock over the new root. `exempt` launches (debug hosts, unit tests) never lock.
    func rAppLock(exempt: Bool) -> some View {
        modifier(AppLockCover(exempt: exempt))
    }
}

private struct AppLockCover: ViewModifier {
    let exempt: Bool
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLock.settingKey) private var enabled = AppLock.defaultEnabled
    @State private var model = AppLockModel()

    private var signedIn: Bool? {
        AppLock.signedIn(platform.sessionState)
    }

    /// F614: whether something is playing or being recorded is read at yes, not at the return: a recording an
    /// intent has just started is on by then.
    private func listenForSound() {
        model.soundLive = { [platform] in
            AppLockModel.soundLive(playback: platform.playback?.state, capture: Platform.Capture.Controller.shared.phase)
        }
    }

    func body(content: Content) -> some View {
        content
            // F570: under a lock the page sits at its start; at yes it arrives as the map goes through. A page
            // that stages its own parts (the journal) says so; any other dissolves in whole
            .rLockArrivalRoot()
            .environment(\.lockArrival, model.handoff.arrival)
            .onPreferenceChange(LockArrivalStagedKey.self) { staged in
                Task { @MainActor in model.pageStages(staged) }
            }
            // what shows through the lock page once its canvas has gone, before the page under it has arrived
            .background(RColor.backgroundCanvas.ignoresSafeArea())
            .accessibilityHidden(model.gate.covered)
            // fails closed: if the lock window can't open (no scene yet) the app under it still must not show. It is
            // drawn in the same pass as the root, so it is also what the app switcher's picture is taken from.
            .overlay {
                if model.gate.covered {
                    AppLockShield()
                }
            }
            // the window scene this root is in: on iPad each window has its own lock, over its own window
            .background {
                AppLockSceneReader { model.attach($0) }
                    .frame(width: RDimension.space0, height: RDimension.space0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onAppear(perform: listenForSound)
            .onChange(of: signedIn, initial: true) { _, now in
                model.gate.session(signedIn: now, enabled: enabled, deviceSecured: AppLockModel.deviceSecured, exempt: exempt)
                model.sync()
            }
            .onChange(of: scenePhase) { old, phase in
                let secured = AppLockModel.deviceSecured
                switch phase {
                case .background:
                    // from here a lock is a return, not a launch: the map is already in place when it shows
                    model.launching = false
                    // what was asked for before the app left has been answered; the next return starts clean
                    model.answeredAsks = LockArrivalAsks.shared.count
                    model.gate.background(at: .now, enabled: enabled, signedIn: signedIn == true, deviceSecured: secured, exempt: exempt)
                case .inactive:
                    // on the way out only (the app switcher opening); on the way back the shield is already up
                    guard old == .active else { return }
                    model.gate.inactive(enabled: enabled, signedIn: signedIn == true, deviceSecured: secured, exempt: exempt)
                case .active:
                    model.returnedAt = .now
                    model.gate.active(at: .now, enabled: enabled, signedIn: signedIn == true, deviceSecured: secured, exempt: exempt)
                @unknown default:
                    return
                }
                model.sync()
                // a launch lock decided before the app was in front could not ask yet: it asks now
                if phase == .active, model.askWhenActive {
                    Task { await model.unlock() }
                }
            }
            // the lock asks by itself once per lock, when the app is in front; a cancel leaves "try again"
            .task(id: model.gate.locks) {
                guard model.gate.locked else { return }
                await model.unlock()
            }
    }
}

/// F614: counts what the person asked the app for from outside it (a link, a widget, a Live Activity, a shortcut,
/// a notification), so a lock that opens for one of them takes the quick path. The app's doors note it; the
/// lock reads only that something was asked, never what.
@MainActor
final class LockArrivalAsks {
    static let shared = LockArrivalAsks()
    private(set) var count = 0

    func note() {
        count += 1
    }
}

/// Finds the window scene the locked root is drawn in, and says again when it changes. Told on the next turn of
/// the main actor: a view moving to its window is in the middle of an update, and the lock window opens from it.
private struct AppLockSceneReader: UIViewRepresentable {
    let found: @MainActor (UIWindowScene?) -> Void

    func makeUIView(context _: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.found = found
        return probe
    }

    func updateUIView(_ probe: Probe, context _: Context) {
        probe.found = found
    }

    final class Probe: UIView {
        var found: (@MainActor (UIWindowScene?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            Task { @MainActor [weak self] in self?.found?(scene) }
        }
    }
}

/// Asks the phone and holds the lock window. Main actor: the gate and the window change together.
@MainActor
@Observable
final class AppLockModel {
    var gate = AppLock.Gate()
    private(set) var status: AppLockScreen.Status = .idle
    @ObservationIgnored private let window = AppLockWindow()
    @ObservationIgnored private var asking = false
    /// The last ask came before the app was in front (the phone refused it as not interactive): ask on the next active.
    @ObservationIgnored private(set) var askWhenActive = false
    /// Yes has come and the map is on its way through: the page stays up, over an app that is already unlocked,
    /// until the map says it has gone.
    @ObservationIgnored private var opening = false
    /// Counts openings, so a late "it has gone" from an earlier one never ends the next.
    @ObservationIgnored private var openings = 0
    /// The app has not been away yet: the first lock is the launch's, and its map lands.
    @ObservationIgnored var launching = true
    /// The hand-off to the page under the lock: its canvas, and what that page is told (read by the cover).
    private(set) var handoff = LockHandoff()
    /// The page under the lock stages its own arrival (the journal, up, with its thread).
    @ObservationIgnored private var staged = false
    /// The page has just opened: its window leaves at once, with no fade (the map has already gone).
    @ObservationIgnored private var justOpened = false
    /// F614: what is known about why the app is being opened (`LockArrivalCue`), told by the cover.
    @ObservationIgnored var soundLive: () -> Bool = { false }
    /// When the app last came to the front: the wait on the lock page counts as time away too.
    @ObservationIgnored var returnedAt: ContinuousClock.Instant?
    /// The asks (`LockArrivalAsks`) already answered: one noted since then is why the app is being opened.
    @ObservationIgnored var answeredAsks = 0

    /// F614: something is playing (or about to) or a thought is being recorded as the app comes to the front.
    nonisolated static func soundLive(playback: Flows.PlaybackState?, capture: Platform.Capture.Controller.Phase) -> Bool {
        playback == .playing || playback == .buffering || capture != .idle
    }

    /// The phone has a passcode (and so Face ID or the passcode can be asked for).
    static var deviceSecured: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// How this phone will ask, for the page's words.
    static var method: AppLock.Method {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .passcode }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
    }

    /// Asks for Face ID or the passcode outside the lock (settings, before the lock is turned off).
    static func confirm(_ reason: String) async -> Bool {
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    /// The window scene the locked root is in (nil until it is in a window). The lock opens over that scene only.
    func attach(_ scene: UIWindowScene?) {
        guard window.scene !== scene else { return }
        window.scene = scene
        sync()
    }

    /// The page under the lock says whether it stages its own arrival.
    func pageStages(_ staged: Bool) {
        self.staged = staged
        handoff.stage(staged)
    }

    /// The map's centre in the window (the point the journal's lines scale about).
    private var mapCentre: CGPoint {
        guard let size = window.scene?.coordinateSpace.bounds.size else { return .zero }
        return LockMapLayout(size: size).centre
    }

    /// Shows or hides the window to match the gate: the lock page while locked (and while it opens), the plain
    /// shield while the app is only out of sight.
    func sync() {
        if opening, gate.shielded || gate.locked {
            // out of sight, or locked again, mid-opening: the opening is over and the gate decides
            opening = false
            status = .idle
        }
        if gate.locked, gate.backgroundedAt != nil, status == .scanning || status.isMissed {
            // r5.1 §6: Face ID was put away as the app left. Out of sight, the page goes back to rest now, so the
            // return finds a fresh lock that starts looking (the gate asks again by itself), not buttons fading out
            status = .away
        }
        if gate.locked, !handoff.arrival.hidden {
            // the lock goes up: the page under it goes to its start now, long before any yes
            handoff.lock(staged: staged, centre: mapCentre)
        } else if !gate.locked, !opening {
            handoff.end()
        }
        if !handoff.arriving {
            window.stopWatchingTouches()
        }
        if gate.locked || opening {
            let ask: () -> Void = { [weak self] in
                Task { await self?.unlock() }
            }
            let page = AppLockScreen(
                method: Self.method, status: status, launch: launching, canvas: handoff.canvas, quick: handoff.arrival.pace == .short,
                // "use passcode" asks the same way: the phone offers the passcode after Face ID (BUILD-SPEC 7)
                retry: ask, usePasscode: ask,
                opened: { [weak self, openings] delay in
                    // told from inside the lock page's own update: the release is the next turn's
                    Task { @MainActor in self?.release(after: delay, openings) }
                },
                gone: { [weak self, openings] in self?.mapGone(openings) }
            )
            window.show(AnyView(page.rReadsScreenHeight()), takesKey: !opening)
            // from yes the page is only a picture on its way out: touches go to the app under it
            window.passesTouches(opening)
        } else if gate.shielded {
            status = .idle
            // not key: the shield has nothing to press or read, and the app's window keeps its place
            window.show(AnyView(AppLockShield()), takesKey: false)
            if gate.backgroundedAt != nil {
                // gone to the background: the keyboard lives in a window above every other, so put it away
                AppLockWindow.dismissKeyboard()
            }
        } else {
            status = .idle
            window.hide(fades: !justOpened)
            justOpened = false
        }
    }

    /// Face ID, then the passcode if Face ID can't. One ask at a time.
    func unlock() async {
        guard gate.locked, !asking else { return }
        asking = true
        askWhenActive = false
        defer { asking = false }
        status = .scanning
        sync()
        let context = LAContext()
        let outcome: AppLock.Outcome
        do {
            outcome = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: AppLock.reason) ? .unlock : .failed
        } catch let error as LAError {
            outcome = AppLock.outcome(for: error.code)
        } catch {
            outcome = .failed
        }
        // locked out from under the ask (signed out meanwhile): nothing to open or to say
        guard gate.locked else { return }
        switch outcome {
        case .unlock:
            open()
        case .askWhenActive:
            askWhenActive = true
            status = .idle
        case .rest where gate.backgroundedAt != nil:
            // put away because the app left: back to rest out of sight; the return asks again (r5.1 §6)
            status = .away
        case .rest, .failed:
            status = AppLockScreen.Status.after(outcome) ?? .idle
        }
        sync()
    }

    /// Yes. The gate lifts now (the app under the page is the person's again); the page stays until the map has
    /// gone through, and no longer than `AppLock.openingLimit`.
    private func open() {
        status = .opening
        opening = true
        openings += 1
        // one step: the lock page's canvas goes and the app's own cover lifts, over a page that has been at its
        // start since the lock went up (`LockHandoff`)
        // F614: the whoosh, or the quick path when the person needs the app at once
        let asks = LockArrivalAsks.shared.count
        let waited = returnedAt.map { max(0, $0.duration(to: .now) / .seconds(1)) } ?? 0
        let away = launching ? nil : LockQuickRule.away(gate.lastAway, waitedOnLock: waited)
        let cue = LockArrivalCue(asked: asks > answeredAsks, soundLive: soundLive(), away: away)
        answeredAsks = asks
        handoff.yes(centre: mapCentre, pace: .pace(for: cue))
        // F614: from yes until the arrival has landed, any touch on the app finishes it
        window.watchTouches { [weak self] in self?.touched() }
        launching = false
        gate.unlocked()
        let opened = openings
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(AppLock.openingLimit))
            self?.mapGone(opened)
        }
    }

    /// The map has said when its inner ring passes the camera: the page under the lock is released for then.
    private func release(after delay: Double, _ count: Int) {
        guard opening, count == openings else { return }
        handoff.release(after: delay)
        lands(count)
    }

    /// F614: a touch during the arrival: the page under the lock is there now.
    func touched() {
        let hurried = handoff.arrival.hurried
        handoff.hurry()
        // every hurry lands on the hurry's own clock, not the whoosh's (an earlier `lands` still fires, harmlessly)
        if !hurried, handoff.arrival.hurried {
            lands(openings)
        }
    }

    /// The arrival's last part lands on its own clock (SwiftUI's springs): from then a touch is only a touch.
    private func lands(_ count: Int) {
        let arrival = handoff.arrival
        let wait = arrival.hurried ? RMotion.lockArrivalHurryDuration : arrival.pace.lands(after: arrival.delay)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, count == openings else { return }
            handoff.landed()
            if !handoff.arriving {
                window.stopWatchingTouches()
            }
        }
    }

    /// The map has gone through (or its time is up): the page goes, at once.
    private func mapGone(_ count: Int) {
        guard opening, count == openings else { return }
        opening = false
        justOpened = true
        status = .idle
        sync()
    }
}

/// One window's touch watcher (F614): tells of every touch that begins, and takes none.
@MainActor
final class TouchWatcher: NSObject, UIGestureRecognizerDelegate {
    let recognizer = UILongPressGestureRecognizer()
    private let touched: @MainActor () -> Void

    init(_ touched: @escaping @MainActor () -> Void) {
        self.touched = touched
        super.init()
        recognizer.minimumPressDuration = 0
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(fired))
    }

    @objc private func fired(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .began {
            touched()
        }
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        true
    }
}

/// The lock's own window, above the app's (alert level and one more), so it covers sheets and covers too.
@MainActor
final class AppLockWindow {
    /// A window of the lock's, told apart from the app's when looking for the window to give the keys back to.
    private final class LockWindow: UIWindow {}

    /// The scene of the root this lock belongs to. No scene, no window: the root's own cover holds until there is one.
    weak var scene: UIWindowScene?
    private var window: LockWindow?
    private var host: UIHostingController<AnyView>?
    /// The window on show has been made key (the lock page; the plain shield never is).
    private var tookKey = false
    /// The app's window has had the keys taken from it and not been given them back yet.
    private var owesKey = false
    /// The app's key window under the lock, made key again when the lock lifts.
    private weak var underneath: UIWindow?

    /// F614: watches for a touch on the app's own windows (never the lock's) without taking it: the recogniser
    /// cancels and delays nothing and recognises beside every other, so a tap, a scroll or a swipe that starts
    /// during the arrival goes on to what was touched exactly as it would without the watcher.
    private var watchers: [(UIWindow, TouchWatcher)] = []

    func watchTouches(_ touched: @escaping @MainActor () -> Void) {
        stopWatchingTouches()
        for window in scene?.windows ?? [] where !(window is LockWindow) {
            let watcher = TouchWatcher(touched)
            window.addGestureRecognizer(watcher.recognizer)
            watchers.append((window, watcher))
        }
    }

    func stopWatchingTouches() {
        for (window, watcher) in watchers {
            window.removeGestureRecognizer(watcher.recognizer)
        }
        watchers = []
    }

    static func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func show(_ root: AnyView, takesKey: Bool) {
        if let host {
            host.rootView = root
        } else {
            guard let scene else { return }
            let window = LockWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            // the app's own appearance (light, dark or auto), as AppearancePreference sets on the app's windows
            window.overrideUserInterfaceStyle = AppearancePreference.saved().style
            let host = UIHostingController(rootView: root)
            // see-through where the page is: at yes the lock page drops its canvas and the app shows under the map
            host.view.backgroundColor = .clear
            window.backgroundColor = .clear
            window.rootViewController = host
            // no fade in: the app must not show for a frame
            window.isHidden = false
            self.window = window
            self.host = host
        }
        guard takesKey, !tookKey, let window else { return }
        // the keyboard lives in a window above every other: put it away, so nothing typed shows over the lock
        Self.dismissKeyboard()
        // never one of the lock's own windows (an earlier lock may still be fading out and still be key): then the
        // app's window is the one already remembered
        if let key = window.windowScene?.windows.first(where: { $0.isKeyWindow && !($0 is LockWindow) }) {
            underneath = key
        }
        window.makeKey()
        tookKey = true
        owesKey = true
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Whether touches fall through the lock's window to the app's (the page while it opens).
    func passesTouches(_ passes: Bool) {
        window?.isUserInteractionEnabled = !passes
    }

    /// Takes the window away. After an opening it goes at once (the map has gone and the app is already showing
    /// through); the plain cover lifting fades, as before.
    func hide(fades: Bool = true) {
        guard let window else { return }
        self.window = nil
        host = nil
        tookKey = false
        let remove = { [weak self] in
            window.isHidden = true
            self?.returnKey()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        if !fades || UIAccessibility.isReduceMotionEnabled {
            remove()
        } else {
            UIView.animate(withDuration: RNumber.motionDurationFast, animations: { window.alpha = 0 }, completion: { _ in remove() })
        }
    }

    /// Gives the keys back to the app's window, unless a lock page that opened during the fade holds them now (a
    /// hardware keyboard must never type into the journal under a lock).
    private func returnKey() {
        guard owesKey, !tookKey else { return }
        underneath?.makeKey()
        owesKey = false
    }
}
