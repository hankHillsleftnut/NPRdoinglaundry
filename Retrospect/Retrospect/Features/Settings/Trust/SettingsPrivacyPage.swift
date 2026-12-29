//
//  SettingsPrivacyPage.swift
//  V2.settings · ST-5 privacy (Paper 1GP6-0). Your ambient switch ("read in the background": off means
//  retro learns only from what you send it), where your data goes, a copy of your data, and,
//  alone and last in the thumb zone, deleting it. The switch applies at once. "where your data goes"
//  (29 Dec) opens the companies the first run's privacy page names, with what each is sent, and the
//  privacy policy; it replaces Paper's "where it's processed · europe · named providers", which was not
//  true (the server is not in Europe, and no region is stated until every one is confirmed). Undrawn, so
//  inert and saying "not available yet": the export (G13, ST-D18). The delete dialog's
//  words are provisional (ST-D19) and nothing after a delete is drawn, so confirming closes it. The
//  founder's paused-for-everyone switch has no look yet (ST-D20).
//
import SwiftUI

struct SettingsPrivacyPage: View {
    let data: any Flows.SettingsTrustData
    let back: () -> Void
    @State private var deleting = false
    @State private var status = RDialog.Status.rest
    /// "where your data goes" is open.
    @State private var showingProviders = false
    /// The privacy policy, open in the in-app browser sheet (audit H2).
    @State private var legalPage: LegalPage?

    var body: some View {
        RSheetHost {
            page
        }
        .legalPageSheet($legalPage)
    }

    private var page: some View {
        SettingsPageFrame(title: "privacy", back: back) {
            RSettingsGroup {
                SettingsSwitchRow(
                    title: "read in the background",
                    subline: "off means retro only learns from what you send it",
                    isOn: Binding { data.ambient.enabled } set: { isOn in
                        // the switch shows what is saved: if this fails, it snaps back (contract 06 §1)
                        Task { try? await data.setAmbient(enabled: isOn) }
                    }
                )
                .accessibilityIdentifier("privacy.readInBackground")
                RSettingsRow(title: Self.providersTitle, subline: Self.providersSubline) { showingProviders = true }
                    .accessibilityIdentifier("privacy.providers")
                SettingsActionRow(title: "download my data", pill: "export", symbol: "arrow.down.to.line")
            }
        } danger: {
            RSettingsRow(
                title: "delete my data…",
                subline: "everything retro knows about you",
                symbol: "exclamationmark.circle",
                trailing: .none,
                danger: true
            ) {
                status = .rest
                deleting = true
            }
            .accessibilityIdentifier("privacy.delete")
        }
        .background {
            Color.clear.rSheet(isPresented: $showingProviders, detent: .full) {
                PrivacyProvidersSheet { legalPage = LegalPage(url: $0) }
            }
        }
        .rDialog(isPresented: $deleting) {
            RDialog(
                title: "delete my data?",
                line: "this removes everything retro knows about you. your account stays. it can't be undone.",
                confirmTitle: "delete my data",
                status: status
            ) {
                Task { await confirmDelete() }
            } cancel: {
                deleting = false
            }
        }
        #if DEBUG
        .modifier(SettingsLaunchDialogOpen(isPresented: $deleting))
        #endif
    }

    /// The row that opens the companies' list (29 Dec). App strings, true of the app: no region is named.
    static let providersTitle = "where your data goes"
    static let providersSubline = "the companies retro uses, and what each is sent"

    private func confirmDelete() async {
        // a second tap before the dialog re-renders does nothing
        guard status != .pending else { return }
        status = .pending
        do {
            try await data.deleteMyData()
            status = .rest
            deleting = false
        } catch {
            // provisional words, as the RDialog gallery's (ST-D19)
            status = .error(message: "retro couldn't be reached. try again.")
        }
    }
}

#if DEBUG
#Preview("ST-5 privacy") {
    SettingsPrivacyPage(data: SampleSettings(), back: {})
}
#endif
