//
//  FirstHomeDrawerTests.swift
//  Post-alpha item 7 (High, founder's walkthrough on 2c9598c8, F276): after the sample onboarding, the journal's
//  drawer button did nothing and no swipe opened the drawer, so settings could not be reached. First home was
//  mounted bare: no drawer stack around it, and no opener, so its button was drawn inert (FH-Q6 A, from before the
//  drawer existed). These pin the fix: first home sits in the drawer stack in every host, its button opens the
//  drawer, and the drawer is there for the edge swipe.
//
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct FirstHomeDrawerTests {
    @MainActor
    final class Reports {
        var feet: [ShellDrawerFoot?] = []
    }

    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    @Test("after first run, the journal's drawer button is live and opens the drawer it sits in front of (item 7)")
    func buttonOpensTheDrawer() {
        let flow = SampleFlowModel(store: MemoryFlowStore(), start: .firstHome)
        var opened = 0
        let page = SampleFirstHomeTab.firstHome(flow: flow, isShown: true) { opened += 1 }
        // a nil opener is what drew the button inert (allowsHitTesting(false), "not available yet") on 2c9598c8
        let button = try? #require(page.journal.openDrawer)
        button?()
        #expect(opened == 1, "first home's button opens the drawer")
    }

    @Test("the open drawer, asked for by the button, turns the pages: the shell's arbiter hears it (item 7)")
    func drawerOpensWhenAsked() async throws {
        let flow = SampleFlowModel(store: MemoryFlowStore(), start: .firstHome)
        let arbiter = ShellSwipeArbiter()
        let window = try host(
            SampleFirstHomeTab(flow: flow, isShown: true, startsOpen: true)
                .environment(\.shellSwipe, arbiter)
        )
        defer { window.isHidden = true }
        for _ in 0 ..< 200 where !arbiter.drawerOpen {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(arbiter.drawerOpen, "the drawer behind first home opened")
    }

    @Test("after first run, the drawer is behind first home for the edge swipe, and the shell gives that swipe to it (item 7)")
    func edgeSwipeHasItsDrawer() async throws {
        let flow = SampleFlowModel(store: MemoryFlowStore(), start: .firstHome)
        let reports = Reports()
        let window = try host(
            SampleFirstHomeTab(flow: flow, isShown: true)
                .environment(\.shellSwipe, ShellSwipeArbiter())
                .environment(\.shellDrawerFoot, ShellWord(owner: reports) { reports.feet.append($0) })
        )
        defer { window.isHidden = true }
        for _ in 0 ..< 200 where reports.feet.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        // the drawer's host reports where its pages are from the first frame: it is mounted around first home
        #expect(!reports.feet.isEmpty, "first home sits in the drawer's host")
        // a swipe right from the journal's leading edge, on the journal tab, is the drawer's
        let edge = ShellSwipeRule.Touch(tab: .journal, across: 40, down: 2)
        #expect(ShellSwipeRule.owner(edge) == .drawer)
    }

    @Test("every host that mounts first home hands it a drawer opener (sample flow, demo, live)")
    func everyHostWiresTheDrawer() throws {
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
        // the launcher's lone ON-13 still shows the inert button as Paper drew it; every app host has the drawer
        let hosts = ["Features/Launcher/Registry/FirstRunShell+Launcher.swift", "Features/Journal/LiveJournalRoot.swift"]
        for path in hosts {
            let file = try #require(files.first { $0.path == path })
            let code = ReleaseRouteTableTests.stripped(file.text)
            #expect(code.contains("JournalDrawerStack") || code.contains("LiveJournalMount("), "\(path) mounts first home in the drawer stack")
            let calls = code.components(separatedBy: "FirstHomePage(").dropFirst()
            #expect(!calls.isEmpty)
            for call in calls {
                #expect(call.prefix(600).contains("openDrawer:"), "\(path) gives first home its drawer opener")
            }
        }
        for path in ["Features/Flow/SampleFlowHost.swift", "Sandbox/Demo/DemoShell.swift"] {
            let file = try #require(files.first { $0.path == path })
            let code = ReleaseRouteTableTests.stripped(file.text)
            #expect(!code.contains("FirstHomePage("), "\(path) mounts first home through SampleFirstHomeTab, with its drawer")
        }
    }

    @Test("first home holds the bottom mini player back only until its own sheet has gone down into it (F274)")
    func firstHomeReport() {
        #expect(LiveJournalRoot.firstHomeReport(read: false, up: true, docked: false) == nil)
        #expect(LiveJournalRoot.firstHomeReport(read: true, up: true, docked: false) == true)
        #expect(LiveJournalRoot.firstHomeReport(read: true, up: true, docked: true) == false)
        #expect(LiveJournalRoot.firstHomeReport(read: true, up: false, docked: false) == false)
    }
}
