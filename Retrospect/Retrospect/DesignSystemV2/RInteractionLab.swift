//
//  RInteractionLab.swift
//  The lab page "patterns" (`-DesignLab -DesignLabPage patterns`): each interaction pattern live, to feel
//  on a phone (design-system/principles/interaction-patterns.md). The founder signs patterns off here, so
//  a PR that uses one only needs a film strip. Page Slide (push, swipe back, and a held page), Sheet Rise
//  (medium and full, pull past the top), Drawer Slide (flick it, pull past either end) and Press (the three
//  kinds). Nothing here is shipped: it is the real components on invented content.
//
import SwiftUI

#if DEBUG
struct RInteractionLab: View {
    private enum Pattern: String, CaseIterable, Identifiable {
        case page, sheet, drawer, press
        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .page: "page slide"
            case .sheet: "sheet rise"
            case .drawer: "drawer slide"
            case .press: "press"
            }
        }
    }

    @State private var pattern: Pattern = {
        let asked = UserDefaults.standard.string(forKey: "DesignLabPattern")
        return Pattern(rawValue: asked ?? "") ?? .page
    }()

    var body: some View {
        VStack(spacing: RDimension.space0) {
            Picker("pattern", selection: $pattern) {
                ForEach(Pattern.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(RDimension.spaceScreenMargin)
            .accessibilityIdentifier("patterns.pick")
            switch pattern {
            case .page: PageSlideDemo()
            case .sheet: SheetRiseDemo()
            case .drawer: DrawerSlideDemo()
            case .press: PressDemo()
            }
        }
        .background(RColor.backgroundCanvas)
    }
}

// MARK: - Page Slide

private struct PageSlideDemo: View {
    @State private var path: [Int] = []

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: RDimension.space4) {
                Text("page slide").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                Text("push a page, then pull it off from the left edge. let go halfway to feel it follow your finger "
                    + "and keep its speed. the third page holds the swipe: nothing happens at the edge there.")
                    .rText(.bodyReading).foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                RPill(title: "push a page", style: .raised) { path.append(1) }
                    .accessibilityIdentifier("patterns.push")
                Spacer(minLength: RDimension.space0)
            }
            .padding(RDimension.spaceScreenMargin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rPushedPage()
            .navigationDestination(for: Int.self) { depth in
                VStack(alignment: .leading, spacing: RDimension.space4) {
                    Text(depth == 3 ? "held page" : "page \(depth)").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                    Text(depth == 3 ? "the edge swipe is held here, as on an entry with unsaved words." : "swipe back from the left edge.")
                        .rText(.bodyReading).foregroundStyle(RColor.textSecondary)
                    HStack(spacing: RDimension.space2) {
                        RPill(title: "deeper", style: .raised) { path.append(depth + 1) }
                        RPill(title: "back", style: .neutral) { _ = path.popLast() }
                    }
                    Spacer(minLength: RDimension.space0)
                }
                .padding(RDimension.spaceScreenMargin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RColor.backgroundRaised.ignoresSafeArea())
                .rPushedPage(canSwipeBack: depth != 3)
            }
        }
    }
}

// MARK: - Sheet Rise

private struct SheetRiseDemo: View {
    @State private var medium = false
    @State private var full = false

    var body: some View {
        RSheetHost {
            VStack(alignment: .leading, spacing: RDimension.space4) {
                Text("sheet rise").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                Text("open a sheet. drag it down slowly and let go short of the line: it settles. flick it down: it leaves faster. "
                    + "pull it up past the top: it stiffens the further you go. the menu's dim reaches the sheet's edges.")
                    .rText(.bodyReading).foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: RDimension.space2) {
                    RPill(title: "medium", style: .raised) { medium = true }.accessibilityIdentifier("patterns.medium")
                    RPill(title: "full", style: .raised) { full = true }.accessibilityIdentifier("patterns.full")
                }
                Spacer(minLength: RDimension.space0)
            }
            .padding(RDimension.spaceScreenMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RColor.backgroundCanvas)
            .rSheet(isPresented: $medium, detent: .medium) { SheetBody(close: { medium = false }) }
            .rSheet(isPresented: $full, detent: .full) { SheetBody(close: { full = false }) }
        }
    }

    private struct SheetBody: View {
        let close: () -> Void
        @State private var menu = false

        var body: some View {
            VStack(spacing: RDimension.space4) {
                Text("a sheet").rText(.displayTitle).foregroundStyle(RColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    VStack(alignment: .leading, spacing: RDimension.space3) {
                        ForEach(0 ..< 12, id: \.self) { line in
                            Text("line \(line + 1)").rText(.body).foregroundStyle(RColor.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(minHeight: RDimension.space0, maxHeight: .infinity)
                HStack(spacing: RDimension.space2) {
                    RPill(title: "menu", style: .neutral) { menu = true }
                        .rMenuSource(isPresented: $menu, rows: [RMenuRow(id: "one", title: "one") {}, RMenuRow(id: "two", title: "two") {}])
                    RPill(title: "done", style: .raised, action: close)
                }
            }
            .padding(.bottom, RDimension.spaceScreenMargin)
        }
    }
}

// MARK: - Drawer Slide

private struct DrawerSlideDemo: View {
    @State private var isOpen = false

    var body: some View {
        DrawerHost(isOpen: $isOpen) { _ in
            VStack(alignment: .leading, spacing: RDimension.space3) {
                Text("the index").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                ForEach(0 ..< 6, id: \.self) { row in
                    Text("entry \(row + 1)").rText(.body).foregroundStyle(RColor.textSecondary)
                }
            }
            .padding(RDimension.spaceScreenMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } journal: {
            VStack(alignment: .leading, spacing: RDimension.space4) {
                Text("drawer slide").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                Text("swipe from the left edge, or tap the pill. flick it open and it arrives faster than a nudge; "
                    + "pull past fully open and it gives, then eases back. pull the open card back to close it.")
                    .rText(.bodyReading).foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                RPill(title: "open the drawer", style: .raised) { isOpen = true }
                    .accessibilityIdentifier("patterns.drawer")
                Spacer(minLength: RDimension.space0)
            }
            .padding(RDimension.spaceScreenMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RColor.backgroundCanvas)
        }
    }
}

// MARK: - Press

private struct PressDemo: View {
    @State private var taps = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                Text("press").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                Text("cards and buttons scale, words dim, rows wash. hold each one down and let go. taps: \(taps)")
                    .rText(.bodyReading).foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { taps += 1 } label: {
                    Text("a card · scale 0.98").rText(.body).foregroundStyle(RColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: RDimension.sizeRowDefault + RDimension.sizeRowDefault)
                        .rRaised()
                }
                .rPress()
                Button { taps += 1 } label: {
                    Text("a small control · scale 0.94").rText(.body).foregroundStyle(RColor.textPrimary)
                        .padding(RDimension.space4).rRaised()
                }
                .rPress(small: true)
                Button { taps += 1 } label: {
                    Text("a link, a tab, words · dim").rText(.body).foregroundStyle(RColor.textLink)
                        .frame(minHeight: RDimension.sizeTouchTarget)
                }
                .rPress(kind: .dim)
                Button { taps += 1 } label: {
                    Text("a row · wash").rText(.body).foregroundStyle(RColor.textPrimary)
                        .padding(.vertical, RDimension.space4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .rPress(kind: .wash())
            }
            .padding(RDimension.spaceScreenMargin)
        }
    }
}

#Preview("interaction patterns") { RInteractionLab() }
#endif
