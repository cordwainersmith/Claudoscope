import Foundation

/// Limits how often one transcript is re-parsed. Every parse reads the whole
/// file, so a session that keeps writing would otherwise queue parses faster
/// than they finish. Each path has at most one refresh running, then rests in
/// proportion to how long the parse took, which holds it to about a fifth of a
/// core at any file size. Requests made meanwhile collapse into one follow-up.
@MainActor
final class TranscriptRefreshThrottle {
    static let restFactor = 4

    private var busy: Set<String> = []
    private var pending: Set<String> = []
    private let sleep: @Sendable (Duration) async -> Void

    init(sleep: @escaping @Sendable (Duration) async -> Void = {
        try? await Task.sleep(for: $0, clock: .suspending)
    }) {
        self.sleep = sleep
    }

    /// Runs `refresh`, which returns its parse time, and returns once it is
    /// done. Returns at once when `path` is busy; the follow-up covers it.
    func request(_ path: String, refresh: @escaping @MainActor () async -> Duration) async {
        guard busy.insert(path).inserted else {
            pending.insert(path)
            return
        }
        let parseTime = await refresh()
        Task { await rest(path, after: parseTime, refresh: refresh) }
    }

    /// Drops the follow-up for a transcript that was deleted.
    func cancelPending(_ path: String) {
        pending.remove(path)
    }

    private func rest(
        _ path: String, after firstParseTime: Duration, refresh: @MainActor () async -> Duration
    ) async {
        var parseTime = firstParseTime
        while true {
            await sleep(parseTime * Self.restFactor)
            guard pending.remove(path) != nil else { break }
            parseTime = await refresh()
        }
        busy.remove(path)
    }
}
