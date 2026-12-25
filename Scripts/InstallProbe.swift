import AppKit
import ServiceManagement

// Only launch the isolated, re-identified copy. Never activate or quit a user's existing installation.
@main @MainActor
enum InstallProbe {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func waitFor(_ message: String, _ condition: () -> Bool) throws {
        for _ in 0..<100 {
            if condition() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        throw Failure(message)
    }

    static func hasWindow(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[String: Any]]
        return windows?.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Double] else { return false }
            return (bounds["Width"] ?? 0) >= 600 && (bounds["Height"] ?? 0) >= 400
        } == true
    }

    static func probe() throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        guard args.count == 4 else { throw Failure("expected path, isolated bundle ID, scenario") }
        let path = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
        let id = args[2], stage = args[3]
        guard id.hasPrefix("app.watchtower.probe."), Bundle(url: path)?.bundleIdentifier == id,
              NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
              let defaults = UserDefaults(suiteName: id) else { throw Failure("测试副本未隔离") }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = true
        config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        var launched: NSRunningApplication?
        var launchError: Error?
        NSWorkspace.shared.openApplication(at: path, configuration: config) { result, error in
            launched = result
            launchError = error
        }
        try waitFor("等待启动超时") { launched != nil || launchError != nil }
        guard let app = launched else { throw launchError ?? Failure("无法启动") }
        guard app.bundleIdentifier == id, app.bundleURL?.resolvingSymlinksInPath().path == path.path
        else { throw Failure("启动路径不匹配") }
        defer { if !app.isTerminated { app.terminate() } }
        try waitFor("等待主窗口超时") { hasWindow(app.processIdentifier) }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        guard !app.isTerminated, hasWindow(app.processIdentifier), app.terminate() else {
            throw Failure("应用提前退出或不能正常关闭")
        }
        try waitFor("等待正常退出超时") { app.isTerminated }

        // Read persisted keys through the actual new settings model. Don't alter system login items.
        let login = LoginItemClient(status: { .notRegistered }, setEnabled: { _ in
            throw Failure("意外更改登录项")
        })
        let model = SettingsStore(defaults: defaults, login: login)
        let custom = AlertRules(cpuPercent: 75, recordSeconds: 7, notifySeconds: 24, pressure: .critical)
        guard !model.notificationsEnabled, !model.launchAtLogin else { throw Failure("静默或登录状态异常") }
        switch stage {
        case "clean", "old":
            guard model.themeMode == .system, model.refreshInterval == .oneSecond,
                  model.menuBarDisplay == .icon, model.rules == AlertRules() else {
                throw Failure("初始设置错误")
            }
            if stage == "old" {
                defaults.set("dark", forKey: "watchtower.theme")
                defaults.set(2.0, forKey: "watchtower.refresh")
                defaults.set("cpu", forKey: "watchtower.menubar")
                defaults.set(true, forKey: "watchtower.launchAtLogin")
            }
        case "upgrade", "rollback", "reupgrade":
            guard model.themeMode == .dark, model.refreshInterval == .twoSeconds,
                  model.menuBarDisplay == .cpu else { throw Failure("旧版偏好丢失") }
            if stage == "upgrade" {
                guard model.rules == AlertRules(), model.saveRules(custom) else {
                    throw Failure("升级规则初始化失败")
                }
            } else if model.rules != custom { throw Failure("自定义规则丢失") }
        default: throw Failure("未知测试场景")
        }
        print("PASS", stage, "main window, quit, silent preferences, login model, rules")
    }

    static func main() {
        do { try probe() }
        catch { print("FAIL", error); exit(1) }
    }
}
