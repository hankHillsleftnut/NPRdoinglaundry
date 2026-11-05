//
//  SourcePage.swift
//  V2.settings · ST-4 a source (Paper 1GNV-0, calendar): what it reads and what it helps retro see,
//  in two labelled sentences; when it last read, with "sync now"; then, alone and last in the thumb
//  zone, "disconnect…" and "delete what it read…", each asking first in the part 24 dialog.
//  ST-D14: the dialogs' words aren't drawn; these are the settings cards' (C50.1 #1, #2), to confirm.
//  ST-D15: after a sync the line reads "last read just now" (not drawn).
//
import SwiftUI

struct SourcePage: View {
    enum Asking: Equatable {
        case disconnect, delete
    }

    let data: any Flows.SourcesData
    let id: Flows.Settings.Source.ID
    let back: () -> Void
    /// After a disconnect: leave this page, if it is still the one showing.
    var leave: () -> Void = {}
    @State private var asking: Asking?
    @State private var syncing = false

    init(
        data: any Flows.SourcesData,
        id: Flows.Settings.Source.ID,
        back: @escaping () -> Void,
        leave: @escaping () -> Void = {}
    ) {
        self.data = data
        self.id = id
        self.back = back
        self.leave = leave
    }

    var showsSync: Bool {
        hasConnectedSource && data.capabilities.canSync
    }

    var notice: String? {
        data.notice
    }

    var showsReconnect: Bool {
        data.source(id).map(SourcesPage.showsReconnect) ?? false
    }

    var showsDisconnect: Bool {
        hasConnectedSource && data.capabilities.canDisconnect
    }

    var showsDeleteData: Bool {
        hasConnectedSource && data.capabilities.canDeleteData
    }

    private var hasConnectedSource: Bool {
        guard let source = data.source(id) else { return false }
        return source.status != .notConnected
    }

    var body: some View {
        let source = data.source(id)
        SettingsPageFrame(title: source?.name ?? "", groupSpacing: RDimension.space6, back: back) {
            if let source, source.status == .notConnected {
                if source.canConnect {
                    RSourceRowConnectPill(source: source.name) { Task { await data.connect(id) } }
                }
            } else if let source {
                about("reads", source.reads)
                about("helps me see", source.helpsMeSee)
                if showsReconnect {
                    RSourceRowConnectPill(source: source.name) { Task { await data.connect(id) } }
                        .padding(.horizontal, RDimension.spaceScreenMargin)
                        .accessibilityIdentifier("source.reconnect.\(id)")
                }
                if showsSync {
                    SettingsActionRow(
                        title: source.lastRead ?? "",
                        pill: "sync now",
                        pending: syncing || source.status == .syncing,
                        action: sync
                    )
                    .accessibilityIdentifier("source.sync.\(id)")
                } else if let lastRead = source.lastRead {
                    Text(lastRead)
                        .rText(.rowTitle)
                        .foregroundStyle(RColor.textPrimary)
                        .padding(.horizontal, RDimension.spaceScreenMargin)
                        .accessibilityIdentifier("source.lastRead.\(id)")
                }
            }
            SourcesNotice(words: notice)
        } danger: {
            if let source, showsDisconnect || showsDeleteData {
                VStack(spacing: RDimension.space0) {
                    if showsDisconnect {
                        RSettingsRow(
                            title: "disconnect…",
                            subline: "stops reading; keeps what it read",
                            symbol: "exclamationmark.circle",
                            trailing: .none,
                            danger: true
                        ) { asking = .disconnect }
                    }
                    if showsDeleteData {
                        RSettingsRow(
                            title: "delete what it read…",
                            subline: "removes it from what retro knows",
                            symbol: "exclamationmark.circle",
                            trailing: .none,
                            danger: true
                        ) { asking = .delete }
                    }
                }
                .accessibilityIdentifier("source.danger.\(source.id)")
            }
        }
        .rDialog(isPresented: isAsking) { dialog }
        #if DEBUG
        .modifier(SourcePageLaunchAsk(asking: $asking, capabilities: data.capabilities))
        #endif
    }

    @ViewBuilder private func about(_ label: String, _ sentence: String?) -> some View {
        if let sentence {
            VStack(alignment: .leading, spacing: RDimension.space0) {
                RSectionLabel(title: label)
                Text(sentence)
                    .rText(.body)
                    .foregroundStyle(RColor.textPrimary)
                    .rBalancedLines()
                    .padding(.top, RDimension.space1)
            }
            .padding(.horizontal, RDimension.spaceScreenMargin)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var dialog: some View {
        let name = data.source(id)?.name ?? ""
        switch asking {
        case .disconnect:
            RDialog(
                title: "disconnect \(name)?",
                line: "retro stops reading \(name). what it already read stays. you can connect it again any time.",
                confirmTitle: "disconnect",
                cancelTitle: "cancel",
                confirm: disconnect,
                cancel: { asking = nil }
            )
        case .delete:
            RDialog(
                title: "delete what \(name) gave retro?",
                line: "everything retro took from \(name) goes, and what it learned from it. this can't be undone.",
                confirmTitle: "delete it",
                cancelTitle: "cancel",
                confirm: deleteData,
                cancel: { asking = nil }
            )
        case nil:
            EmptyView()
        }
    }

    private var isAsking: Binding<Bool> {
        Binding { asking != nil } set: {
            if !$0 {
                asking = nil
            }
        }
    }

    private func sync() {
        guard showsSync else { return }
        syncing = true
        Task {
            await data.sync(id)
            syncing = false
        }
    }

    /// Stops reading, then back to the list, where the source now offers "connect".
    private func disconnect() {
        asking = nil
        guard showsDisconnect else { return }
        Task {
            await data.disconnect(id)
            leave()
        }
    }

    private func deleteData() {
        asking = nil
        guard showsDeleteData else { return }
        Task { await data.deleteData(of: id) }
    }
}
