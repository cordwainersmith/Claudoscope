import XCTest
@testable import Claudoscope

/// "N msgs" counts user and assistant turns only. Claude Code writes many
/// bookkeeping lines into the transcript (queue operations, modes, cost state,
/// tool-call starts, file-history snapshots, system lines); counting every line
/// roughly doubled the figure.
final class MessageCountTests: XCTestCase {

    private let conversation = [
        #"{"type":"user","uuid":"u1","sessionId":"s1","timestamp":"2026-12-01T10:00:00.000Z","message":{"role":"user","content":"hi"}}"#,
        #"{"type":"assistant","uuid":"a1","sessionId":"s1","timestamp":"2026-12-01T10:00:05.000Z","message":{"role":"assistant","id":"msg_1","model":"claude-sonnet-4-6","stop_reason":"end_turn","content":[{"type":"text","text":"hello"}],"usage":{"input_tokens":10,"output_tokens":20}}}"#,
    ]

    private let bookkeeping = [
        #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-12-01T10:00:01.000Z","sessionId":"s1","content":"x"}"#,
        #"{"type":"mode","mode":"normal","sessionId":"s1"}"#,
        #"{"type":"cost-state","sessionId":"s1","totalCostUSD":1.5}"#,
        #"{"type":"tools-used","tools":["Bash"],"sessionId":"s1"}"#,
        #"{"type":"call-started","sessionId":"s1","timestamp":"2026-12-01T10:00:02.000Z","toolUseId":"t1","name":"Bash","input":{}}"#,
        #"{"type":"file-history-snapshot","messageId":"m1","snapshot":{}}"#,
        #"{"type":"system","subtype":"turn_duration","uuid":"sys1","sessionId":"s1","timestamp":"2026-12-01T10:00:06.000Z","durationMs":5000}"#,
        #"{"type":"last-prompt","lastPrompt":"hi","sessionId":"s1"}"#,
    ]

    private func write(_ lines: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("claudoscope-msgcount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("s1.jsonl")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testSummaryCountsOnlyConversationTurns() async throws {
        let url = try write(conversation + bookkeeping)
        let summary = try await SessionParser().parseMetadata(url: url, sessionId: "s1", pricingTable: PricingTables.anthropic)
        XCTAssertEqual(summary.messageCount, 2)
    }

    func testFullParseCountsOnlyConversationTurns() async throws {
        let url = try write(conversation + bookkeeping)
        let parsed = try await SessionParser().parse(url: url, sessionId: "s1")
        XCTAssertEqual(parsed.metadata.messageCount, 2)
    }

    func testCompactSummaryIsNotAMessage() async throws {
        let summaryLine = #"{"type":"user","uuid":"c1","sessionId":"s1","isCompactSummary":true,"timestamp":"2026-12-01T10:00:07.000Z","message":{"role":"user","content":"summary"}}"#
        let url = try write(conversation + [summaryLine])
        let summary = try await SessionParser().parseMetadata(url: url, sessionId: "s1", pricingTable: PricingTables.anthropic)
        XCTAssertEqual(summary.messageCount, 2)
    }
}
