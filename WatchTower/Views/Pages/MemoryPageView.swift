import SwiftUI

struct MemoryPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: MemorySnapshot
    var compact: Bool = true
    var processLimit: Int = 5

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            HStack(spacing: compact ? 28 : 48) {
                RingGaugeView(
                    percent: snapshot.pressurePercent,
                    title: compact ? "PRESSURE" : "压力",
                    colors: [palette.accent, palette.accent.opacity(0.75)],
                    size: compact ? 118 : 148
                )
                RingGaugeView(
                    percent: snapshot.usedPercent,
                    title: "内存",
                    colors: [palette.compressedMemory, palette.wiredMemory, palette.accent],
                    size: compact ? 118 : 148
                )
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            CardSection {
                LegendRow(color: palette.appMemory, title: "App 内存", value: ByteFormat.memory(snapshot.appBytes))
                LegendRow(color: palette.wiredMemory, title: "联动内存", value: ByteFormat.memory(snapshot.wiredBytes))
                LegendRow(color: palette.compressedMemory, title: "已压缩", value: ByteFormat.memory(snapshot.compressedBytes))
                LegendRow(color: palette.availableMemory, title: "可用", value: ByteFormat.memory(snapshot.availableBytes))
            }

            CardSection {
                Text("进程")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                ForEach(Array(snapshot.topProcesses.prefix(processLimit))) { process in
                    ProcessRowView(process: process)
                }
                if snapshot.topProcesses.isEmpty {
                    Text("暂无进程数据")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            CardSection {
                KeyValueRow(title: "写入分页", value: ByteFormat.compactRate(snapshot.pageOutBytesPerSecond))
                KeyValueRow(title: "读取分页", value: ByteFormat.compactRate(snapshot.pageInBytesPerSecond))
            }

            CardSection {
                HStack(alignment: .firstTextBaseline) {
                    Text("已使用的交换")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Spacer()
                    Text(swapCaption)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.primaryText)
                }
                UsageBarView(progress: swapProgress)
            }
        }
    }

    private var swapProgress: Double {
        guard let used = snapshot.swapUsedBytes, let total = snapshot.swapTotalBytes, total > 0 else { return 0 }
        return Double(used) / Double(total)
    }

    private var swapCaption: String {
        guard let used = snapshot.swapUsedBytes, let total = snapshot.swapTotalBytes else { return "--" }
        if total == 0 {
            return "未使用交换"
        }
        return "第 \(ByteFormat.gigabytes(used))，共 \(ByteFormat.gigabytes(total))"
    }
}
