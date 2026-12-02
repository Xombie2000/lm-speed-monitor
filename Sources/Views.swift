import Foundation
import AppKit
import Cocoa

// MARK: - Theme
enum Theme {
    static let background = NSColor(red: 0.035, green: 0.045, blue: 0.065, alpha: 1.0)
    static let panel = NSColor.white.withAlphaComponent(0.055)
    static let border = NSColor.white.withAlphaComponent(0.09)
    static let accent = NSColor(red: 0.37, green: 0.86, blue: 1.0, alpha: 1.0)
    static let accent2 = NSColor(red: 0.55, green: 0.42, blue: 1.0, alpha: 1.0)
    static let muted = NSColor.white.withAlphaComponent(0.55)
    static let green = NSColor(red: 0.2, green: 0.8, blue: 0.3, alpha: 1.0)
    static let red = NSColor.red
    static let orange = NSColor.orange
}

// MARK: - Status color helper
extension MonitorStore {
    var statusColor: NSColor {
        if isGenerating { return Theme.green }
        if connectionState.isHealthy { return Theme.accent }
        if case .cliMissing = connectionState { return Theme.red }
        return Theme.orange
    }
}

// MARK: - MainWindowController
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let store: MonitorStore
    private var mainView: MainMonitorView!
    private var clearConfirmationAlert: NSAlert?
    private var observation: NSKeyValueObservation?

    init(store: MonitorStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 450, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "LM Speed Monitor"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 420, height: 520)

        super.init(window: window)

        let mainView = MainMonitorView(store: store)
        self.mainView = mainView
        window.contentViewController = NSViewController()
        window.contentViewController?.view = mainView
        window.delegate = self

        // Listen for store changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreDidChange),
            name: .monitorStoreDidChange,
            object: store
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func updateContent() {
        mainView.updateContent()
    }

    @objc private func handleStoreDidChange() {
        updateContent()
    }

    // MARK: - WindowDelegate
    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
    }
}

// MARK: - CompactWindowController
final class CompactWindowController: NSWindowController, NSWindowDelegate {
    private let store: MonitorStore
    private var compactView: CompactMonitorView!
    private var observation: NSKeyValueObservation?

    init(store: MonitorStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 150),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.hasShadow = true
        window.isOpaque = false

        super.init(window: window)

        let compactView = CompactMonitorView(store: store)
        self.compactView = compactView
        window.contentViewController = NSViewController()
        window.contentViewController?.view = compactView

        // Listen for store changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreDidChange),
            name: .monitorStoreDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAlwaysOnTopChanged),
            name: .monitorStoreDidChange,
            object: store
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func updateContent() {
        compactView.updateContent()
    }

    func updateAlwaysOnTop() {
        window?.level = store.alwaysOnTop ? .floating : .normal
    }

    @objc private func handleStoreDidChange() {
        updateContent()
    }

    @objc private func handleAlwaysOnTopChanged() {
        updateAlwaysOnTop()
    }

    // MARK: - WindowDelegate
    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
    }
}

// MARK: - MainMonitorView
final class MainMonitorView: NSView {
    private let store: MonitorStore
    private var headerStack: NSStackView!
    private var speedCardView: SpeedCardView!
    private var metricsStack: NSStackView!
    private var metricCells: [MetricCellView] = []
    private var chartView: SpeedChartView!
    private var footerStack: NSStackView!
    private var clearConfirmationAlert: NSAlert?

