import SwiftUI

struct CPUPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: CPUSnapshot
    var compact: Bool = true
    var processLimit: Int = 5

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            RingGaugeView(
                percent: snapshot.totalPercent,
                title: "CPU",
                colors: [palette.success, palette.accent],
                size: compact ? 118 : 148
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            CardSection {
                if snapshot.corePercents.isEmpty {
                    Text("正在采集核心占用")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(Array(snapshot.corePercents.enumerated()), id: \.offset) { index, value in
                        HStack(spacing: 8) {
                            Text("核心 \(index + 1)")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 52, alignment: .leading)
                            UsageBarView(progress: value / 100, tint: palette.success)
                            Text(ByteFormat.percent(value))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 40, alignment: .trailing)
                                .monospacedDigit()
                        }
                    }
                }
            }

            CardSection {
                KeyValueRow(title: "负载 1 分钟", value: loadText(snapshot.loadAverage?.0))
                KeyValueRow(title: "负载 5 分钟", value: loadText(snapshot.loadAverage?.1))
                KeyValueRow(title: "负载 15 分钟", value: loadText(snapshot.loadAverage?.2))
                KeyValueRow(title: "温度", value: temperatureText)
                KeyValueRow(title: "热压力", value: snapshot.thermalState.title)
            }

            CardSection {
                Text("进程")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                ForEach(Array(snapshot.topProcesses.prefix(processLimit))) { process in
                    ProcessRowView(process: process, showsCPU: true)
                }
            }
        }
    }

    private var temperatureText: String {
        if let value = snapshot.temperatureCelsius {
            return String(format: "%.1f °C", value)
        }
        return snapshot.thermalState.title
    }

    private func loadText(_ value: Double?) -> String {
        guard let value else { return "--" }
        return String(format: "%.2f", value)
    }
}
