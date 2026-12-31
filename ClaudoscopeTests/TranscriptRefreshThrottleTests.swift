import XCTest
@testable import Claudoscope

@MainActor
final class TranscriptRefreshThrottleTests: XCTestCase {
    /// Records each rest and holds it until the test releases it.
    private actor Gate {
        private(set) var rests: [Duration] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func rest(_ duration: Duration) async {
            rests.append(duration)
            await withCheckedContinuation { waiting.append($0) }
        }

        func release() {
            let all = waiting
            waiting = []
            all.forEach { $0.resume() }
        }
    }

    private let gate = Gate()
    private var refreshes: [String: Int] = [:]

    private func makeThrottle() -> TranscriptRefreshThrottle {
        let gate = gate
        return TranscriptRefreshThrottle { await gate.rest($0) }
    }

    private func request(_ throttle: TranscriptRefreshThrottle, _ path: String, takes: Duration = .seconds(1)) async {
        await throttle.request(path) { [self] in
            refreshes[path, default: 0] += 1
            return takes
        }
    }

    private func waitForRests(_ count: Int) async throws {
        for _ in 0..<500 {
            if await gate.rests.count >= count { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("never reached \(count) rests")
    }

    func testRequestsWhileRestingCollapseIntoOneFollowUp() async throws {
        let throttle = makeThrottle()
        for _ in 0..<10 { await request(throttle, "a") }
        try await waitForRests(1)
        XCTAssertEqual(refreshes["a"], 1)

        await gate.release()
        try await waitForRests(2)
        XCTAssertEqual(refreshes["a"], 2)

        await gate.release()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(refreshes["a"], 2)
        await request(throttle, "a")
        XCTAssertEqual(refreshes["a"], 3)
        try await waitForRests(3)
        await gate.release()
    }

    func testRequestDuringARefreshIsNotLostAndDoesNotOverlap() async throws {
        let throttle = makeThrottle()
        var running = 0
        var maxRunning = 0
        var runs = 0
        func refresh() async -> Duration {
            running += 1
            maxRunning = max(maxRunning, running)
            runs += 1
            if runs == 1 {
                await throttle.request("a", refresh: refresh)
            }
            await Task.yield()
            running -= 1
            return .seconds(1)
        }
        await throttle.request("a", refresh: refresh)
        XCTAssertEqual(runs, 1)
        try await waitForRests(1)
        await gate.release()
        try await waitForRests(2)
        XCTAssertEqual(runs, 2)
        XCTAssertEqual(maxRunning, 1)
        await gate.release()
    }

    func testRestScalesWithParseTime() async throws {
        let throttle = makeThrottle()
        await request(throttle, "a", takes: .milliseconds(1500))
        try await waitForRests(1)
        let rests = await gate.rests
        XCTAssertEqual(rests, [.seconds(6)])
        await gate.release()
    }

    func testPathsDoNotHoldEachOtherUp() async throws {
        let throttle = makeThrottle()
        await request(throttle, "a")
        await request(throttle, "b")
        XCTAssertEqual(refreshes, ["a": 1, "b": 1])
        try await waitForRests(2)
        await gate.release()
    }

    func testDeletedTranscriptGetsNoFollowUp() async throws {
        let throttle = makeThrottle()
        await request(throttle, "a")
        await request(throttle, "a")
        throttle.cancelPending("a")
        try await waitForRests(1)
        await gate.release()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(refreshes["a"], 1)
    }
}
