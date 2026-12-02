import Foundation

struct GenerationSample: Codable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let tokensPerSecond: Double
    let promptTokens: Int?
    let generatedTokens: Int?
    let totalTokens: Int?
    let timeToFirstToken: Double?
    let modelName: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        tokensPerSecond: Double,
        promptTokens: Int? = nil,
        generatedTokens: Int? = nil,
        totalTokens: Int? = nil,
        timeToFirstToken: Double? = nil,
        modelName: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.tokensPerSecond = tokensPerSecond
        self.promptTokens = promptTokens
        self.generatedTokens = generatedTokens
        self.totalTokens = totalTokens
        self.timeToFirstToken = timeToFirstToken
        self.modelName = modelName
    }
}

enum MonitorConnectionState: Equatable {
    case discovering
    case connecting
    case monitoring
    case reconnecting(Int)
    case cliMissing
    case stopped

    var label: String {
        switch self {
        case .discovering: return "Finding local model app"
        case .connecting: return "Connecting"
        case .monitoring: return "Monitoring"
        case .reconnecting(let seconds): return "Reconnecting in \(seconds)s"
        case .cliMissing: return "lms CLI not found"
        case .stopped: return "Stopped"
        }
    }

    var isHealthy: Bool {
        if case .monitoring = self { return true }
        return false
    }
}

enum ValueFormat {
    static func speed(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 100 { return String(format: "%.1f", value) }
        if value >= 10 { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }

    static func count(_ value: Int?) -> String {
        guard let value else { return "—" }
        let absolute = abs(Double(value))
        if absolute >= 1_000_000 {
            return String(format: "%.2fM", Double(value) / 1_000_000)
        }
        if absolute >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return value.formatted()
    }

    static func duration(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value < 1 { return String(format: "%.0f ms", value * 1_000) }
        return String(format: "%.2f s", value)
    }
}
