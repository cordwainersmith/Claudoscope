import XCTest
@testable import Claudoscope

/// SessionSummary blobs persist in the summary cache (SessionSummaryStore).
/// These tests pin the Codable round-trip: a decode that stops matching the
/// encode means cached rows silently degrade into misses (or worse, garbage).
final class SessionSummaryCodableTests: XCTestCase {

    private func roundTrip(_ summary: SessionSummary) throws -> SessionSummary {
        let data = try JSONEncoder().encode(summary)
        return try JSONDecoder().decode(SessionSummary.self, from: data)
    }

    func testRoundTripMaximalSummary() throws {
        let observability = SessionObservability(
            medianTurnDurationMs: 1234.5,
            maxTurnDurationMs: 99999.0,
            dominantEffortLevel: .xhigh,
            effortDistribution: EffortDistribution(low: 1, medium: 2, high: 3, xhigh: 4, max: 5, estimatedTurns: 2),
            errorClassifications: [.rateLimit, .toolError, .unknown],
            hasIdleZombieGap: true,
            estimatedIdleWasteCost: 0.42,
            compactionTimestamps: ["2026-07-10T10:00:00Z", "2026-07-10T11:00:00Z"],
            parallelToolCallCount: 7,
            maxParallelDegree: 3,
            isWorktreeSession: true
        )
        let day1 = DailyContribution(
            date: "2026-07-10",
            inputTokens: 100, outputTokens: 200, cacheReadTokens: 300,
            cacheCreationTokens: 400, cacheCreation5mTokens: 250, cacheCreation1hTokens: 150,
            estimatedCost: 1.25,
            modelBreakdown: [
                ModelDayCost(model: "fable", inputTokens: 60, outputTokens: 120, cacheReadTokens: 200, estimatedCost: 0.75, turnCount: 2),
                ModelDayCost(model: "haiku", inputTokens: 40, outputTokens: 80, cacheReadTokens: 100, estimatedCost: 0.50, turnCount: 1),
            ]
        )
        let day2 = DailyContribution(
            date: "2026-07-11",
            inputTokens: 10, outputTokens: 20, cacheReadTokens: 30,
            cacheCreationTokens: 40, cacheCreation5mTokens: 40, cacheCreation1hTokens: 0,
            estimatedCost: 0.10,
            modelBreakdown: [
                ModelDayCost(model: "fable", inputTokens: 10, outputTokens: 20, cacheReadTokens: 30, estimatedCost: 0.10, turnCount: 1),
            ]
        )
        let summary = SessionSummary(
            id: "sess-max",
            projectId: "-Users-liranb-projects-Claudoscope",
            slug: "sqlite-cache",
            title: "Add SQLite cache",
            firstTimestamp: "2026-07-10T09:00:00.000Z",
            lastTimestamp: "2026-07-11T18:30:00.000Z",
            messageCount: 42,
            primaryModel: "claude-fable-5",
            totalInputTokens: 110,
            totalOutputTokens: 220,
            totalCacheReadTokens: 330,
            totalCacheCreationTokens: 440,
            totalCacheCreation5mTokens: 290,
            totalCacheCreation1hTokens: 150,
            compactionCount: 2,
            estimatedCost: 1.35,
            hasError: true,
            modelBreakdown: [
                ModelTokenBreakdown(model: "fable", inputTokens: 70, outputTokens: 140, cacheReadTokens: 230, estimatedCost: 0.85, turnCount: 3),
                ModelTokenBreakdown(model: "haiku", inputTokens: 40, outputTokens: 80, cacheReadTokens: 100, estimatedCost: 0.50, turnCount: 1),
            ],
            toolCallCount: 17,
            observability: observability,
            isSubagent: true,
            dailyContributions: [day1, day2],
            isCowork: true,
            agentId: "abc123",
            spawnedAgentIds: ["child-1", "child-2"],
            hookRunStats: HookRunStats(
                perCommand: [HookCommandRunStats(
                    hookName: "PreToolUse:Bash", command: "/x/guard.sh",
                    fireCount: 5, errorCount: 1, totalDurationMs: 600, maxDurationMs: 300
                )],
                stopHookRuns: 2,
                preventedContinuationCount: 1
            ),
            everBypassedPermissions: true,
            lastPermissionMode: "plan",
            gitBranch: "feature/fleet",
            blockedActionCount: 3,
            changedFileCount: 7,
            sessionName: "Add SQLite cache"
        )

        XCTAssertEqual(try roundTrip(summary), summary)
    }