    init(store: MonitorStore) {
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: 450, height: 560))
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        // Header
        headerStack = NSStackView(views: [
            createHeaderIcon(),
            createHeaderInfo(),
            NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 1)), // spacer
            createCopyButton(),
            createClearButton(),
            createCompactButton()
        ])
        headerStack.spacing = 10
        headerStack.alignment = NSLayoutConstraint.Attribute.top
        headerStack.distribution = .fill

        // Speed card
        speedCardView = SpeedCardView(store: store)

        // Metrics grid — 3×3 layout using NSStackView
        metricsStack = NSStackView()
        metricsStack.orientation = .vertical
        metricsStack.spacing = 10
        metricsStack.distribution = .fillEqually
        metricsStack.alignment = .leading
        metricsStack.translatesAutoresizingMaskIntoConstraints = false
        metricCells = []

        let metrics: [(String, String)] = [
            ("CONTEXT", ValueFormat.count(store.latest?.promptTokens)),
            ("GENERATED", ValueFormat.count(store.latest?.generatedTokens)),
            ("TOTAL", ValueFormat.count(store.latest?.totalTokens)),
            ("TTFT", ValueFormat.duration(store.latest?.timeToFirstToken)),
            ("AVG · 10", ValueFormat.speed(store.rollingAverage)),
            ("GENERATIONS", store.generationsObserved.formatted())
        ]
        for (i, (label, value)) in metrics.enumerated() {
            let cell = MetricCellView(label: label, value: value)
            metricCells.append(cell)
            if i % 3 == 0 {
                let rowStack = NSStackView(views: [cell])
                rowStack.orientation = .horizontal
                rowStack.spacing = 10
                rowStack.distribution = .fillEqually
                rowStack.alignment = .leading
                if i == 3 {
                    let row2Stack = NSStackView(views: [cell])
                    row2Stack.orientation = .horizontal
                    row2Stack.spacing = 10
                    row2Stack.distribution = .fillEqually
                    row2Stack.alignment = .leading
                    metricsStack.addArrangedSubview(row2Stack)
                } else {
                    metricsStack.addArrangedSubview(rowStack)
                }
            } else {
                if let last = metricsStack.arrangedSubviews.last as? NSStackView {
                    last.addArrangedSubview(cell)
                }
            }
        }

        // Chart
        chartView = SpeedChartView(store: store)

        // Footer
        let terminalIcon = NSTextField(labelWithString: "⌘")
        terminalIcon.font = NSFont.systemFont(ofSize: 11)
        terminalIcon.textColor = Theme.muted
        terminalIcon.isEditable = false
        terminalIcon.isBordered = false
        terminalIcon.drawsBackground = false

        let cliLabel = NSTextField(labelWithString: store.cliPath ?? "Searching for lms…")
        cliLabel.font = NSFont.systemFont(ofSize: 10)
        cliLabel.textColor = Theme.muted
        cliLabel.isEditable = false
        cliLabel.isBordered = false
        cliLabel.drawsBackground = false
        cliLabel.lineBreakMode = .byTruncatingMiddle

        let reconnectButton = NSButton(title: "Reconnect", target: self, action: #selector(reconnectClicked))
        reconnectButton.bezelStyle = .rounded
        reconnectButton.controlSize = .small
        reconnectButton.font = NSFont.systemFont(ofSize: 10)
        reconnectButton.isBordered = false

        footerStack = NSStackView(views: [
            terminalIcon,
            cliLabel,
            NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 1)),
            reconnectButton
        ])
        footerStack.spacing = 6
        footerStack.alignment = NSLayoutConstraint.Attribute.top
        footerStack.distribution = .fill

        // Main vertical stack
        let mainStack = NSStackView(views: [
            headerStack,
            speedCardView,
            metricsStack,
            chartView,
            footerStack
        ])
        mainStack.spacing = 16
        mainStack.alignment = NSLayoutConstraint.Attribute.leading
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            mainStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20)
        ])
    }

    private func createHeaderIcon() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
        container.wantsLayer = true
        container.layer?.cornerRadius = 9

        // Gradient background
        let gradientLayer = CAGradientLayer()
        gradientLayer.frame = container.bounds
        gradientLayer.cornerRadius = 9
        gradientLayer.colors = [Theme.accent.cgColor, Theme.accent2.cgColor]
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        container.layer?.addSublayer(gradientLayer)

        // Lightning bolt icon
        let icon = NSTextField(labelWithString: "⚡")
        icon.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        icon.textColor = .black.withAlphaComponent(0.8)
        icon.isEditable = false
        icon.isBordered = false
        icon.drawsBackground = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(icon)

        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return container
    }

    private func createHeaderInfo() -> NSStackView {
        let nameLabel = NSTextField(labelWithString: store.displayModelName)
        nameLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isEditable = false
        nameLabel.isBordered = false
        nameLabel.drawsBackground = false

        let statusDot = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.layer?.backgroundColor = store.statusColor.cgColor

        let statusLabel = NSTextField(labelWithString: store.activityLabel)
        statusLabel.font = NSFont.systemFont(ofSize: 10)
        statusLabel.textColor = Theme.muted
        statusLabel.isEditable = false
        statusLabel.isBordered = false
        statusLabel.drawsBackground = false

        let infoStack = NSStackView(views: [
            nameLabel,
            NSStackView(views: [statusDot, statusLabel])
        ])
        infoStack.spacing = 2
        infoStack.alignment = NSLayoutConstraint.Attribute.top

        return infoStack
    }

    private func createCopyButton() -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(copyClicked))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy comparison report")
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(copyClicked)
        return button
    }

    private func createClearButton() -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(clearClicked))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear statistics")
        button.imagePosition = .imageOnly
        return button
    }

    private func createCompactButton() -> NSButton {
        let button = NSButton(title: "Floating", target: self, action: #selector(openCompactClicked))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.image = NSImage(systemSymbolName: "pip", accessibilityDescription: "Open compact floating monitor")
        button.imagePosition = .imageLeading
        button.title = "  Floating"
        return button
    }

    // MARK: - Actions
    @objc private func copyClicked() {
        store.copyComparisonReport()
    }

    @objc private func clearClicked() {
        let alert = NSAlert()
        alert.messageText = "Clear all captured statistics?"
        alert.informativeText = "This removes the saved generation history and resets the observed count to zero."
        alert.addButton(withTitle: "Clear Statistics")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning

        if alert.runModal() == .alertFirstButtonReturn {
            store.resetStatistics()
        }
    }

    @objc private func openCompactClicked() {
        // Find the window controller and open compact window
        if let appDelegate = NSApp.delegate as? AppDelegate {
            appDelegate.openCompactWindow()
        }
    }

    @objc private func reconnectClicked() {
        store.restartMonitoring()
    }

    // MARK: - Update
    func updateContent() {
        // Update header
        if let firstSubview = headerStack.arrangedSubviews[safe: 1] as? NSStackView,
           let secondSubview = firstSubview.arrangedSubviews[safe: 1] as? NSStackView,
           let statusLabel = secondSubview.arrangedSubviews[safe: 1] as? NSTextField {
            statusLabel.stringValue = store.activityLabel
        }

        // Update status dot
        if let firstSubview = headerStack.arrangedSubviews[safe: 1] as? NSStackView,
           let secondSubview = firstSubview.arrangedSubviews[safe: 1] as? NSStackView,
           let statusDotView = secondSubview.arrangedSubviews[safe: 0] {
            statusDotView.wantsLayer = true
            statusDotView.layer?.backgroundColor = store.statusColor.cgColor
        }

        speedCardView.updateContent()
        chartView.updateContent()

        // Update metrics
        let metrics: [(String, String)] = [
            ("CONTEXT", ValueFormat.count(store.latest?.promptTokens)),
            ("GENERATED", ValueFormat.count(store.latest?.generatedTokens)),
            ("TOTAL", ValueFormat.count(store.latest?.totalTokens)),
            ("TTFT", ValueFormat.duration(store.latest?.timeToFirstToken)),
            ("AVG · 10", ValueFormat.speed(store.rollingAverage)),
            ("GENERATIONS", store.generationsObserved.formatted())
        ]
        for (i, (label, value)) in metrics.enumerated() {
            if i < metricCells.count {
                metricCells[i].update(label: label, value: value)
            }
        }

        // Update footer
        if let cliLabel = footerStack.arrangedSubviews[safe: 1] as? NSTextField {
            cliLabel.stringValue = store.cliPath ?? "Searching for lms…"
        }
    }
}

