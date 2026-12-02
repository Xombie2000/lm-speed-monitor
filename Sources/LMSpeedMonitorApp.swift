import Foundation
import AppKit

// MARK: - AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: MonitorStore?
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var mainWindow: MainWindowController?
    private var compactWindow: CompactWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.accessory)

        store = MonitorStore()

        // Setup menu bar first, then attach to statusItem
        setupMenuBar()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            button.title = store?.menuBarTitle ?? "⚡ Idle"
        }
        statusItem?.menu = menu

        // Listen for store changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreDidChange),
            name: .monitorStoreDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMenuBarTitleChanged),
            name: .monitorStoreMenuBarTitleChanged,
            object: nil
        )

        // Open main window
        // openMainWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Menu Bar
    private func setupMenuBar() {
        menu = NSMenu(title: "LM Speed Monitor")

        let headerItem = NSMenuItem(title: "LM Speed Monitor", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu?.addItem(headerItem)

        // Stats section
        menu?.addItem(NSMenuItem.separator())
        addMenuMetric("Latest", value: "— t/s")
        addMenuMetric("Average · 10", value: "— t/s")
        addMenuMetric("Context", value: "—")
        addMenuMetric("TTFT", value: "—")
        addMenuMetric("Model", value: "—")

        menu?.addItem(NSMenuItem.separator())

        // Open windows
        let openMonitorItem = NSMenuItem(title: "Open Monitor", action: #selector(openMainWindow), keyEquivalent: "")
        openMonitorItem.target = self
        menu?.addItem(openMonitorItem)

        let openCompactItem = NSMenuItem(title: "Open Floating Monitor", action: #selector(openCompactWindow), keyEquivalent: "")
        openCompactItem.target = self
        menu?.addItem(openCompactItem)

        // Copy report
        let copyItem = NSMenuItem(title: "Copy Comparison for ChatGPT", action: #selector(copyComparisonReport), keyEquivalent: "c")
        copyItem.target = self
        copyItem.keyEquivalentModifierMask = [.command, .shift]
        menu?.addItem(copyItem)

        // Always on top toggle
        let atpItem = NSMenuItem(title: "Always on Top", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        atpItem.target = self
        menu?.addItem(atpItem)

        menu?.addItem(NSMenuItem.separator())

        // Reset
        let resetItem = NSMenuItem(title: "Reset Statistics", action: #selector(resetStatistics), keyEquivalent: "")
        resetItem.target = self
        menu?.addItem(resetItem)

        // Quit
        let quitItem = NSMenuItem(title: "Quit LM Speed Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        menu?.addItem(quitItem)
    }

    private func addMenuMetric(_ label: String, value: String) {
        let item = NSMenuItem(title: "\(label): \(value)", action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu?.addItem(item)
    }

    // MARK: - Actions
    @objc private func copyComparisonReport() {
        DispatchQueue.main.async { [weak self] in
            self?.store?.copyComparisonReport()
        }
    }

    @objc private func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        guard let store else { return }
        let newValue = !store.alwaysOnTop
        store.alwaysOnTop = newValue
        sender.state = newValue ? .on : .off
        compactWindow?.updateAlwaysOnTop()
        updateMenuBar()
    }

    @objc private func resetStatistics() {
        store?.resetStatistics()
    }

    @objc func openMainWindow() {
        if mainWindow == nil {
            mainWindow = MainWindowController(store: store!)
        }
        mainWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openCompactWindow() {
        if compactWindow == nil {
            compactWindow = CompactWindowController(store: store!)
        }
        compactWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Notifications
    @objc private func handleStoreDidChange() {
        guard let store else { return }
        updateStatusBarTitle(store)
        updateMainWindow()
        updateCompactWindow()
        updateMenuBar()
    }

    @objc private func handleMenuBarTitleChanged() {
        guard let store else { return }
        updateStatusBarTitle(store)
    }

    private func updateStatusBarTitle(_ store: MonitorStore) {
        DispatchQueue.main.async { [weak self] in
            self?.statusItem?.button?.title = store.menuBarTitle
        }
    }

    private func updateMainWindow() {
        DispatchQueue.main.async { [weak self] in
            self?.mainWindow?.updateContent()
        }
    }

    private func updateCompactWindow() {
        DispatchQueue.main.async { [weak self] in
            self?.compactWindow?.updateContent()
        }
    }

    func updateMenuBar() {
        guard let menu, let store else { return }

        let metrics: [(String, String)] = [
            ("Latest", "\(ValueFormat.speed(store.latest?.tokensPerSecond)) t/s"),
            ("Average · 10", "\(ValueFormat.speed(store.rollingAverage)) t/s"),
            ("Context", ValueFormat.count(store.latest?.promptTokens)),
            ("TTFT", ValueFormat.duration(store.latest?.timeToFirstToken)),
            ("Model", store.displayModelName)
        ]

        var metricIndex = 0
        var foundSeparator = false
        for i in 0..<menu.numberOfItems {
            let item = menu.item(at: i)
            if item?.isSeparatorItem == true {
                foundSeparator = true
            } else if foundSeparator && metricIndex < metrics.count {
                item?.title = "\(metrics[metricIndex].0): \(metrics[metricIndex].1)"
                metricIndex += 1
            }
        }

        for item in menu.items {
            if item.title.hasPrefix("Always on Top") {
                item.state = store.alwaysOnTop ? .on : .off
            }
        }
    }
}

// MARK: - Main Entry Point
@main
struct LMSpeedMonitorApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate

        NSApp.setActivationPolicy(.accessory)

        let argc = Int32(CommandLine.argc)
        let argv = CommandLine.unsafeArgv
        _ = NSApplicationMain(argc, argv)
    }
}
