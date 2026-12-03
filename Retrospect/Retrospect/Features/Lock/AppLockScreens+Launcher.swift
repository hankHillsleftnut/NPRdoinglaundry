//
//  AppLockScreens+Launcher.swift
//  LOCK in the launcher (T02): `-Screen LOCK -State rest|error`, the lock page alone with no system prompt.
//  `rest` is the page as it sits locked (the map asleep, in place); `error` is the page after Face ID and the
//  passcode were not passed ("you" unlit, "try again" and "use passcode"). The launcher itself is never locked
//  (`AppLock.isExempt`).
//
#if DEBUG
import SwiftUI

enum AppLockScenario: String, CaseIterable {
    case rest, error
}

enum AppLockScreenGroup: ScreenGroup {
    static let name = "app lock"
    static var screens: [LaunchableScreen] {
        [
            LaunchableScreen(id: "LOCK", states: AppLockScenario.allCases.map(\.rawValue)) { arguments in
                let scenario = AppLockScenario(rawValue: arguments.state) ?? .rest
                return AnyView(AppLockScreen(method: .faceID, status: scenario == .error ? .missed(line: true) : .idle, retry: {}, usePasscode: {}))
            },
        ]
    }
}

#Preview("lock") { AppLockScreen(method: .faceID, retry: {}, usePasscode: {}) }
#Preview("lock · looking") { AppLockScreen(method: .faceID, status: .scanning, launch: true, retry: {}, usePasscode: {}) }
#Preview("lock · missed") { AppLockScreen(method: .faceID, status: .missed(line: true), retry: {}, usePasscode: {}) }
#endif
