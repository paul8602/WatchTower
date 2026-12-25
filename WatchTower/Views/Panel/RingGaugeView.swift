import SwiftUI

struct RingGaugeView: View {
    @Environment(\.palette) private var palette

    let percent: Double?
    let title: String
    let colors: [Color]
    var lineWidth: CGFloat = 10
    var placeholder = "不可用"
    var size: CGFloat = 118

    var body: some View {
        let progress = min(max((percent ?? 0) / 100, 0), 1)
        ZStack {
            Circle()
                .stroke(palette.ringTrack, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(colors: colors + [colors.first ?? palette.accent], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(percent == nil ? placeholder : ByteFormat.percent(percent))
                    .font(.system(size: size * 0.24, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.primaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: size - 2 * lineWidth - 4)
                Text(title)
                    .font(.system(size: max(10, size * 0.09), weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .tracking(0.6)
            }
        }
        .frame(width: size, height: size)
    }
}
