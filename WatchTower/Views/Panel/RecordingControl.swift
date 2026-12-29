import SwiftUI

struct RecordingControl: View {
    @EnvironmentObject private var metrics: MetricsStore
    @Environment(\.palette) private var palette
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            if let session = metrics.recording {
                let remaining = session.remaining(at: .now)
                let seconds = Int(remaining.rounded(.up))
                Image(systemName: "record.circle.fill").foregroundStyle(palette.warning)
                Text(String(format: "剩余 %02d:%02d", seconds / 60, seconds % 60))
                    .fontWeight(.medium)
                Text(Date().addingTimeInterval(remaining),
                     format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                    .foregroundStyle(palette.secondaryText)
                Text("结束").foregroundStyle(palette.secondaryText)
                Spacer(minLength: 0)
                Button("提前停止") { metrics.stopRecording() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Menu {
                    ForEach(RecordingLength.allCases, id: \.rawValue) { length in
                        Button("记录 \(length.rawValue) 分钟") { metrics.startRecording(length) }
                    }
                    Divider()
                    Text("同时记录 CPU 和内存，休眠计入时长")
                    Text("仅保留最近 1 小时，退出即清空")
                } label: {
                    Label("详细记录", systemImage: "record.circle")
                        .fontWeight(.medium)
                }
                .fixedSize()
                .menuStyle(.borderlessButton)
                .foregroundStyle(palette.accent)
                Spacer(minLength: 4)
                Text(compact ? "最近 1 小时 · 退出清空" : "CPU 和内存进程排行 · 仅保留最近 1 小时 · 退出清空")
                    .font(.caption).foregroundStyle(palette.secondaryText)
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
        .help("休眠计入时长，关窗后继续记录。点选 CPU 或内存曲线回看最近 1 小时的进程，退出即清空。")
    }
}
