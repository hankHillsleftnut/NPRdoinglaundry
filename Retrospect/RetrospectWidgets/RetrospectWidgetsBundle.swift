//
//  RetrospectWidgetsBundle.swift
//  RetrospectWidgets: the record Control and the two Live Activities in the slip look (L-live).
//

import SwiftUI
import WidgetKit

@main
struct RetrospectWidgetsBundle: WidgetBundle {
    init() {
        SlipFonts.register()
    }

    var body: some Widget {
        RetrospectWidgetsControl()
        CaptureLiveActivity()
        SessionLiveActivity()
    }
}
