import SwiftUI

struct DiskPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: DiskSnapshot
    var compact: Bool = true

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            HStack(spacing: 12) {
                rateCard(title: "读取", value: ByteFormat.rate(snapshot.readBytesPerSecond, state: snapshot.state), color: palette.accent)
                rateCard(title: "写入", value: ByteFormat.rate(snapshot.writeBytesPerSecond, state: snapshot.state), color: palette.warning)
            }

            CardSection {
                Text("卷")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                if snapshot.volumes.isEmpty {
                    Text("暂无磁盘数据")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(snapshot.volumes.prefix(compact ? 4 : 10)) { volume in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(volume.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                Text("\(ByteFormat.memory(volume.usedBytes)) / \(ByteFormat.memory(volume.totalBytes))")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(palette.secondaryText)
                            }
                            UsageBarView(progress: volume.usedRatio, tint: volume.usedRatio > 0.9 ? palette.warning : palette.accent)
                        }
                    }
                }
            }
        }
    }

    private func rateCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            Text(value)
                .font(.system(size: compact ? 18 : 24, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
