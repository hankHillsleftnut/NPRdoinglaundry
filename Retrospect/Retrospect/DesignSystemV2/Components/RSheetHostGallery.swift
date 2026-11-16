//
//  RSheetHostGallery.swift
//  Lab page "sheet": the sheet host's detents on sample content (moved out of RSheetHost.swift, which holds
//  the host itself).
//
import SwiftUI

#if DEBUG
/// Lab page "sheet": a page with a long sheet (scrolls; controls stay on screen) and a short one
/// at the medium detent. `-DesignLabAutoplay` opens, closes and reopens the medium sheet.
struct RSheetHostGallery: View {
    @State private var long = false
    @State private var short = false

    var body: some View {
        RSheetHost {
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space6) {
                    Text("a page behind").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                    Text("open a sheet: the page recedes and dims in step with it; drag the sheet, flick it, or tap the scrim.")
                        .rText(.bodyReading)
                        .foregroundStyle(RColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: RDimension.space2) {
                        RPill(title: "long, full", style: .raised) { long = true }
                            .accessibilityIdentifier("sheet.openLong")
                        RPill(title: "short, medium", style: .raised) { short = true }
                            .accessibilityIdentifier("sheet.openShort")
                    }
                    ForEach(0 ..< 12, id: \.self) { index in
                        RShape.rect(RDimension.radiusCard)
                            .fill(RColor.surfaceWash)
                            .frame(height: RDimension.sizeRowDefault)
                            .accessibilityLabel("row \(index + 1)")
                    }
                }
                .padding(RDimension.spaceScreenMargin)
            }
            .background(RColor.backgroundCanvas)
            .rSheet(isPresented: $long, detent: .full) { longSheet }
            .rSheet(isPresented: $short, detent: .medium) { shortSheet }
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-DesignLabAutoplay") else { return }
            for _ in 0 ..< 2 {
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                short = true
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                short = false
            }
        }
    }

    /// A flexible middle that scrolls, and a control row that never leaves the screen.
    private var longSheet: some View {
        VStack(spacing: RDimension.space4) {
            Text("why this is here").rText(.displayTitle).foregroundStyle(RColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space3) {
                    ForEach(0 ..< 20, id: \.self) { index in
                        Text("line \(index + 1) of what it rests on")
                            .rText(.body)
                            .foregroundStyle(RColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollClipDisabled()
            .frame(minHeight: RDimension.space0, maxHeight: .infinity)
            RPill(title: "done", style: .raised) { long = false }
                .accessibilityIdentifier("sheet.done")
        }
        .padding(.bottom, RDimension.spaceScreenMargin)
    }

    private var shortSheet: some View {
        VStack(spacing: RDimension.space4) {
            Text("sign out?").rText(.displayTitle).foregroundStyle(RColor.textPrimary)
            Text("your entries and episodes stay on the server.")
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: RDimension.space0)
            RPill(title: "cancel", style: .raised) { short = false }
                .accessibilityIdentifier("sheet.cancel")
        }
        .padding(.bottom, RDimension.spaceScreenMargin)
    }
}

#Preview("sheet host") { RSheetHostGallery() }
#endif
