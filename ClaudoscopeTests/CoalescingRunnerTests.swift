import XCTest
@testable import Claudoscope

@MainActor
final class CoalescingRunnerTests: XCTestCase {
    private let runner = CoalescingRunner<String, Int>()
    private var content = 0
    private var reads: [Int] = []

    /// Holds a run between reading and returning until the test opens it.
    private final class Gate: Sendable {
        private let started = AsyncStream<Void>.makeStream()
        private let opened = AsyncStream<Void>.makeStream()

        func pass() async {
            started.continuation.finish()
            for await _ in opened.stream {}
        }
        func waitUntilStarted() async { for await _ in started.stream {} }
        func open() { opened.continuation.finish() }
    }

    private func read(_ gate: Gate? = nil) async throws -> Int {
        let value = content
        reads.append(value)
        if let gate { await gate.pass() }
        try Task.checkCancellation()
        return value
    }

    private func start(_ key: String, _ gate: Gate? = nil) -> Task<Int, Error> {
        Task { try await runner.run(key) { try await self.read(gate) } }
    }

    private func waitForWaitingRun(_ key: String) async {
        for _ in 0..<1000 where runner.waiting[key] == nil { await Task.yield() }
        XCTAssertNotNil(runner.waiting[key])
    }

    func testChangesDuringARunShareOneMoreRun() async throws {
        let gate = Gate()
        let first = start("a", gate)
        await gate.waitUntilStarted()

        var arrived = 0
        let later = (1...10).map { change in
            Task {
                content = change
                arrived += 1
                if arrived == 10 { gate.open() }
                return try await runner.run("a") { try await self.read() }
            }
        }

        let firstValue = try await first.value
        XCTAssertEqual(firstValue, 0)
        for task in later {
            let value = try await task.value
            XCTAssertEqual(value, content)
        }
        XCTAssertEqual(reads, [0, content])
        XCTAssertTrue(runner.active.isEmpty && runner.waiting.isEmpty)
    }

    func testOtherKeysDoNotWait() async throws {
        let gate = Gate()
        let first = start("a", gate)
        await gate.waitUntilStarted()

        _ = try await start("b").value
        XCTAssertEqual(Array(runner.active.keys), ["a"])

        gate.open()
        _ = try await first.value
    }

    func testChangeDuringAFailingRunIsStillRead() async throws {
        struct Unreadable: Error {}
        let gate = Gate()
        let first = Task {
            try await runner.run("a") {
                await gate.pass()
                throw Unreadable()
            }
        }
        await gate.waitUntilStarted()
        content = 1
        let second = start("a")
        await waitForWaitingRun("a")
        gate.open()

        let result = await first.result
        XCTAssertThrowsError(try result.get())
        let value = try await second.value
        XCTAssertEqual(value, 1)
        XCTAssertTrue(runner.active.isEmpty && runner.waiting.isEmpty)
    }

    func testCancelledRunsLeaveANewerRunAlone() async throws {
        let oldGate = Gate()
        let active = start("a", oldGate)
        await oldGate.waitUntilStarted()
        let waiting = start("a")
        await waitForWaitingRun("a")

        runner.cancel("a")
        content = 1
        let newGate = Gate()
        let new = start("a", newGate)
        await newGate.waitUntilStarted()

        oldGate.open()
        for task in [active, waiting] {
            let result = await task.result
            XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        }
        XCTAssertNotNil(runner.active["a"])

        newGate.open()
        let value = try await new.value
        XCTAssertEqual(value, 1)
        XCTAssertEqual(reads, [0, 1])
        XCTAssertTrue(runner.active.isEmpty && runner.waiting.isEmpty)
    }
}