    /// Blobs written before parserVersion 9 have no permission-mode keys; they
    /// must decode to nil rather than become cache misses.
    func testLegacyBlobWithoutPermissionModeDecodes() throws {
        let summary = SessionSummary(
            id: "sess-legacy-v8", projectId: "p", slug: nil, title: "t",
            firstTimestamp: "", lastTimestamp: "", messageCount: 0, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0, estimatedCost: 0,
            hasError: false, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: false, dailyContributions: []
        )
        var json = try XCTUnwrap(String(data: JSONEncoder().encode(summary), encoding: .utf8))
        for key in ["everBypassedPermissions", "lastPermissionMode", "gitBranch"] {
            json = json.replacingOccurrences(of: "\"\(key)\":null,", with: "")
                .replacingOccurrences(of: ",\"\(key)\":null", with: "")
        }
        XCTAssertFalse(json.contains("everBypassedPermissions"))
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(decoded.everBypassedPermissions)
        XCTAssertNil(decoded.lastPermissionMode)
        XCTAssertNil(decoded.gitBranch)
        XCTAssertEqual(decoded, summary)
    }

    /// Blobs written before parserVersion 18 have no sessionName key; they must
    /// decode to nil rather than throw.
    func testLegacyBlobWithoutSessionNameDecodes() throws {
        let summary = SessionSummary(
            id: "sess-legacy-v17", projectId: "p", slug: nil, title: "t",
            firstTimestamp: "", lastTimestamp: "", messageCount: 0, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0, estimatedCost: 0,
            hasError: false, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: false, dailyContributions: []
        )
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(summary), encoding: .utf8))
        XCTAssertFalse(json.contains("sessionName"))
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(decoded.sessionName)
        XCTAssertEqual(decoded, summary)
    }

    /// Blobs written before parserVersion 7 have no hookRunStats key; they must
    /// still decode (to nil) rather than degrade into a cache miss.
    func testLegacyBlobWithoutHookRunStatsDecodes() throws {
        let summary = SessionSummary(
            id: "sess-legacy", projectId: "p", slug: nil, title: "t",
            firstTimestamp: "", lastTimestamp: "", messageCount: 0, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0, estimatedCost: 0,
            hasError: false, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: false, dailyContributions: []
        )
        var json = try XCTUnwrap(String(data: JSONEncoder().encode(summary), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"hookRunStats\":null,", with: "")
            .replacingOccurrences(of: ",\"hookRunStats\":null", with: "")
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(decoded.hookRunStats)
        XCTAssertEqual(decoded, summary)
    }

    /// Blobs written before parserVersion 8 have no attribution keys. They must
    /// decode to nil rather than throw, which would route every cached row into
    /// `undecodable` and silently degrade into a full reparse.
    ///
    /// This is why the attribution fields are Optional and not defaulted arrays:
    /// Swift's synthesized Codable ignores property defaults and throws on a
    /// missing key for a non-optional.
    func testLegacyBlobWithoutAttributionDecodes() throws {
        let summary = SessionSummary(
            id: "sess-legacy-v7", projectId: "p", slug: nil, title: "t",
            firstTimestamp: "", lastTimestamp: "", messageCount: 0, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0, estimatedCost: 0,
            hasError: false, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: false,
            dailyContributions: [DailyContribution(
                date: "2026-09-10", inputTokens: 1, outputTokens: 1, cacheReadTokens: 0,
                cacheCreationTokens: 0, cacheCreation5mTokens: 0, cacheCreation1hTokens: 0,
                estimatedCost: 0.1, modelBreakdown: []
            )]
        )
        var json = try XCTUnwrap(String(data: JSONEncoder().encode(summary), encoding: .utf8))
        for key in ["attributionAgent", "sessionKind", "skillBreakdown", "mcpBreakdown", "pluginBreakdown"] {
            json = json.replacingOccurrences(of: "\"\(key)\":null,", with: "")
                .replacingOccurrences(of: ",\"\(key)\":null", with: "")
        }
        XCTAssertFalse(json.contains("attributionAgent"), "fixture must not still carry the key")
        XCTAssertFalse(json.contains("skillBreakdown"), "fixture must not still carry the key")

        let decoded = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(decoded.attributionAgent)
        XCTAssertNil(decoded.sessionKind)
        XCTAssertNil(decoded.skillBreakdown)
        XCTAssertNil(decoded.mcpBreakdown)
        XCTAssertNil(decoded.pluginBreakdown)
        XCTAssertFalse(json.contains("pluginBreakdown"), "fixture must not still carry the key")
        XCTAssertNil(decoded.dailyContributions.first?.skillBreakdown)
        XCTAssertNil(decoded.dailyContributions.first?.pluginBreakdown)
        XCTAssertEqual(decoded, summary)
    }

    func testRoundTripMinimalSummary() throws {
        let summary = SessionSummary(
            id: "sess-min",
            projectId: "unknown",
            slug: nil,
            title: "sess-min",
            firstTimestamp: "",
            lastTimestamp: "",
            messageCount: 0,
            primaryModel: nil,
            totalInputTokens: 0,
            totalOutputTokens: 0,
            totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0,
            totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0,
            compactionCount: 0,
            estimatedCost: 0,
            hasError: false,
            modelBreakdown: [],
            toolCallCount: 0,
            observability: .empty,
            isSubagent: false,
            dailyContributions: []
        )
        XCTAssertEqual(try roundTrip(summary), summary)
    }
}
