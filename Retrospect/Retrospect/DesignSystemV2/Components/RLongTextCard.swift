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

    /// F565: the composer's pill, concentric in the 56 box (8 in on three sides).
    static let composerPill = RDimension.space10
    static let composerInset = RDimension.space2
    /// Its corner: the box's, less the gap between them (concentric), so it is a squircle like the box.
    static let composerPillRadius = RDimension.radiusComposer - composerInset
    /// The box (RVoiceComposer) pads its words this far from its leading edge; the pill steps back out to `composerInset`.
    /// Read from the composer, so a change to its inset moves the pill with it.
    static let composerBoxPadding = RVoiceComposer.leadingInset
    /// The rows inside keep a 44 touch; the pill is drawn this much shorter above and below (negative: 40 at rest).
    static let composerTrim = (composerPill - RDimension.sizeTouchTarget) / 2

    /// How wide the label may grow: the composer's pill hugs its words (nil), a sent note's bubble fills its width.
    static func labelMaxWidth(_ variant: Variant) -> CGFloat? {
        variant == .composer ? nil : .infinity
    }

    /// The count is quieter in the composer's pill (text.label on message.mine, 4.57:1), and full strength when
    /// the person asks for more contrast.
    private var countColor: Color {
        Self.countIsQuiet(variant: variant, increasedContrast: contrast == .increased) ? RColor.textLabel : RColor.textPrimary
    }

    static func countIsQuiet(variant: Variant, increasedContrast: Bool) -> Bool {
        variant == .composer && !increasedContrast
    }

    private var words: Int {
        RLongText.words(in: text)
    }

    private var line: String {
        RLongText.label(words: words, kind: kind)
    }

    var body: some View {
        Group {
            switch variant {
            case .composer:
                // F565 (founder's pick P2, 3 Dec): a pill only as wide as its words, hard left in the box and
                // concentric with it (the box's 28 radius, 8 in: a 40 pill); the x belongs to the pill, so the
                // box is empty between it and send
                HStack(spacing: RDimension.space0) {
                    openButton
                    Button(action: clear) {
                        RSymbol(name: "xmark", tint: RColor.textLabel)
                            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .rPress(small: true)
                    .accessibilityLabel("clear \(kind)")
                }
                .padding(.leading, RDimension.space4)
                // both rows keep their 44 touch; the pill is 40 at rest and grows with the words at larger text
                // sizes (a fixed height would let them spill out of it)
                .padding(.vertical, Self.composerTrim)
                // founder 9 Dec: concentric with the squircle box, radius.composer less the 8 between them
                .background(RColor.messageMine, in: RShape.rect(Self.composerPillRadius))
                // the box pads its words 20 from its edge; the pill sits 8 in, as far as it is from top and bottom
                .padding(.leading, Self.composerInset - Self.composerBoxPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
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
                // the kind reads first; the count is quieter after it (F565)
                (Text(kind).foregroundStyle(RColor.textPrimary)
                    + Text(RLongText.count(words: words)).foregroundStyle(countColor))
                    .rText(.label)
                    // at accessibility sizes the count may take a second line rather than be cut off
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            // the composer's pill hugs its words (F565); a sent note's bubble fills its width as before
            .frame(maxWidth: Self.labelMaxWidth(variant), minHeight: RDimension.sizeTouchTarget, alignment: .leading)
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
