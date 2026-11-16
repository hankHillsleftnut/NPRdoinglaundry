//
//  REdgeLab.swift
//  F276 item 12: the Edge Lab. The real shell on sample data (the journal mounted with its drawer, or podcasts),
//  light or dark, with live sliders for a page's top and bottom edges, each on its own: reach, colour at the very
//  edge, ramp, ramp curve, blur and saturation. "export" prints the values as Swift tokens (console line
//  `EDGELAB`, and the pasteboard), the way Glow Lab's Export Swift does, so he can send back what he picks.
//  Open it with `-DesignLab -DesignLabPage edges` (also `-EdgeLabPage podcasts`, `-EdgeLabDark 1`, and
//  `-EdgeLabPreset f241|tokens` to open on the 14 Nov values or today's tokens instead of the saved ones).
//  The panel sits mid screen and folds away, so both edges stay in sight. Values persist on the device.
//
#if DEBUG
import SwiftUI
import UIKit

struct REdgeLab: View {
    enum Page: String, CaseIterable {
        case journal, podcasts
    }

    static let storeKey = "EdgeLabTuning"

    @State private var tuning: REdgeTuning = Self.saved()
    @State private var page: Page = .init(rawValue: UserDefaults.standard.string(forKey: "EdgeLabPage") ?? "") ?? .journal
    @State private var dark = UserDefaults.standard.bool(forKey: "EdgeLabDark")
    @State private var edge: VerticalEdge = .bottom
    /// `-EdgeLabCollapsed 1` opens with the panel folded (stills).
    @State private var open = !UserDefaults.standard.bool(forKey: "EdgeLabCollapsed")
    @State private var exported = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            preview
                .id(page)
                .environment(\.rEdgeTuning, tuning)
            controls
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onChange(of: tuning) { _, now in Self.save(now) }
    }

    @ViewBuilder
    private var preview: some View {
        switch page {
        case .journal: ShellLaunch(scenario: .batchB)
        case .podcasts: ShellLaunch(scenario: .blend)
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(alignment: .trailing, spacing: RDimension.space2) {
            Spacer(minLength: RDimension.space0)
            Button(open ? "hide" : "edges") { open.toggle() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("edgelab.toggle")
            if open {
                panel
            }
            Spacer(minLength: RDimension.space0)
        }
        .padding(.horizontal, RDimension.space3)
        // mid screen: the top and bottom edges stay in sight
        .frame(maxHeight: .infinity)
        .padding(.vertical, 150) // literal-ok: lab chrome, kept clear of both edges
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space2) {
                Picker("page", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("mode", selection: $dark) {
                    Text("light").tag(false)
                    Text("dark").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("edge", selection: $edge) {
                    Text("top").tag(VerticalEdge.top)
                    Text("bottom").tag(VerticalEdge.bottom)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("edgelab.edge")
                slider("reach", \.reach, 0 ... 160, step: 1, unit: "pt")
                slider("ramp", \.ramp, 8 ... 240, step: 1, unit: "pt")
                slider("colour at the edge", \.opacity, 0.5 ... 1, step: 0.005)
                slider("ramp curve", \.curve, 0.3 ... 3, step: 0.05)
                slider("blur", \.blur, 0 ... 40, step: 0.5, unit: "pt")
                slider("saturation", \.saturation, 0 ... 2, step: 0.05)
                HStack {
                    Button("tokens") { tuning = .tokens }
                    Spacer()
                    Button(exported ? "copied" : "export") { export() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("edgelab.export")
                }
            }
            .padding(RDimension.space3)
        }
        .frame(width: 300, height: 360) // literal-ok: lab chrome
        .background(.regularMaterial, in: RShape.rect(RDimension.radiusCard))
    }

    private func slider(
        _ title: String, _ key: WritableKeyPath<REdgeTuning.Edge, Double>, _ range: ClosedRange<Double>,
        step: Double, unit: String = ""
    ) -> some View {
        let path: WritableKeyPath<REdgeTuning, REdgeTuning.Edge> = edge == .top ? \.top : \.bottom
        let binding = Binding<Double>(
            get: { tuning[keyPath: path][keyPath: key] },
            set: { tuning[keyPath: path][keyPath: key] = $0 }
        )
        return VStack(alignment: .leading, spacing: RDimension.space0) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: step < 1 ? "%.3f" : "%.0f", binding.wrappedValue) + unit).monospacedDigit()
            }
            .font(.caption)
            Slider(value: binding, in: range, step: step)
                .accessibilityLabel(title)
        }
    }

    // MARK: - Export

    private func export() {
        let text = Self.swift(tuning)
        UIPasteboard.general.string = text
        print("EDGELAB\n\(text)")
        exported = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            exported = false
        }
    }

    /// The values as Swift tokens (Tokens.swift names; their tokens.json keys alongside), then the lab literal.
    static func swift(_ tuning: REdgeTuning) -> String {
        func number(_ value: Double) -> String { String(format: "%.3f", value) }
        func points(_ value: Double) -> String { String(format: "%.1f", value) }
        let top = tuning.top, bottom = tuning.bottom
        var lines = [
            "// Edge Lab export (F276). Paste back to the agent.",
            "public static let blurEdgeClearTop: CGFloat = \(points(top.reach))  // blur.edge.clearTop (top reach)",
            "public static let blurEdgeClearBottom: CGFloat = \(points(bottom.reach))  // blur.edge.clearBottom (bottom reach)",
            "public static let blurEdgePeak: Double = \(number(top.opacity))  // blur.edge.peak (top, colour at the edge)",
            "public static let blurEdgePeakBottom: Double = \(number(bottom.opacity))  // blur.edge.peakBottom",
        ]
        if top.ramp == bottom.ramp {
            lines.append("public static let blurEdgeRamp: CGFloat = \(points(top.ramp))  // blur.edge.ramp")
        } else {
            lines.append("public static let blurEdgeRampTop: CGFloat = \(points(top.ramp))  // new: blur.edge.rampTop")
            lines.append("public static let blurEdgeRampBottom: CGFloat = \(points(bottom.ramp))  // new: blur.edge.rampBottom")
        }
        if top.blur == bottom.blur {
            lines.append("public static let blurTabMax: CGFloat = \(points(top.blur))  // blur.tab.max (both edges)")
        } else {
            lines.append("public static let blurEdgeMaxTop: CGFloat = \(points(top.blur))  // new: blur.edge.maxTop")
            lines.append("public static let blurEdgeMaxBottom: CGFloat = \(points(bottom.blur))  // new: blur.edge.maxBottom")
        }
        lines.append("// ramp curve (1 = gradient.fadeToCanvas): top \(number(top.curve)), bottom \(number(bottom.curve))")
        lines.append("// saturation (1 keeps colour, F241): top \(number(top.saturation)), bottom \(number(bottom.saturation))")
        lines.append("let edgeLab = REdgeTuning(")
        lines.append("    top: \(literal(top)),")
        lines.append("    bottom: \(literal(bottom))")
        lines.append(")")
        return lines.joined(separator: "\n")
    }

    private static func literal(_ edge: REdgeTuning.Edge) -> String {
        let parts = [
            "reach: " + String(format: "%.1f", edge.reach), "ramp: " + String(format: "%.1f", edge.ramp),
            "opacity: " + String(format: "%.3f", edge.opacity), "curve: " + String(format: "%.3f", edge.curve),
            "blur: " + String(format: "%.1f", edge.blur), "saturation: " + String(format: "%.3f", edge.saturation),
        ]
        return ".init(" + parts.joined(separator: ", ") + ")"
    }

    // MARK: - Store

    /// The F241 values of 14 Nov, before F276 (`-EdgeLabPreset f241`), for side-by-side stills.
    static let f241 = REdgeTuning(
        top: .init(reach: 12, ramp: 64, opacity: 0.95, curve: 1, blur: 14, saturation: 1),
        bottom: .init(reach: 24, ramp: 64, opacity: 0.97, curve: 1, blur: 14, saturation: 1)
    )

    static func saved() -> REdgeTuning {
        switch UserDefaults.standard.string(forKey: "EdgeLabPreset") {
        case "f241": return f241
        case "tokens": return .tokens
        default: break
        }
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let tuning = try? JSONDecoder().decode(REdgeTuning.self, from: data) else { return .tokens }
        return tuning
    }

    static func save(_ tuning: REdgeTuning) {
        if let data = try? JSONEncoder().encode(tuning) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }
}
#endif
