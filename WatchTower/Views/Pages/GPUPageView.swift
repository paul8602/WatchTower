import SwiftUI

struct GPUPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: GPUSnapshot
    var compact: Bool = true

    private var placeholder: String { snapshot.collecting ? "采集中" : "不可用" }

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            RingGaugeView(
                percent: snapshot.utilizationPercent,
                title: "GPU",
                colors: [palette.warning, palette.accent, palette.wiredMemory],
                placeholder: placeholder,
                size: compact ? 118 : 148
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            CardSection {
                KeyValueRow(title: "设备", value: snapshot.name ?? placeholder)
                KeyValueRow(title: "渲染占用", value: snapshot.rendererPercent.map { ByteFormat.percent($0) } ?? placeholder)
                KeyValueRow(title: "Tiler 占用", value: snapshot.tilerPercent.map { ByteFormat.percent($0) } ?? placeholder)
                KeyValueRow(title: "已用显存", value: snapshot.usedMemoryBytes.map { ByteFormat.memory($0) } ?? placeholder)
                KeyValueRow(title: "已分配显存", value: snapshot.allocatedMemoryBytes.map { ByteFormat.memory($0) } ?? placeholder)
            }
        }
    }
}