// MARK: - SpeedCardView
final class SpeedCardView: NSView {
    private let store: MonitorStore
    private var speedLabel: NSTextField!
    private var avgLabel: NSTextField!

    init(store: MonitorStore) {
        self.store = store
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        layer?.borderColor = Theme.border.cgColor

        let titleLabel = NSTextField(labelWithString: "TOKENS / SEC")
        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        titleLabel.textColor = Theme.muted
        titleLabel.alignment = .center
        titleLabel.isEditable = false
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        speedLabel = NSTextField(labelWithString: "—")
        speedLabel.font = NSFont.systemFont(ofSize: 66, weight: .medium)
        speedLabel.textColor = .white
        speedLabel.alignment = .center
        speedLabel.isEditable = false
        speedLabel.isBordered = false
        speedLabel.drawsBackground = false
        speedLabel.translatesAutoresizingMaskIntoConstraints = false

        avgLabel = NSTextField(labelWithString: "Rolling avg — tok/s")
        avgLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        avgLabel.textColor = Theme.muted
        avgLabel.alignment = .center
        avgLabel.isEditable = false
        avgLabel.isBordered = false
        avgLabel.drawsBackground = false
        avgLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [titleLabel, speedLabel, avgLabel])
        stack.spacing = 5
        stack.alignment = NSLayoutConstraint.Attribute.leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20)
        ])
    }

    func updateContent() {
        let speed = store.latest?.tokensPerSecond
        speedLabel.stringValue = ValueFormat.speed(speed)

        if let avg = store.rollingAverage {
            avgLabel.stringValue = "Rolling avg  \(ValueFormat.speed(avg)) tok/s"
        } else {
            avgLabel.stringValue = "Rolling avg — tok/s"
        }
    }
}

