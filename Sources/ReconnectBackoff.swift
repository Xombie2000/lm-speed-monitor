import Foundation

struct ReconnectBackoff {
    private static let delays = [2, 4, 8, 15, 30]
    private var attempt = 0

    mutating func nextDelay() -> Int {
        let delay = Self.delays[min(attempt, Self.delays.count - 1)]
        attempt += 1
        return delay
    }

    mutating func reset() {
        attempt = 0
    }
}
