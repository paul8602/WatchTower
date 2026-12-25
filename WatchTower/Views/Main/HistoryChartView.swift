import Charts
import SwiftUI

struct HistoryChartView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    let title: String
    let points: [HistoryPoint]
    var tint: Color? = nil
    var valueLabel: (Double) -> String = { ByteFormat.percent($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Text(points.last.map { valueLabel($0.value) } ?? "--")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(palette.primaryText)
            }

            Chart(points) { point in
                AreaMark(
                    x: .value("时间", point.date),
                    y: .value("数值", point.value)
                )
                .foregroundStyle((tint ?? palette.accent).opacity(0.18))
                LineMark(
                    x: .value("时间", point.date),
                    y: .value("数值", point.value)
                )
                .foregroundStyle(tint ?? palette.accent)
                .interpolationMethod(.catmullRom)
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(valueLabel(number))
                        }
                    }
                }
            }
            .frame(height: 120)
        }
        .padding(12)
        .background(palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