// MARK: - MetricCellView
final class MetricCellView: NSView {
    private var labelField: NSTextField!
    private var valueField: NSTextField!

    init(label: String, value: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 11
        layer?.borderWidth = 1
        layer?.borderColor = Theme.border.cgColor

        labelField = NSTextField(labelWithString: label)
        labelField.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        labelField.textColor = Theme.muted
        labelField.alignment = .center
        labelField.isEditable = false
        labelField.isBordered = false
        labelField.drawsBackground = false
        labelField.translatesAutoresizingMaskIntoConstraints = false

        valueField = NSTextField(labelWithString: value)
        valueField.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        valueField.textColor = .white
        valueField.alignment = .center
        valueField.isEditable = false
        valueField.isBordered = false
        valueField.drawsBackground = false
        valueField.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [labelField, valueField])
        stack.spacing = 5
        stack.alignment = NSLayoutConstraint.Attribute.leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(label: String, value: String) {
        labelField.stringValue = label
        valueField.stringValue = value
    }
}

// MARK: - SpeedChartView
final class SpeedChartView: NSView {
    private let store: MonitorStore
    private var historyLabel: NSTextField!
    private var countLabel: NSTextField!
    private var chartCanvas: ChartCanvasView!
    private var emptyLabel: NSTextField!

