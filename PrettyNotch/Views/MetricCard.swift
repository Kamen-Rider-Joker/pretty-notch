import SwiftUI

/// One compact live metric with a numeric readout and a 32-sample trend line.
struct MetricCard: View {
    let kind: MetricKind
    let value: Double?
    let detail: String
    let history: [Double]

    private var displayValue: String {
        guard let value else { return "—" }
        return String(format: "%.0f", min(max(value, 0), 100))
    }

    private var accessibilityValue: String {
        guard let value else { return "不可用" }
        return "百分之 \(Int(value.rounded()))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: kind.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(kind.accent)
                Text(kind.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 4)
                Text(detail)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 3)

            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(displayValue)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.primaryText)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.35), value: value)
                if value != nil {
                    Text("%")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            Spacer(minLength: 2)

            Sparkline(values: history, accent: kind.accent)
                .frame(height: 20)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 0.7)
        )
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(kind.accent)
                .frame(width: 3.5, height: 3.5)
                .padding(8)
                .opacity(0.9)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title) 使用率")
        .accessibilityValue(accessibilityValue)
    }
}
