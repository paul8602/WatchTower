import SwiftUI

struct GPUPageView: View {
    @Environment(\.palette) private var palette

    let snapshot: GPUSnapshot
    var compact: Bool = true

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            RingGaugeView(
                percent: snapshot.utilizationPercent,
                title: "GPU",
                colors: [palette.warning, palette.accent, palette.wiredMemory],
                size: compact ? 118 : 148
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            CardSection {
                KeyValueRow(title: "设备", value: snapshot.name ?? "--")
                KeyValueRow(title: "渲染占用", value: ByteFormat.percent(snapshot.rendererPercent))
                KeyValueRow(title: "Tiler 占用", value: ByteFormat.percent(snapshot.tilerPercent))
                KeyValueRow(title: "已用显存", value: ByteFormat.memory(snapshot.usedMemoryBytes))
                KeyValueRow(title: "已分配显存", value: ByteFormat.memory(snapshot.allocatedMemoryBytes))
            }
        }
    }
}
