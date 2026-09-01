import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct LMSpeedMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = MonitorStore()

    var body: some Scene {
        WindowGroup("LM Speed Monitor", id: "monitor") {
            MonitorView(store: store)
        }
        .defaultSize(width: 450, height: 560)
        .windowResizability(.contentMinSize)

        WindowGroup("LM Speed Monitor — Compact", id: "compact") {
            CompactMonitorView(store: store)
        }
        .defaultSize(width: 300, height: 150)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MenuBarContent(store: store)
        } label: {
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.menu)
    }
}
