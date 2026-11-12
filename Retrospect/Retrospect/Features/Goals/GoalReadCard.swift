import SwiftUI

struct GoalReadCard: View {
    let line: Flows.GoalsRead.Line

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            if let label = GoalReadWords.label(for: line.key) {
                Text(label)
                    .rText(.label)
                    .foregroundStyle(RColor.textLabel)
            }
            if line.isGuess {
                Text(GoalReadWords.guess)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
            }
            Text(line.text)
                .rText(.bodyReading)
                .foregroundStyle(RColor.textPrimary)
            ForEach(line.evidence.indices, id: \.self) { index in
                let evidence = line.evidence[index]
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    Text(GoalReadWords.evidenceMeta(kind: evidence.kind, at: evidence.at))
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textLabel)
                    Text(evidence.text)
                        .rText(.textMd)
                        .foregroundStyle(RColor.textSecondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(RDimension.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rRaised()
    }
}
