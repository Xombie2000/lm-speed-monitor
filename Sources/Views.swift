import SwiftUI
import Charts
import AppKit

private enum Theme {
    static let background = Color(red: 0.035, green: 0.045, blue: 0.065)
    static let panel = Color.white.opacity(0.055)
    static let border = Color.white.opacity(0.09)
    static let accent = Color(red: 0.37, green: 0.86, blue: 1.0)
    static let accent2 = Color(red: 0.55, green: 0.42, blue: 1.0)
    static let muted = Color.white.opacity(0.55)
}

struct MonitorView: View {
    @ObservedObject var store: MonitorStore
    @Environment(\.openWindow) private var openWindow
    @State private var showingClearConfirmation = false

    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(spacing: 16) {
            header
            speedCard
            metrics
            historyChart
            footer
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 450, minHeight: 520, idealHeight: 560)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .background(WindowConfigurator(level: .normal, compact: false))
        .confirmationDialog(
            "Clear all captured statistics?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Statistics", role: .destructive) { store.resetStatistics() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the saved generation history and resets the observed count to zero.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(
                    LinearGradient(colors: [Theme.accent, Theme.accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.black.opacity(0.8))
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.displayModelName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    Text(store.activityLabel).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            Button {
                store.copyComparisonReport()
            } label: {
                Image(systemName: store.didCopyReport ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.latest == nil)
            .help(store.didCopyReport ? "Copied comparison report" : "Copy ChatGPT comparison report")
            .accessibilityLabel(store.didCopyReport ? "Comparison report copied" : "Copy comparison report")
            Button {
                showingClearConfirmation = true
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.history.isEmpty)
            .help("Clear captured statistics")
            .accessibilityLabel("Clear captured statistics")
            Button {
                openWindow(id: "compact")
            } label: {
                Label("Floating", systemImage: "pip")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open compact floating monitor")
        }
    }

    private var speedCard: some View {
        VStack(spacing: 5) {
            Text("TOKENS / SEC")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(2.2)
                .foregroundStyle(Theme.muted)
            Text(ValueFormat.speed(store.latest?.tokensPerSecond))
                .font(.system(size: 66, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(
                    LinearGradient(colors: [.white, Theme.accent], startPoint: .top, endPoint: .bottom)
                )
                .contentTransition(.numericText())
            Text("Rolling avg  \(ValueFormat.speed(store.rollingAverage)) tok/s")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(cardBackground)
    }

    private var metrics: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            MetricCell(label: "CONTEXT", value: ValueFormat.count(store.latest?.promptTokens))
            MetricCell(label: "GENERATED", value: ValueFormat.count(store.latest?.generatedTokens))
            MetricCell(label: "TOTAL", value: ValueFormat.count(store.latest?.totalTokens))
            MetricCell(label: "TTFT", value: ValueFormat.duration(store.latest?.timeToFirstToken))
            MetricCell(label: "AVG · 10", value: ValueFormat.speed(store.rollingAverage))
            MetricCell(label: "GENERATIONS", value: store.generationsObserved.formatted())
        }
    }

    private var historyChart: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("RECENT SPEED").font(.system(size: 10, weight: .bold)).tracking(1.5).foregroundStyle(Theme.muted)
                Spacer()
                Text("last \(min(store.history.count, 24))")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
            if store.history.isEmpty {
                ContentUnavailableView {
                    Label("Waiting for a generation", systemImage: "waveform.path.ecg")
                } description: {
                    Text("Stats appear here when LM Studio finishes generating.")
                }
                .frame(height: 105)
                .foregroundStyle(Theme.muted)
            } else {
                Chart(Array(store.history.suffix(24).enumerated()), id: \.element.id) { index, sample in
                    AreaMark(
                        x: .value("Generation", index),
                        y: .value("Tokens per second", sample.tokensPerSecond)
                    )
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                    LineMark(
                        x: .value("Generation", index),
                        y: .value("Tokens per second", sample.tokensPerSecond)
                    )
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                        AxisValueLabel().foregroundStyle(Theme.muted)
                    }
                }
                .frame(height: 105)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private var footer: some View {
        HStack {
            Image(systemName: "terminal")
            Text(store.cliPath ?? "Searching for lms…")
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Reconnect") { store.restartMonitoring() }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
        }
        .font(.caption2)
        .foregroundStyle(Theme.muted)
    }

    private var statusColor: Color {
        if store.isGenerating { return .green }
        if store.connectionState.isHealthy { return Theme.accent }
        if case .cliMissing = store.connectionState { return .red }
        return .orange
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Theme.panel)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

private struct MetricCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 5) {
            Text(label).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.panel)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Theme.border, lineWidth: 1))
        )
    }
}

