import Foundation
import Combine
import AppKit

// MARK: - Notification Names
extension Notification.Name {
    static let monitorStoreDidChange = Notification.Name("LMStudioMonitorStoreDidChange")
    static let monitorStoreHistoryUpdated = Notification.Name("LMStudioMonitorStoreHistoryUpdated")
    static let monitorStoreMenuBarTitleChanged = Notification.Name("LMStudioMonitorStoreMenuBarTitleChanged")
}

// MARK: - MonitorStore
@MainActor
final class MonitorStore {
    private(set) var history: [GenerationSample] = []
    private(set) var generationsObserved = 0
    private(set) var connectionState: MonitorConnectionState = .discovering
    private(set) var cliPath: String?
    private(set) var discoveredModelName: String?
    private(set) var clock = Date()
    private(set) var didCopyReport = false
    var alwaysOnTop: Bool = true {
        didSet { defaults.set(alwaysOnTop, forKey: Keys.alwaysOnTop) }
    }

    private let monitor = LMStudioMonitor()
    private let defaults = UserDefaults.standard
    private var activityWorkItem: DispatchWorkItem?
    private var copyConfirmationWorkItem: DispatchWorkItem?
    private var terminationObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private enum Keys {
        static let history = "generationHistory.v1"
        static let observed = "generationsObserved.v1"
        static let alwaysOnTop = "alwaysOnTop.v1"
    }

    init() {
        PreferencesMigration.migrateIfNeeded(
            current: defaults,
            keys: [Keys.history, Keys.observed, Keys.alwaysOnTop],
            legacyDomains: ["com.local.lmspeedmonitor", "com.ricknichols.lmspeedmonitor"]
        )
        alwaysOnTop = defaults.object(forKey: Keys.alwaysOnTop) as? Bool ?? true
        restore()

        // Connect monitor callbacks
        monitor.onSample = { [weak self] sample in self?.record(sample) }
        monitor.onStatus = { [weak self] status in
            DispatchQueue.main.async {
                self?.connectionState = status
                self?.notifyChanged()
            }
        }
        monitor.onCLIPath = { [weak self] path in
            DispatchQueue.main.async {
                self?.cliPath = path
                self?.notifyChanged()
            }
        }
        monitor.onModelName = { [weak self] name in
            DispatchQueue.main.async {
                self?.discoveredModelName = name
                self?.notifyChanged()
            }
        }
        monitor.start()

        // Termination handler
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak monitor] _ in
            monitor?.stopSynchronously()
        }
    }

    deinit {
        activityWorkItem?.cancel()
        copyConfirmationWorkItem?.cancel()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        cancellables.removeAll()
        monitor.stopSynchronously()
    }

    // MARK: - Computed Properties
    var latest: GenerationSample? { history.last }

    var rollingAverage: Double? {
        let recent = history.suffix(10)
        guard !recent.isEmpty else { return nil }
        return recent.reduce(0) { $0 + $1.tokensPerSecond } / Double(recent.count)
    }

    var displayModelName: String {
        latest?.modelName ?? discoveredModelName ?? "Local Model"
    }

    var isGenerating: Bool {
        guard connectionState.isHealthy, let date = latest?.timestamp else { return false }
        return clock.timeIntervalSince(date) < 3
    }

    var activityLabel: String {
        guard connectionState.isHealthy else { return connectionState.label }
        return isGenerating ? "Generation received" : "Idle"
    }

    var menuBarTitle: String {
        guard let speed = latest?.tokensPerSecond else { return "⚡ —" }
        let compactSpeed = speed >= 100 ? String(format: "%.0f", speed) : String(format: "%.1f", speed)
        return isGenerating ? "⚡ \(compactSpeed) t/s" : "⚡ \(compactSpeed) · Idle"
    }

    // MARK: - Public Methods
    func resetStatistics() {
        history = []
        generationsObserved = 0
        defaults.removeObject(forKey: Keys.history)
        defaults.removeObject(forKey: Keys.observed)
        notifyChanged()
    }

    func restartMonitoring() {
        monitor.stop()
        connectionState = .discovering
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.monitor.start() }
    }

    func copyComparisonReport() {
        guard latest != nil else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(comparisonReport, forType: .string)

        didCopyReport = true
        copyConfirmationWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.didCopyReport = false }
        copyConfirmationWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: item)
        notifyChanged()
    }

    var comparisonReport: String {
        ComparisonReportBuilder.build(
            history: history,
            generationsObserved: generationsObserved,
            displayModelName: displayModelName
        )
    }

    // MARK: - Private
    private func record(_ sample: GenerationSample) {
        history.append(sample)
        if history.count > 60 { history.removeFirst(history.count - 60) }
        generationsObserved += 1
        if let model = sample.modelName { discoveredModelName = model }
        clock = Date()
        activityWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.clock = Date() }
        activityWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.05, execute: item)
        persist()
        notifyChanged()
        notifyHistoryUpdated()
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: .monitorStoreDidChange, object: self)
        // Update menu bar title
        NotificationCenter.default.post(name: .monitorStoreMenuBarTitleChanged, object: self)
    }

    private func notifyHistoryUpdated() {
        NotificationCenter.default.post(name: .monitorStoreHistoryUpdated, object: self)
    }

    private func restore() {
        if let data = defaults.data(forKey: Keys.history),
           let restored = try? JSONDecoder().decode([GenerationSample].self, from: data) {
            history = Array(restored.suffix(60))
        }
        generationsObserved = max(defaults.integer(forKey: Keys.observed), history.count)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Keys.history)
        }
        defaults.set(generationsObserved, forKey: Keys.observed)
    }
}
