import Foundation

/// Spaces calls at least `1 / requestsPerSecond` apart, in call order.
public actor RateLimiter {
    private let interval: Duration
    private var next = ContinuousClock.now

    public init(requestsPerSecond: Double) {
        interval = .seconds(1 / requestsPerSecond)
    }

    public func wait() async throws {
        let slot = max(ContinuousClock.now, next)
        next = slot + interval
        try await Task.sleep(until: slot, clock: .continuous)
    }
}
