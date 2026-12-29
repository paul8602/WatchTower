import AppKit
import SwiftUI

/// SwiftUI keeps views alive while a window is minimized, hidden or covered.
/// Bind one stable subscription to the AppKit view hosting each metric page.
struct MetricWindowObserver: NSViewRepresentable {
    let store: MetricsStore
    let consumer: SamplingConsumer
    var navigation: WindowNavigation? = nil

    init(store: MetricsStore, consumer: SamplingConsumer, navigation: WindowNavigation? = nil) {
        self.store = store
        self.consumer = consumer
        self.navigation = navigation
    }

    init(store: MetricsStore, tab: MetricTab, compact: Bool, navigation: WindowNavigation? = nil) {
        self.init(store: store, consumer: .page(tab, compact: compact), navigation: navigation)
    }

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.configure(store: store, consumer: consumer, navigation: navigation)
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.disconnect()
    }

    final class ObserverView: NSView {
        private let id = UUID()
        private weak var store: MetricsStore?
        private weak var navigation: WindowNavigation?
        private weak var registeredWindow: NSWindow?
        private var consumer: SamplingConsumer?

        func configure(store: MetricsStore, consumer: SamplingConsumer, navigation: WindowNavigation? = nil) {
            if self.navigation !== navigation {
                detachWindow()
                self.navigation = navigation
                registerWindow()
            }
            guard self.store !== store || self.consumer != consumer else { return }
            if self.store !== store { unregister() }
            self.store = store
            self.consumer = consumer
            refresh()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detachWindow()
            registerWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else {
                unregister()
                return
            }
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification] {
                center.addObserver(self, selector: #selector(refresh), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(closing), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(focused), name: NSWindow.didBecomeKeyNotification, object: window)
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                center.addObserver(self, selector: #selector(refresh), name: name, object: NSApp)
            }
            refresh()
        }

        override func viewDidHide() { super.viewDidHide(); unregister() }
        override func viewDidUnhide() { super.viewDidUnhide(); refresh() }

        @objc private func refresh() {
            guard let window, window.isVisible, !window.isMiniaturized,
                  window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor, !NSApp.isHidden else {
                unregister()
                return
            }
            store?.updateConsumer(id: id, consumer: consumer)
        }

        @objc private func unregister() {
            store?.updateConsumer(id: id, consumer: nil)
        }

        private func registerWindow() {
            guard let navigation, let window else { return }
            registeredWindow = window
            navigation.router.register(window, navigation: navigation)
        }

        private func detachWindow() {
            if let registeredWindow { navigation?.router.unregister(registeredWindow) }
            registeredWindow = nil
        }

        @objc private func focused() {
            if let window { navigation?.router.focus(window) }
        }

        @objc private func closing() {
            detachWindow()
            unregister()
        }

        func disconnect() {
            detachWindow()
            NotificationCenter.default.removeObserver(self)
            unregister()
            store = nil
        }
    }
}