    init(store: MonitorStore) {
        self.store = store
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        layer?.borderColor = Theme.border.cgColor

        // Header
        historyLabel = NSTextField(labelWithString: "RECENT SPEED")
        historyLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        historyLabel.textColor = Theme.muted
        historyLabel.isEditable = false
        historyLabel.isBordered = false
        historyLabel.drawsBackground = false
        historyLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel = NSTextField(labelWithString: "last 0")
        countLabel.font = NSFont.systemFont(ofSize: 9)
        countLabel.textColor = Theme.muted
        countLabel.isEditable = false
        countLabel.isBordered = false
        countLabel.drawsBackground = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerStack = NSStackView(views: [
            historyLabel,
            NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 1)),
            countLabel
        ])
        headerStack.alignment = NSLayoutConstraint.Attribute.top
        headerStack.distribution = .fill
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        // Chart canvas
        chartCanvas = ChartCanvasView()
        chartCanvas.translatesAutoresizingMaskIntoConstraints = false

        // Empty state
        emptyLabel = NSTextField(labelWithString: "Waiting for a generation\n\nStats appear here when LM Studio finishes generating.")
        emptyLabel.font = NSFont.systemFont(ofSize: 11)
        emptyLabel.textColor = Theme.muted
        emptyLabel.alignment = .center
        emptyLabel.isEditable = false
        emptyLabel.isBordered = false
        emptyLabel.drawsBackground = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true

        let mainStack = NSStackView(views: [
            headerStack,
            chartCanvas,
            emptyLabel
        ])
        mainStack.spacing = 10
        mainStack.alignment = NSLayoutConstraint.Attribute.leading
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            mainStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])

        // Chart canvas constraints
        NSLayoutConstraint.activate([
            chartCanvas.heightAnchor.constraint(equalToConstant: 105)
        ])
    }

    func updateContent() {
        let history = store.history
        let recentCount = min(history.count, 24)
        countLabel.stringValue = "last \(recentCount)"

        if history.isEmpty {
            chartCanvas.isHidden = true
            emptyLabel.isHidden = false
        } else {
            chartCanvas.isHidden = false
            emptyLabel.isHidden = true
            chartCanvas.drawChart(samples: Array(history.suffix(24)))
        }
    }
}

// MARK: - ChartCanvasView (CoreGraphics chart)
final class ChartCanvasView: NSView {
    private var samples: [GenerationSample] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func drawChart(samples: [GenerationSample]) {
        self.samples = samples
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !samples.isEmpty else { return }

        let context = NSGraphicsContext.current?.cgContext
        guard let ctx = context else { return }

        let padding: CGFloat = 10
        let chartWidth = bounds.width - padding * 2
        let chartHeight = bounds.height - padding * 2

        // Find min/max for scaling
        let speeds = samples.map { $0.tokensPerSecond }
        let maxSpeed = speeds.max() ?? 1
        let minSpeed = speeds.min() ?? 0
        let speedRange = max(maxSpeed - minSpeed, 0.1)

        // Draw grid lines
        ctx.setLineWidth(1)
        ctx.setStrokeColor(Theme.border.cgColor)
        for i in 0..<3 {
            let y = padding + chartHeight * CGFloat(i) / 2
            ctx.beginPath()
            ctx.move(to: CGPoint(x: padding, y: y))
            ctx.addLine(to: CGPoint(x: padding + chartWidth, y: y))
            ctx.strokePath()
        }

        // Draw area fill
        if samples.count > 1 {
            ctx.saveGState()
            ctx.beginPath()
            ctx.addRect(NSRect(x: padding, y: padding, width: chartWidth, height: chartHeight))
            ctx.clip()

            // Build area path
            let stepX = chartWidth / CGFloat(max(samples.count - 1, 1))

            ctx.move(to: CGPoint(x: padding, y: padding + chartHeight))
            for (i, sample) in samples.enumerated() {
                let x = padding + CGFloat(i) * stepX
                let normalizedSpeed = (sample.tokensPerSecond - minSpeed) / speedRange
                let y = padding + chartHeight * (1 - normalizedSpeed)
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: padding + chartWidth, y: padding + chartHeight))
            ctx.closePath()

            // Gradient fill
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [Theme.accent.withAlphaComponent(0.28).cgColor,
                                               NSColor.clear.cgColor] as CFArray,
                                      locations: [0.0, 1.0])
            let startPoint = CGPoint(x: padding + chartWidth / 2, y: padding)
            let endPoint = CGPoint(x: padding + chartWidth / 2, y: padding + chartHeight)
            ctx.drawLinearGradient(gradient!, start: startPoint, end: endPoint, options: [])
            ctx.restoreGState()
        }

        // Draw line
        if samples.count > 1 {
            ctx.setLineWidth(2)
            ctx.setStrokeColor(Theme.accent.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let stepX = chartWidth / CGFloat(max(samples.count - 1, 1))
            ctx.beginPath()
            for (i, sample) in samples.enumerated() {
                let x = padding + CGFloat(i) * stepX
                let normalizedSpeed = (sample.tokensPerSecond - minSpeed) / speedRange
                let y = padding + chartHeight * (1 - normalizedSpeed)
                if i == 0 {
                    ctx.move(to: CGPoint(x: x, y: y))
                } else {
                    ctx.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.strokePath()
        }

        // Draw dots
        let stepX = chartWidth / CGFloat(max(samples.count - 1, 1))
        for (i, sample) in samples.enumerated() {
            let x = padding + CGFloat(i) * stepX
            let normalizedSpeed = (sample.tokensPerSecond - minSpeed) / speedRange
            let y = padding + chartHeight * (1 - normalizedSpeed)

            ctx.setFillColor(Theme.accent.cgColor)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: x, y: y), radius: 3, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            ctx.fillPath()
        }
    }
}

