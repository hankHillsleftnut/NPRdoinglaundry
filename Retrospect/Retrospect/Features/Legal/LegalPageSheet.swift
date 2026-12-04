//
//  LegalPageSheet.swift
//  Audit H2: the privacy policy and the terms open in the app, in Safari's own reader as a sheet, wherever they are
//  linked (the first run's privacy page, sign in, settings), so a link never drops the person out of the app.
//
import SafariServices
import SwiftUI

/// One legal page to show.
struct LegalPage: Identifiable, Equatable {
    let url: URL

    var id: String {
        url.absoluteString
    }
}

extension View {
    /// Shows `page` in the in-app browser sheet while it is set; closing the sheet clears it.
    func legalPageSheet(_ page: Binding<LegalPage?>) -> some View {
        sheet(item: page) { shown in
            PolicyBrowser(url: shown.url) { page.wrappedValue = nil }
                .ignoresSafeArea()
        }
    }
}

/// A legal page (the privacy policy, the terms) in Safari's own reader, as a sheet. Done (or a swipe down) closes it.
struct PolicyBrowser: UIViewControllerRepresentable {
    let url: URL
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .done
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_: SFSafariViewController, context _: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onDone: onDone)
    }

    @MainActor
    final class Coordinator: NSObject, @MainActor SFSafariViewControllerDelegate {
        let onDone: () -> Void

        init(onDone: @escaping () -> Void) {
            self.onDone = onDone
        }

        func safariViewControllerDidFinish(_: SFSafariViewController) {
            onDone()
        }
    }
}
