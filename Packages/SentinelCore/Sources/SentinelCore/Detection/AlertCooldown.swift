import Foundation

/// Keeps the same rule or situation from alerting again and again in a short time.
public struct AlertCooldown: Sendable {
    private var lastFired: [String: Date] = [:]

    public init() {}

    /// True (and remembered) if `key` has not fired within `interval` before `date`.
    public mutating func allow(_ key: String, at date: Date, interval: TimeInterval) -> Bool {
        if let last = lastFired[key], date.timeIntervalSince(last) < interval { return false }
        lastFired[key] = date
        return true
    }

    public mutating func reset() {
        lastFired.removeAll()
    }
}
