import SwiftUI
import UserNotifications

struct AlertSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.palette) private var palette
    @Binding var draft: RuleDraft

    var body: some View {
        Form {
            Section {
                number("全机 CPU 阈值", text: $draft.cpu, unit: "%")
                number("记录所需时长", text: $draft.record, unit: "秒")
                number("提醒所需时长", text: $draft.notify, unit: "秒")
            } header: {
                Label("CPU 占用", systemImage: "cpu")
            } footer: {
                Text("阈值为 1% 至 100%，时长为 1 至 3600 秒。两项均从首次达标起算。")
            }

            Section {
                Picker("记录和提醒条件", selection: $draft.pressure) {
                    ForEach(AlertRules.Pressure.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Label("内存压力", systemImage: "memorychip")
            } footer: {
                Text("按 macOS 报告的压力等级判断。等级未知时不会触发。")
            }

            Section {
                if let error = draft.error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(palette.warning)
                }
                HStack {
                    Button("恢复默认规则") { draft = RuleDraft(AlertRules()) }
                    Spacer()
                    Text(draft.validated == settings.rules ? "已保存" : "尚未保存")
                        .font(.caption).foregroundStyle(palette.secondaryText)
                    Button("保存规则") {
                        if let rules = draft.validated { settings.saveRules(rules) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.validated == nil || draft.validated == settings.rules)
                }
            }

            Section {
                Toggle("异常通知", isOn: Binding(
                    get: { settings.notificationsEnabled },
                    set: { value in Task { await settings.setNotifications(value) } }
                ))
                .disabled(settings.requestingPermission)
                if let error = settings.notificationError {
                    Text(error).foregroundStyle(palette.warning)
                } else if settings.requestingPermission {
                    Text("正在确认通知权限…")
                } else if settings.notificationsEnabled && settings.authorization != .authorized {
                    HStack {
                        Text("系统通知已关闭").foregroundStyle(palette.warning)
                        Spacer()
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            Link("打开系统通知设置", destination: url)
                        }
                    }
                }
            } header: {
                Label("系统提醒", systemImage: "bell")
            } footer: {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(settings.notificationsEnabled
                         ? "仅提醒新异常，每次最多一条。通知不含应用名称。"
                         : "当前仅在应用内静默记录。开启后才会申请系统通知权限。")
                    Text("异常和同期应用排行仅保留最近 1 小时，退出后清空。")
                }
            }
        }
        .formStyle(.grouped)
        .task { await settings.refreshNotificationStatus() }
    }

    private func number(_ title: String, text: Binding<String>, unit: String) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .labelsHidden().multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder).frame(width: 74).monospacedDigit()
            Text(unit).frame(width: 18).foregroundStyle(palette.secondaryText)
        }
    }
}
