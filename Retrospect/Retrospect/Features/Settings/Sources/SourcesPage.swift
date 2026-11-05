//
//  SourcesPage.swift
//  V2.settings · ST-3 sources (Paper 1GL7-0): everything retro reads, what each is for, and anything
//  that needs you. Group "connected": source rows with their wells and status (connected, the
//  "+ connect" pill, a red dot with "reconnect", the syncing ring). Only a source with its own page
//  drawn (calendar, ST-4) opens one (ST-D12). Paper's second group, "add a source ›" and "import a
//  file ›", has no drawn destination, so it is hidden until it is drawn (ST-D9; DECISIONS 5's
//  precedent for "see all").
//
import SwiftUI

struct SourcesPage: View {
    let data: any Flows.SourcesData
    let open: (SettingsRoute) -> Void
    let back: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    var notice: String? {
        data.notice
    }

    var body: some View {
        SettingsPageFrame(title: "sources", back: back) {
            SettingsLabelledGroup(label: "connected") {
                RSettingsGroup(inset: .afterIcon) {
                    ForEach(data.sources) { source in
                        VStack(alignment: .leading, spacing: RDimension.space0) {
                            RSourceRow(
                                title: source.name,
                                purpose: source.purpose,
                                symbol: source.symbol,
                                state: Self.rowState(source.status),
                                connect: { Task { await data.connect(source.id) } },
                                open: source.hasPage ? { open(.source(source.id)) } : nil
                            )
                            .accessibilityIdentifier(Self.rowIdentifier(source.id))
                            if Self.showsReconnect(source) {
                                RSourceRowConnectPill(source: source.name) { Task { await data.connect(source.id) } }
                                    .padding(.horizontal, RDimension.spaceScreenMargin)
                                    .padding(.bottom, RDimension.space4)
                                    .accessibilityIdentifier("sources.reconnect.\(source.id)")
                            }
                        }
                    }
                }
            }
            SourcesNotice(words: notice)
        }
        .task(id: ObjectIdentifier(data)) { await data.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await data.refresh() }
            }
        }
    }

    static func rowIdentifier(_ id: String) -> String { "sources.row.\(id)" }

    static func showsReconnect(_ source: Flows.Settings.Source) -> Bool {
        source.status == .needsYou && source.canConnect
    }

    static func rowState(_ status: Flows.Settings.SourceStatus) -> RSourceRow.State {
        switch status {
        case .connected: .connected
        case .syncing: .syncing
        case .needsYou: .needsAttention
        case .notConnected: .notConnected
        }
    }
}

/// Both source surfaces show and announce the same plain failure line.
struct SourcesNotice: View {
    let words: String?
    @State private var visible = false

    var body: some View {
        Group {
            if let words {
                Text(words)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.statusDangerText)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                    .accessibilityIdentifier("sources.notice")
            }
        }
        .onAppear {
            visible = true
            announce()
        }
        .onDisappear { visible = false }
        .onChange(of: words) { announce() }
    }

    private func announce() {
        if visible, let words {
            AccessibilityNotification.Announcement(words).post()
        }
    }
}
