import SwiftUI

/// One compact live metric with a numeric readout and either a 32-sample trend
/// line or a fill ring, depending on the user's preference.
struct MetricCard: View {
    let kind: MetricKind
    let value: Double?
    let detail: String
    let history: [Double]
    var chartStyle: MetricChartStyle = .line

    private var displayValue: String {
        guard let value else { return "—" }
        return String(format: "%.0f", min(max(value, 0), 100))
    }

    private var accessibilityValue: String {
        guard let value else { return "不可用" }
        return "百分之 \(Int(value.rounded()))"
    }

    @ViewBuilder
    private var number: some View {
        #if DEBUG
        if DebugSupport.wantsSegmentDigits {
            SegmentDigits(text: displayValue, height: 27, color: Theme.primaryText)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
        } else {
            plainNumber
        }
        #else
        plainNumber
        #endif
    }

    private var plainNumber: some View {
        Text(displayValue)
            .font(.system(size: 26, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Theme.primaryText)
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

            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    number
                    if value != nil {
                        Text("%")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                Spacer(minLength: 2)

                if chartStyle == .ring {
                    RingGauge(value: value, accent: kind.accent, lineWidth: 6)
                        .frame(width: 52, height: 52)
                }
            }

            if chartStyle == .line {
                Spacer(minLength: 2)

                Sparkline(values: history, accent: kind.accent)
                    .frame(height: 20)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(cornerRadius: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title) 使用率")
        .accessibilityValue(accessibilityValue)
    }
}