struct CompactMonitorView: View {
    @ObservedObject var store: MonitorStore
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var showingClearConfirmation = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(store.isGenerating ? Color.green : Theme.accent).frame(width: 6, height: 6)
                Text(store.displayModelName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                Button {
                    store.copyComparisonReport()
                } label: {
                    Image(systemName: store.didCopyReport ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .disabled(store.latest == nil)
                .help(store.didCopyReport ? "Copied comparison report" : "Copy ChatGPT comparison report")
                .accessibilityLabel(store.didCopyReport ? "Comparison report copied" : "Copy comparison report")
                Button {
                    showingClearConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .disabled(store.history.isEmpty)
                .help("Clear captured statistics")
                .accessibilityLabel("Clear captured statistics")
                Button {
                    store.alwaysOnTop.toggle()
                } label: {
                    Image(systemName: store.alwaysOnTop ? "pin.fill" : "pin")
                }
                .buttonStyle(.plain).help("Always on Top")
                Button {
                    dismissWindow(id: "compact")
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain).help("Close")
            }
            Text("\(ValueFormat.speed(store.latest?.tokensPerSecond)) tok/s")
                .font(.system(size: 34, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(LinearGradient(colors: [.white, Theme.accent], startPoint: .top, endPoint: .bottom))
            HStack(spacing: 6) {
                Text("avg \(ValueFormat.speed(store.rollingAverage))")
                Text("•")
                Text(ValueFormat.count(store.latest?.promptTokens))
                Spacer()
                Text(store.isGenerating ? "Live" : "Idle")
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.muted)
        }
        .padding(16)
        .frame(width: 300, height: 150)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.background.opacity(0.97))
                RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1)
            }
        )
        .preferredColorScheme(.dark)
        .background(WindowConfigurator(level: store.alwaysOnTop ? .floating : .normal, compact: true))
        .confirmationDialog(
            "Clear all captured statistics?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Statistics", role: .destructive) { store.resetStatistics() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the saved generation history and resets the observed count to zero.")
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var store: MonitorStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.displayModelName).font(.headline).lineLimit(1)
                Text(store.isGenerating ? "Generating" : store.activityLabel).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            MenuMetric(label: "Latest", value: "\(ValueFormat.speed(store.latest?.tokensPerSecond)) tok/s")
            MenuMetric(label: "Average · 10", value: "\(ValueFormat.speed(store.rollingAverage)) tok/s")
            MenuMetric(label: "Context", value: ValueFormat.count(store.latest?.promptTokens))
            MenuMetric(label: "TTFT", value: ValueFormat.duration(store.latest?.timeToFirstToken))
            MenuMetric(label: "Model", value: store.displayModelName)
            Divider()
            Button("Open Monitor") { openWindow(id: "monitor"); NSApp.activate(ignoringOtherApps: true) }
            Button("Open Floating Monitor") { openWindow(id: "compact") }
            Button {
                store.copyComparisonReport()
            } label: {
                Label(store.didCopyReport ? "Comparison Copied" : "Copy Comparison for ChatGPT", systemImage: store.didCopyReport ? "checkmark" : "doc.on.doc")
            }
            .disabled(store.latest == nil)
            Toggle("Always on Top", isOn: $store.alwaysOnTop)
            Divider()
            Button("Reset Statistics") { store.resetStatistics() }
            Button("Quit LM Speed Monitor") { NSApplication.shared.terminate(nil) }
        }
    }
}

private struct MenuMetric: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct WindowConfigurator: NSViewRepresentable {
    let level: NSWindow.Level
    let compact: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { configure(nsView) }

    private func configure(_ view: NSView) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = level
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = compact
            window.backgroundColor = .clear
            if compact {
                window.styleMask.insert(.fullSizeContentView)
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.standardWindowButton(.closeButton)?.isHidden = true
                window.standardWindowButton(.miniaturizeButton)?.isHidden = true
                window.standardWindowButton(.zoomButton)?.isHidden = true
                window.isOpaque = false
                window.hasShadow = true
            }
        }
    }
}
