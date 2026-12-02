//
//  AppLockCover.swift
//  LOCK: the lock on the new root. The modifier feeds `AppLock.Gate` the session, the scene and the clock; the
//  model asks the phone (LocalAuthentication, `.deviceOwnerAuthentication`, so the passcode is the fallback) and
//  shows the lock page in a window of its own above the app's, so a sheet or cover the app has up can't sit over
//  it, and the app switcher's picture is the lock page, not the journal.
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

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(model.gate.covered)
            .onChange(of: signedIn, initial: true) { _, now in
                model.gate.session(signedIn: now, enabled: enabled, deviceSecured: AppLockModel.deviceSecured, exempt: exempt)
                model.sync()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    model.gate.background(
                        at: .now, enabled: enabled, signedIn: signedIn == true, deviceSecured: AppLockModel.deviceSecured, exempt: exempt
                    )
                case .active:
                    model.gate.active(
                        at: .now, enabled: enabled, signedIn: signedIn == true, deviceSecured: AppLockModel.deviceSecured, exempt: exempt
                    )
                default:
                    // inactive (Control Center, the Face ID prompt itself) changes nothing
                    return
                }
                model.sync()
                // a launch lock decided before the app was in front could not ask yet: it asks now
                if phase == .active, model.askWhenActive {
                    Task { await model.unlock() }
                }
            }
            // the lock asks by itself once per lock, when the app is in front; a cancel leaves the button
            .task(id: model.gate.locks) {
                guard model.gate.locked else { return }
                await model.unlock()
            }
    }
}

/// Asks the phone and holds the lock window. Main actor: the gate and the window change together.
@MainActor
@Observable
final class AppLockModel {
    var gate = AppLock.Gate()
    private(set) var status: AppLockScreen.Status = .rest
    @ObservationIgnored private let window = AppLockWindow()
    @ObservationIgnored private var asking = false
    /// The last ask came before the app was in front (the phone refused it as not interactive): ask on the next active.
    @ObservationIgnored private(set) var askWhenActive = false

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

    /// Shows or hides the window to match the gate.
    func sync() {
        if gate.covered {
            if !gate.locked {
                status = .rest
            }
            window.show(AppLockScreen(method: Self.method, status: status) { [weak self] in
                Task { await self?.unlock() }
            })
        } else {
            status = .rest
            window.hide()
        }
    }

    /// Face ID, then the passcode if Face ID can't. One ask at a time.
    func unlock() async {
        guard gate.locked, !asking else { return }
        asking = true
        askWhenActive = false
        defer { asking = false }
        status = .rest
        sync()
        let context = LAContext()
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: AppLock.reason) {
                gate.unlocked()
            }
        } catch let error as LAError {
            switch error.code {
            case .passcodeNotSet:
                // the passcode was turned off: the phone has nothing to ask with, so the lock lifts (as in the old app)
                gate.unlocked()
            case .notInteractive:
                askWhenActive = true
                status = .rest
            case .userCancel, .systemCancel, .appCancel:
                status = .rest
            default:
                status = .failed
            }
        } catch {
            status = .failed
        }
        sync()
    }
}

/// The lock page's own window, above the app's (alert level and one more), so it covers sheets and covers too.
@MainActor
final class AppLockWindow {
    private var window: UIWindow?
    private var host: UIHostingController<AnyView>?
    /// The app's key window under the lock, made key again when the lock lifts.
    private weak var underneath: UIWindow?

    func show(_ screen: AppLockScreen) {
        let root = AnyView(screen.rReadsScreenHeight())
        if let host {
            host.rootView = root
            window?.alpha = 1
            return
        }
        guard let scene = Self.scene else { return }
        // the keyboard lives in a window above every other: put it away, so nothing typed shows over the lock
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        underneath = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        // the app's own appearance (light, dark or auto), as AppearancePreference sets on the app's windows
        window.overrideUserInterfaceStyle = AppearancePreference.saved().style
        let host = UIHostingController(rootView: root)
        window.rootViewController = host
        // no fade in: the app must not show for a frame
        window.makeKeyAndVisible()
        self.window = window
        self.host = host
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func hide() {
        guard let window else { return }
        self.window = nil
        host = nil
        let underneath = underneath
        let remove = {
            window.isHidden = true
            underneath?.makeKey()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        if UIAccessibility.isReduceMotionEnabled {
            remove()
        } else {
            UIView.animate(withDuration: RNumber.motionDurationFast, animations: { window.alpha = 0 }, completion: { _ in remove() })
        }
    }

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}
