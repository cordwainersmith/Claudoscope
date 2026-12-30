/// Runs work per key with at most one run active and one waiting. A call made
/// during a run gets the waiting one, because the active run may already have
/// read past the caller's change. Every call until that run starts shares it.
@MainActor
final class CoalescingRunner<Key: Hashable & Sendable, Value: Sendable> {
    private(set) var active: [Key: Task<Value, Error>] = [:]
    private(set) var waiting: [Key: Task<Value, Error>] = [:]

    func run(_ key: Key, _ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        if let shared = waiting[key] { return try await shared.value }

        let previous = active[key]
        let task = Task {
            if let previous {
                _ = await previous.result
                try Task.checkCancellation()
                active[key] = waiting.removeValue(forKey: key)
            }
            // A cancelled run is no longer listed; the key may belong to a newer one.
            defer { if !Task.isCancelled, waiting[key] == nil { active[key] = nil } }
            return try await work()
        }
        if previous == nil { active[key] = task } else { waiting[key] = task }
        return try await task.value
    }

    /// Cancels the active and the waiting run. The next call starts afresh.
    func cancel(_ key: Key) {
        active.removeValue(forKey: key)?.cancel()
        waiting.removeValue(forKey: key)?.cancel()
    }
}
