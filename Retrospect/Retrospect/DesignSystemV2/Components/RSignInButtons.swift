//
//  RSignInButtons.swift
//  C43: one calm way in, the same on every screen that asks you to sign in. "Continue with Apple" is
//  drawn here (`RAppleButton`, F530) to pair with Google's and runs Apple's own sign-in sheet
//  (`RAppleSignInRunner`): black in light and white in dark, 60 high, a pill, Paper's soft shadow under
//  it (T1 `2I01-0`). "Continue with Google" (ON-1/2 `1F54-0`) sits 12 under it only when its host hands
//  it an action: the sample flow does (decision 12), and a live screen does once Google sign-in is
//  configured (`SignInModel.offersGoogle`); otherwise the button is not there at all. Neither button
//  talks to the network: their callbacks go to whoever hosts them.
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
    /// "Continue with Google". Nil (no Google sign-in configured): the button doesn't exist.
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

/// "Continue with Google" (ON-1/2 `1F54-0`): 60 high, a pill, Google's four-colour G at 18 and the label
/// 12 after it, text-body medium in `signInGoogleLabel`. Light is Paper's white pill (`signInGoogleFill`;
/// inner-top 1, outer 0.5, contact 0 1 1.5, cast 0 6 14 −6); dark is the founder's queueWarm (`LitNeutral`,
/// F524), not Google's `#131314`. The G is Google's brand mark, kept in its own colours.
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
            if scheme == .dark {
                dark
            } else {
                light
            }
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
            .modifier(RSignInStackedDrop())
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

/// The drop under both sign-in pills in dark: "stacked" (F535, founder, 2 Dec: "6, stacked for shadows", from
/// the ten F526 trials). Three layers: contact, a near drop, a long soft one. Google's dark pill and Apple's
/// white one take the same recipe, so the pair sits at one height. Local values; DSV-1 tracks the tokens.
private struct RSignInStackedDrop: ViewModifier {
    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(0.4), radius: 1, y: 1) // literal-ok: DSV-1 F535 stacked, contact
            .shadow(color: .black.opacity(0.35), radius: 5, y: 5) // literal-ok: DSV-1 F535 stacked, near drop
            .shadow(color: .black.opacity(0.35), radius: 16, y: 18) // literal-ok: DSV-1 F535 stacked, long drop
    }
}

/// "Continue with Apple" drawn like "Continue with Google" (F530): the same 60 pill, the same 18 mark, the same
/// words (body medium) 12 after it, so the two read as a pair. White with black words in dark, black with white
/// words in light, as Apple asks. Light keeps Paper T1's shadow; dark takes the same stacked drop as Google's
/// pill under it (F535), so one doesn't float higher than the other. Pressing it runs Apple's own sign-in sheet.
struct RAppleButton: View {
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void
    let onCompletion: (Result<ASAuthorization, any Error>) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var runner = RAppleSignInRunner()

    private static let mark: CGFloat = 18 // literal-ok: the same size as Google's G (Paper 1F56-0)

    private var fill: Color {
        scheme == .dark ? .white : .black // literal-ok: Apple's button colours
    }

    private var ink: Color {
        scheme == .dark ? .black : .white // literal-ok: Apple's button colours
    }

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
                if scheme == .dark {
                    RShape.pill.fill(fill).modifier(RSignInStackedDrop())
                } else {
                    RShape.pill.fill(fill)
                        // Paper: contact 0 1 2, cast 0 8 16 −8 (the −8 spread is carried by the smaller radius)
                        .shadow(color: RColor.depthShadowContact, radius: 1, y: 1) // literal-ok: Paper T1 contact 0 1 2
                        .shadow(color: RColor.depthShadowCast, radius: 6, y: 8) // literal-ok: Paper T1 cast 0 8 16 -8
                }
            }
            .contentShape(RShape.pill)
        }
        .rPress()
        .accessibilityIdentifier("signin.apple")
    }
}

/// Runs Apple's sign-in sheet for `RAppleButton` and hands the answer back, as `SignInWithAppleButton` did.
/// One request at a time: a second tap while Apple's sheet is on its way (or up) is ignored, so the request and
/// the nonce bound to it by `onRequest` are the ones Apple answers.
@MainActor
final class RAppleSignInRunner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var onCompletion: ((Result<ASAuthorization, any Error>) -> Void)?
    private var controller: ASAuthorizationController?
    /// Starts the request (Apple's sheet). A test passes its own, so nothing is shown.
    private let perform: @MainActor (ASAuthorizationController) -> Void

    init(perform: @escaping @MainActor (ASAuthorizationController) -> Void = { $0.performRequests() }) {
        self.perform = perform
    }

    /// A request is with Apple and hasn't been answered yet.
    var isRunning: Bool {
        controller != nil
    }

    func run(onRequest: (ASAuthorizationAppleIDRequest) -> Void, onCompletion: @escaping (Result<ASAuthorization, any Error>) -> Void) {
        guard controller == nil else { return } // a sheet is already on its way: keep its request and nonce
        let request = ASAuthorizationAppleIDProvider().createRequest()
        onRequest(request)
        self.onCompletion = onCompletion
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        perform(controller)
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
            if let key = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
                return key
            }
            // no key window (rare, mid-transition): a window of the scene in front, never a window in no scene
            let front = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            if let front {
                return front.windows.first ?? ASPresentationAnchor(windowScene: front)
            }
            return ASPresentationAnchor()
        }
    }

    /// Hands the answer on once and lets go of the request, so the button can run again.
    private func finish(_ result: Result<ASAuthorization, any Error>) {
        let completion = onCompletion
        onCompletion = nil
        controller = nil
        completion?(result)
    }
}
