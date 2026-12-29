import AppKit
import SwiftUI

/// Each window owns its tab and review position. Menu requests only target the
/// most recently focused main window. A new scene receives its own initial value.
@MainActor
final class MainWindowRouter {
    private let targets = NSMapTable<NSWindow, WindowNavigation>.weakToWeakObjects()
    private weak var lastFocused: NSWindow?

    func register(_ window: NSWindow, navigation: WindowNavigation) {
        targets.setObject(navigation, forKey: window)
        if lastFocused == nil || window.isKeyWindow { lastFocused = window }
    }

    func focus(_ window: NSWindow) {
        if targets.object(forKey: window) != nil { lastFocused = window }
    }

    func unregister(_ window: NSWindow) {
        targets.removeObject(forKey: window)
        if lastFocused === window { lastFocused = nil }
    }

    func open(_ tab: MetricTab, incidentID: UUID? = nil, create: (String) -> Void) {
        let target = lastFocused ?? NSApp.orderedWindows.first { targets.object(forKey: $0) != nil }
            ?? targets.keyEnumerator().nextObject() as? NSWindow
        guard let target, let navigation = targets.object(forKey: target) else {
            create(tab.rawValue + (incidentID.map { "/" + $0.uuidString } ?? ""))
            return
        }
        navigation.show(tab, incidentID: incidentID)
        if target.isMiniaturized { target.deminiaturize(nil) }
        target.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class WindowNavigation: ObservableObject {
    @Published var tab: MetricTab {
        didSet { if oldValue != tab { incidentID = nil } }
    }
    private(set) var incidentID: UUID?
    @Published private(set) var route = UUID()
    let router: MainWindowRouter

    init(router: MainWindowRouter, initialValue: String?) {
        self.router = router
        let parts = initialValue?.components(separatedBy: "/") ?? []
        tab = parts.first.flatMap(MetricTab.init(rawValue:)) ?? .memory
        incidentID = parts.count == 2 ? UUID(uuidString: parts[1]) : nil
    }

    func show(_ requested: MetricTab, incidentID: UUID? = nil) {
        tab = requested
        self.incidentID = incidentID
        route = UUID()
    }
}
