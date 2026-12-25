import SwiftUI

struct NetworkPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: NetworkSnapshot
    var compact: Bool = true

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            HStack(spacing: 12) {
                rateCard(title: "下载", value: ByteFormat.rate(snapshot.downloadBytesPerSecond, state: snapshot.state), color: palette.accent)
                rateCard(title: "上传", value: ByteFormat.rate(snapshot.uploadBytesPerSecond, state: snapshot.state), color: palette.wiredMemory)
            }

            CardSection {
                KeyValueRow(title: "累计下载", value: ByteFormat.memory(snapshot.downloadTotal))
                KeyValueRow(title: "累计上传", value: ByteFormat.memory(snapshot.uploadTotal))
            }

            CardSection {
                Text("活动接口")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                if snapshot.interfaces.isEmpty {
                    Text("暂无网络接口数据")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(snapshot.interfaces.prefix(compact ? 5 : 12)) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                Text("↓ \(ByteFormat.rate(item.downloadBytesPerSecond))")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(palette.secondaryText)
                                Text("↑ \(ByteFormat.rate(item.uploadBytesPerSecond))")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(palette.secondaryText)
                            }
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