// MARK: - CompactMonitorView
final class CompactMonitorView: NSView {
    private let store: MonitorStore
    private var nameLabel: NSTextField!
    private var statusDot: NSView!
    private var speedLabel: NSTextField!
    private var infoStack: NSStackView!
    private var avgTextField: NSTextField!
    private var statusTextField: NSTextField!
    private var copyButton: NSButton!
    private var clearButton: NSButton!
    private var atpButton: NSButton!
    private var closeButton: NSButton!

    init(store: MonitorStore) {
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.background.withAlphaComponent(0.97).cgColor
        layer?.cornerRadius = 18
        layer?.borderWidth = 1
        layer?.borderColor = Theme.border.cgColor

        // Top row
        statusDot = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.layer?.backgroundColor = store.statusColor.cgColor

        nameLabel = NSTextField(labelWithString: store.displayModelName)
        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isEditable = false
        nameLabel.isBordered = false
        nameLabel.drawsBackground = false

        let spacer = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 1))

        copyButton = NSButton(title: "", target: self, action: #selector(copyClicked))
        copyButton.bezelStyle = .rounded
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy comparison report")
        copyButton.imagePosition = .imageOnly
        copyButton.isBordered = false
        copyButton.controlSize = .small

        clearButton = NSButton(title: "", target: self, action: #selector(clearClicked))
        clearButton.bezelStyle = .rounded
        clearButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear statistics")
        clearButton.imagePosition = .imageOnly
        clearButton.isBordered = false
        clearButton.controlSize = .small

        atpButton = NSButton(title: "", target: self, action: #selector(atpClicked))
        atpButton.bezelStyle = .rounded
        atpButton.image = NSImage(systemSymbolName: store.alwaysOnTop ? "pin.fill" : "pin", accessibilityDescription: "Always on Top")
        atpButton.imagePosition = .imageOnly
        atpButton.isBordered = false
        atpButton.controlSize = .small

        closeButton = NSButton(title: "", target: self, action: #selector(closeClicked))
        closeButton.bezelStyle = .rounded
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        closeButton.imagePosition = .imageOnly
        closeButton.isBordered = false
        closeButton.controlSize = .small

        let topRow = NSStackView(views: [
            statusDot,
            nameLabel,
            spacer,
            copyButton,
            clearButton,
            atpButton,
            closeButton
        ])
        topRow.spacing = 8
        topRow.alignment = NSLayoutConstraint.Attribute.top
        topRow.distribution = .fill
        topRow.translatesAutoresizingMaskIntoConstraints = false

        // Speed label
        speedLabel = NSTextField(labelWithString: ValueFormat.speed(store.latest?.tokensPerSecond))
        speedLabel.font = NSFont.systemFont(ofSize: 34, weight: .medium)
        speedLabel.textColor = .white
        speedLabel.alignment = .center
        speedLabel.isEditable = false
        speedLabel.isBordered = false
        speedLabel.drawsBackground = false
        speedLabel.translatesAutoresizingMaskIntoConstraints = false

        // Info row
        let avgLabel = NSTextField(labelWithString: "avg \(ValueFormat.speed(store.rollingAverage))")
        avgLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        avgLabel.textColor = Theme.muted
        avgLabel.isEditable = false
        avgLabel.isBordered = false
        avgLabel.drawsBackground = false

        let contextLabel = NSTextField(labelWithString: ValueFormat.count(store.latest?.promptTokens))
        contextLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        contextLabel.textColor = Theme.muted
        contextLabel.isEditable = false
        contextLabel.isBordered = false
        contextLabel.drawsBackground = false

        let statusText = NSTextField(labelWithString: store.isGenerating ? "Live" : "Idle")
        statusText.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusText.textColor = Theme.muted
        statusText.isEditable = false
        statusText.isBordered = false
        statusText.drawsBackground = false

        let infoRow = NSStackView(views: [
            avgLabel,
            NSTextField(labelWithString: "•"),
            contextLabel,
            NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 1)),
            statusText
        ])
        self.infoStack = infoRow
        self.avgTextField = avgLabel
        self.statusTextField = statusText
        infoRow.spacing = 6
        infoRow.alignment = NSLayoutConstraint.Attribute.top
        infoRow.distribution = .fill
        infoRow.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView(views: [
            topRow,
            speedLabel,
            infoRow
        ])
        mainStack.spacing = 12
        mainStack.alignment = NSLayoutConstraint.Attribute.leading
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            mainStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    // MARK: - Actions
    @objc private func copyClicked() {
        store.copyComparisonReport()
    }

    @objc private func clearClicked() {
        let alert = NSAlert()
        alert.messageText = "Clear all captured statistics?"
        alert.informativeText = "This removes the saved generation history and resets the observed count to zero."
        alert.addButton(withTitle: "Clear Statistics")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning

        if alert.runModal() == .alertFirstButtonReturn {
            store.resetStatistics()
        }
    }

    @objc private func atpClicked() {
        store.alwaysOnTop.toggle()
        if let appDelegate = NSApp.delegate as? AppDelegate {
            appDelegate.updateMenuBar()
        }
        if let compactWindow = findCompactWindow() {
            compactWindow.updateAlwaysOnTop()
        }
        updateContent()
    }

    @objc private func closeClicked() {
        window?.close()
    }

    private func findCompactWindow() -> CompactWindowController? {
        for window in NSApp.windows {
            if let vc = window.contentViewController,
               vc.view is CompactMonitorView {
                // Return the window's controller if it's a CompactWindowController
                for controller in NSApp.windows.map(\.windowController) {
                    if controller is CompactWindowController {
                        return controller as? CompactWindowController
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Update
    func updateContent() {
        nameLabel.stringValue = store.displayModelName

        statusDot.wantsLayer = true
        statusDot.layer?.backgroundColor = store.statusColor.cgColor

        speedLabel.stringValue = ValueFormat.speed(store.latest?.tokensPerSecond)

        if let avg = store.rollingAverage {
            avgTextField.stringValue = "avg \(ValueFormat.speed(avg))"
        }

        statusTextField.stringValue = store.isGenerating ? "Live" : "Idle"
    }
}

// MARK: - Array extension
extension Array {
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}
