import SwiftUI

/// A compact way to keep all the words in the composer or the thread. The sheet only reads;
/// clearing the composer is the only action here that removes words.
struct RLongTextCard: View {
    enum Variant {
        case composer, message
    }

    let variant: Variant
    let text: String
    var kind = "long note"
    var delivery: RMessageBubble.Delivery = .sent
    var clear: () -> Void = {}
    var retry: () -> Void = {}

    @State private var opened = false
    @State private var columnWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast

    private var line: String {
        RLongText.label(words: RLongText.words(in: text), kind: kind)
    }

    var body: some View {
        Group {
            switch variant {
            case .composer:
                HStack(spacing: RDimension.space2) {
                    openButton
                    Button(action: clear) {
                        RSymbol(name: "xmark", tint: RColor.textLabel)
                            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
                    }
                    .rPress(small: true)
                    .accessibilityLabel("clear \(kind)")
                }
                .padding(.horizontal, RDimension.space2)
                .background(RColor.messageMine, in: RShape.rect(RDimension.radiusMessage))
            case .message:
                message
            }
        }
        .rSheet(isPresented: $opened, detent: .full) {
            RLongTextSheet(text: text, label: line) { opened = false }
        }
    }

    private var openButton: some View {
        Button { opened = true } label: {
            HStack(spacing: RDimension.space2) {
                RSymbol(name: "doc.text", tint: RColor.textLabel)
                    .accessibilityHidden(true)
                Text(line)
                    .rText(.label)
                    .foregroundStyle(RColor.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: RDimension.sizeTouchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .rPress()
        .accessibilityLabel(line)
        .accessibilityHint("opens the full text")
    }

    private var message: some View {
        VStack(alignment: .trailing, spacing: RDimension.space1) {
            openButton
                .padding(.vertical, RDimension.space3)
                .padding(.horizontal, RDimension.space4)
                .background(RColor.messageMine, in: RMessageBubble.shape)
                .overlay(RMessageBubble.shape.strokeBorder(
                    RColor.borderControl,
                    lineWidth: contrast == .increased ? RDimension.sizeBorderDefault : RDimension.space0
                ))
                .opacity(delivery == .sending ? RNumber.opacityPending : 1)
                .frame(maxWidth: RMessageBubble.maxWidth(column: columnWidth, accessibilitySize: dynamicTypeSize.isAccessibilitySize))
            if let status = RMessageBubble.Status(delivery) {
                RMessageStatusLine(status: status, retry: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background {
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
        }
        .sensoryFeedback(RHaptic.error, trigger: delivery == .notSent) { old, new in !old && new }
        .accessibilityElement(children: .contain)
    }
}

/// Presented through the page's RSheetHost so the same full text opens from either card.
struct RLongTextSheet: View {
    let text: String
    let label: String
    var close: () -> Void

    var body: some View {
        VStack(spacing: RDimension.space4) {
            Text(label)
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                Text(text)
                    .rText(.bodyReading)
                    .foregroundStyle(RColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(minHeight: RDimension.space0, maxHeight: .infinity)
            RPill(title: "close", style: .raised, action: close)
        }
        .padding(.bottom, RDimension.spaceScreenMargin)
    }
}
