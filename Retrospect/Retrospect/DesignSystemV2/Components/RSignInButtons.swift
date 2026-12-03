//
//  RSignInButtons.swift
//  C43: one calm way in, the same on every screen that asks you to sign in. The button is Apple's
//  own `SignInWithAppleButton` (so Apple's sheet and style are used, as Apple requires), black in
//  light and white in dark, 60 high, a pill, with Paper's soft shadow under it (T1 `2I01-0`).
//  "Continue with Google" (ON-1/2 `1F54-0`) sits 12 under it only when its host hands it an action:
//  the sample flow does (decision 12); no real Google sign-in exists yet (BE2.4), so a live screen
//  passes none and the button is not there at all. It never talks to the network: its callbacks
//  go to whoever hosts it.
//
import AuthenticationServices
import SwiftUI

struct RSignInButtons: View {
    enum State: Equatable {
        case rest
        /// Sign-in is under way: the button rests disabled at `opacity.disabled` (Paper AC-1
        /// restoring) so it plainly can't be pressed twice; the wait is said under the title.
        case pending
        /// Can't be used now; the reason shows under it ("connect to sign in").
        case disabled(reason: String)
    }

    var state: State = .rest
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void
    let onCompletion: (Result<ASAuthorization, any Error>) -> Void
    /// "Continue with Google". Nil (every live screen today): the button doesn't exist.
    var onGoogle: (() -> Void)?

    private var isRest: Bool {
        state == .rest
    }

    var body: some View {
        VStack(spacing: RDimension.space2) {
            VStack(spacing: RDimension.space3) {
                // F530 (founder, 2 Dec: "the font is the same scale and the icons are the same scale, so they are
                // aligned"): Apple's system button sizes its words to its height (huge at 60), so it is drawn here
                // like Google's (Apple allows a custom "Continue with Apple" button: its logo, its words, black or
                // white). The request and the answer still go through Apple's own sheet.
                RAppleButton(onRequest: onRequest, onCompletion: onCompletion)
                if let onGoogle {
                    RGoogleButton(action: onGoogle)
                }
            }
            .opacity(opacity)
            .disabled(!isRest)
            if case let .disabled(reason) = state {
                HStack(alignment: .firstTextBaseline, spacing: RDimension.space1) {
                    RSymbol(name: "wifi.slash", size: .small, tint: RColor.textLabel)
                        .rOnFirstLine(of: .metaLine)
                    Text(reason).rText(.metaLine).foregroundStyle(RColor.textLabel)
                }
                // F363: on the page's leading edge
                .frame(maxWidth: .infinity, alignment: .leading)
                .rBlurReplace()
            }
        }
        .animation(RMotion.standard(RNumber.motionDurationFast), value: state)
    }

    /// Anything but rest is disabled, and looks it: Paper dims the restoring buttons to
    /// `opacity.disabled`, not the lighter `opacity.pending`, which left the black pill looking live.
    static func opacity(_ state: State) -> Double {
        state == .rest ? 1 : RNumber.opacityDisabled
    }

    private var opacity: Double {
        Self.opacity(state)
    }
}

/// "Continue with Google" as Paper draws it (ON-1/2 `1F54-0`): 60 high, a pill, `signInGoogleFill`
/// (white; `#131314` in dark) with Google's four-colour G at 18 and the label 12 after it, text-body
/// medium in `signInGoogleLabel`; raised without a dark border (inner-top 1, outer 0.5, contact
/// 0 1 1.5, cast 0 6 14 −6). The G is Google's brand mark, kept in its own colours.
struct RGoogleButton: View {
    let action: () -> Void

    /// The G, as Paper sizes it (`1F56-0`); it doesn't grow with type, like Apple's glyph.
    private static let mark: CGFloat = 18 // literal-ok: Paper 1F56-0

    var body: some View {
        Button(action: action) {
            HStack(spacing: RDimension.space3) {
                Image("google-g")
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.mark, height: Self.mark)
                    .accessibilityHidden(true)
                Text("Continue with Google")
                    .rText(.bodyMedium)
                    .foregroundStyle(RColor.signInGoogleLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8) // literal-ok: AX sizes keep the label on the 60 pill
            }
            .padding(.horizontal, RDimension.space4)
            .frame(maxWidth: .infinity, minHeight: RDimension.sizeControlHero)
            .modifier(LitNeutral())
            .contentShape(RShape.pill)
        }
        .rPress()
        .accessibilityIdentifier("signin.google")
    }
}

