import Foundation

enum PreferencesMigration {
    static func migrateIfNeeded(
        current: UserDefaults,
        keys: [String],
        legacyDomains: [String]
    ) {
        for domain in legacyDomains {
            guard let legacy = UserDefaults(suiteName: domain) else { continue }
            var copiedValue = false
            for key in keys where current.object(forKey: key) == nil {
                guard let value = legacy.object(forKey: key) else { continue }
                current.set(value, forKey: key)
                copiedValue = true
            }
            if copiedValue { return }
        }
    }
}
