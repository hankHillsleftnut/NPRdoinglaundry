//
//  PrivacyProvidersSheet.swift
//  V2.settings · ST-5 "where your data goes" (29 Dec; App Review 5.1.2(i)): the outside companies that are sent
//  a person's data and what each is sent, the same list the first run's privacy page asks them to agree to
//  (`PrivacyModel.providers`, one source), and the privacy policy. The sheet's content only: the host draws
//  the raised panel, the grabber, the scrim and the side inset. Words on one leading edge; the title and its
//  line a pair apart, each company an item apart, the groups a group apart; it scrolls only when the words are
//  taller than the sheet (the largest text sizes). Nothing here states where a server is: no region is confirmed.
//
import SwiftUI

struct PrivacyProvidersSheet: View {
    static let title = "where your data goes"
    static let line = "to work, retro sends these companies what is listed under each. it never sells it."

    /// The companies and what each is sent: the first run's own list.
    var providers: [PrivacyModel.Provider] = PrivacyModel.providers
    /// The privacy policy; nil (the plist has none) leaves the link out.
    var policy: URL? = PrivacyModel.policyURL
    /// "read the privacy policy": the page opens it in the in-app browser sheet.
    let openPolicy: (URL) -> Void

    var body: some View {
        // at the largest text sizes the list is taller than the sheet: it scrolls (the host pulls the sheet only
        // from the top of the scroll), and at ordinary sizes it rests without a bounce
        ScrollView {
            words
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("screen.ST-5.providers")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: RSpace.group) {
            VStack(alignment: .leading, spacing: RSpace.pair) {
                Text(Self.title)
                    .rText(.displayTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.line)
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: RSpace.item) {
                ForEach(providers) { provider in
                    VStack(alignment: .leading, spacing: RSpace.optical) {
                        Text(provider.name)
                            .rText(.bodyMedium)
                            .foregroundStyle(RColor.textPrimary)
                        Text(provider.sees)
                            .rText(.textMd)
                            .foregroundStyle(RColor.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(provider.name): \(provider.sees)")
                }
            }
            .accessibilityIdentifier("providers.list")
            if let policy {
                Button(PrivacyModel.policyLink) { openPolicy(policy) }
                    .rText(.textMd)
                    .foregroundStyle(RColor.textLink)
                    .frame(minHeight: RDimension.sizeTouchTarget)
                    .contentShape(Rectangle())
                    .rPress(small: true)
                    .accessibilityRemoveTraits(.isButton)
                    .accessibilityAddTraits(.isLink)
                    .accessibilityHint("opens in a browser sheet")
                    .accessibilityIdentifier("providers.policy")
            }
        }
        // no side margin of its own: the host insets every sheet (F563)
        .padding(.top, RDimension.space5)
        .padding(.bottom, RDimension.space6)
        // the words start under the grabber (sheets group from the top), on one leading edge
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
#Preview("ST-5 where your data goes") {
    RSheetHost {
        RColor.backgroundCanvas
            .ignoresSafeArea()
            .rSheet(isPresented: .constant(true), detent: .full) {
                PrivacyProvidersSheet { _ in }
            }
    }
}
#endif