/// "Continue with Google" around its label. Light stays the white pill Paper drew; dark is the one the
/// founder picked on his phone (F524, 1 Dec: "queueWarm", from his reference, Queue's Play pill): a
/// near-flat fill one step above the page, a soft 1 pt ring, a rim light that follows the curve (F522).
/// Colours are local; DS-VARIATIONS.md DSV-1 tracks folding them into tokens.
private struct LitNeutral: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    private func w(_ a: Double) -> Color { Color.white.opacity(a) } // literal-ok: DSV-1 F524 whites

    func body(content: Content) -> some View {
        // F521: the shadows sit on the pill only. On `content` they also cast under the G and the
        // label, which smeared the words on the phone ("ugly as hell").
        content.background {
            if scheme == .dark { dark } else { light }
        }
    }

    /// Dark: queueWarm (F524).
    private var dark: some View {
        let shape = RShape.pill
        let top = 0.12 // literal-ok: DSV-1 F524 rim
        return shape.fill(LinearGradient(colors: [
            Color(red: 0.165, green: 0.161, blue: 0.153), // literal-ok: DSV-1 F524 #2A2927
            Color(red: 0.141, green: 0.137, blue: 0.129), // literal-ok: DSV-1 F524 #242321
        ], startPoint: .top, endPoint: .bottom))
            .modifier(RGoogleShadow(look: .current))
            .overlay(shape.strokeBorder(w(0.10), lineWidth: 1)) // literal-ok: DSV-1 F524 ring
            // F522: a rim that follows the pill's curve, brightest at the top and fading down the sides,
            // with a faint sheen under it (it was a flat 1 pt line across).
            .overlay {
                shape.strokeBorder(
                    LinearGradient(stops: [.init(color: w(top), location: 0), .init(color: w(0), location: 0.5)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .overlay {
                shape.fill(LinearGradient(
                    stops: [.init(color: w(top * 0.18), location: 0), .init(color: w(0), location: 0.55)],
                    startPoint: .top, endPoint: .bottom
                ))
                    .allowsHitTesting(false)
            }
    }

    /// Light (F521, founder: "i dont want anyting to change for the white button, just the black one"):
    /// exactly the white pill from before F510, as Paper draws it (ON-1/2 `1F54-0`).
    private var light: some View {
        let shape = RShape.pill
        return shape.fill(RColor.signInGoogleFill)
            .shadow(color: RColor.depthShadowContact, radius: 0.75, y: 1) // literal-ok: Paper 1F54-0 contact 0 1 1.5
            .shadow(color: RColor.depthShadowCast, radius: 4, y: 6) // literal-ok: Paper 1F54-0 cast 0 6 14 -6
            .overlay(alignment: .top) {
                shape.strokeBorder(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderDefault)
                    .mask(alignment: .top) { Rectangle().frame(height: RDimension.sizeBorderDefault) }
            }
            .overlay(shape.stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline))
    }
}

/// F526 (founder, 1 Dec: "make 10 different shadows on the button. vary them more"): the black button's
/// drop, ten ways, built so each is seen in the app. `current` picks the one in this build.
enum RGoogleShadowLook: CaseIterable {
    case none, contact, today, softLong, ambient, stacked, hardKey, warmGlow, underLight, floating
    static let current: RGoogleShadowLook = .stacked // F535: founder picked 6, stacked (2 Dec)
}

// literal-ok: F526 shadow trials, local until he picks (DSV-1)
private struct RGoogleShadow: ViewModifier {
    let look: RGoogleShadowLook
    private let amber = Color(red: 0.95, green: 0.62, blue: 0.25) // literal-ok: F526 warm glow

    func body(content: Content) -> some View {
        switch look {
        case .none:
            content
        case .contact:
            content.shadow(color: .black.opacity(0.6), radius: 0.5, y: 1) // literal-ok: F526
        case .today:
            content.shadow(color: .black.opacity(0.35), radius: 1, y: 1).shadow(color: .black.opacity(0.55), radius: 4, y: 8) // literal-ok: F526
        case .softLong:
            content.shadow(color: .black.opacity(0.3), radius: 1, y: 1).shadow(color: .black.opacity(0.5), radius: 14, y: 16) // literal-ok: F526
        case .ambient:
            content.shadow(color: .black.opacity(0.55), radius: 18, y: 0) // literal-ok: F526
        case .stacked:
            content // literal-ok: F526
                .shadow(color: .black.opacity(0.4), radius: 1, y: 1) // literal-ok: F526
                .shadow(color: .black.opacity(0.35), radius: 5, y: 5) // literal-ok: F526
                .shadow(color: .black.opacity(0.35), radius: 16, y: 18) // literal-ok: F526
        case .hardKey:
            content.shadow(color: .black.opacity(0.75), radius: 0, y: 4) // literal-ok: F526
        case .warmGlow:
            content.shadow(color: .black.opacity(0.35), radius: 1, y: 1).shadow(color: amber.opacity(0.16), radius: 16, y: 6) // literal-ok: F526
        case .underLight:
            content.shadow(color: .black.opacity(0.5), radius: 2, y: 2).shadow(color: .white.opacity(0.07), radius: 10, y: -3) // literal-ok: F526
        case .floating:
            content.shadow(color: .black.opacity(0.25), radius: 2, y: 2).shadow(color: .black.opacity(0.65), radius: 22, y: 28) // literal-ok: F526
        }
    }
}

/// "Continue with Apple" drawn like "Continue with Google" (F530): the same 60 pill, the same 18 mark, the same
/// words (body medium) 12 after it, so the two read as a pair. White with black words in dark, black with white
/// words in light, as Apple asks; Paper T1's shadow under it. Pressing it runs Apple's own sign-in sheet.
struct RAppleButton: View {
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void
    let onCompletion: (Result<ASAuthorization, any Error>) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var runner = RAppleSignInRunner()

    private static let mark: CGFloat = 18 // literal-ok: the same size as Google's G (Paper 1F56-0)

    private var fill: Color { scheme == .dark ? .white : .black } // literal-ok: Apple's button colours
    private var ink: Color { scheme == .dark ? .black : .white } // literal-ok: Apple's button colours

    var body: some View {
        Button {
            runner.run(onRequest: onRequest, onCompletion: onCompletion)
        } label: {
            HStack(spacing: RDimension.space3) {
                Image(systemName: "apple.logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.mark, height: Self.mark)
                    .accessibilityHidden(true)
                Text("Continue with Apple")
                    .rText(.bodyMedium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8) // literal-ok: AX sizes keep the label on the 60 pill
            }
            .foregroundStyle(ink)
            .padding(.horizontal, RDimension.space4)
            .frame(maxWidth: .infinity, minHeight: RDimension.sizeControlHero)
            .background {
                RShape.pill.fill(fill)
                    // Paper: contact 0 1 2, cast 0 8 16 −8 (the −8 spread is carried by the smaller radius)
                    .shadow(color: RColor.depthShadowContact, radius: 1, y: 1) // literal-ok: Paper T1 contact 0 1 2
                    .shadow(color: RColor.depthShadowCast, radius: 6, y: 8) // literal-ok: Paper T1 cast 0 8 16 -8
            }
            .contentShape(RShape.pill)
        }
        .rPress()
        .accessibilityIdentifier("signin.apple")
    }
}

/// Runs Apple's sign-in sheet for `RAppleButton` and hands the answer back, as `SignInWithAppleButton` did.
@MainActor
final class RAppleSignInRunner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var onCompletion: ((Result<ASAuthorization, any Error>) -> Void)?
    private var controller: ASAuthorizationController?

    func run(onRequest: (ASAuthorizationAppleIDRequest) -> Void, onCompletion: @escaping (Result<ASAuthorization, any Error>) -> Void) {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        onRequest(request)
        self.onCompletion = onCompletion
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        controller.performRequests()
    }

    nonisolated func authorizationController(controller _: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        MainActor.assumeIsolated { finish(.success(authorization)) }
    }

    nonisolated func authorizationController(controller _: ASAuthorizationController, didCompleteWithError error: any Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }

    nonisolated func presentationAnchor(for _: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }

    private func finish(_ result: Result<ASAuthorization, any Error>) {
        onCompletion?(result)
        onCompletion = nil
        controller = nil
    }
}
