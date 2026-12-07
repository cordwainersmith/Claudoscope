import XCTest
@testable import Claudoscope

final class FleetStateEngineTests: XCTestCase {
    private let now = ISO8601.parse("2026-09-23T12:10:00.000Z")!
    private let threshold: TimeInterval = 60
    private let window: TimeInterval = 24 * 3600

    private func summary(id: String = "s1", last: String = "2026-09-23T12:00:00.000Z",
                         hasError: Bool = false, isSubagent: Bool = false,
                         bypass: Bool? = nil, kind: String? = nil, cowork: Bool = false,
                         project: String = "-Users-x-proj", sessionName: String? = nil) -> SessionSummary {
        var s = SessionSummary(
            id: id, projectId: project, slug: nil, title: id,
            firstTimestamp: last, lastTimestamp: last, messageCount: 1, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0, estimatedCost: 0,
            hasError: hasError, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: isSubagent, dailyContributions: [],
            isCowork: cowork, sessionKind: kind, everBypassedPermissions: bypass
        )
        s.sessionName = sessionName
        return s
    }

    private func registry(sessionId: String = "s1", status: String, statusAt: Date? = nil,
                          waitingFor: String? = nil, kind: String = "interactive",
                          name: String? = nil, nameSource: String? = nil) -> RegistryEntry {
        RegistryEntry(pid: 1, sessionId: sessionId, cwd: "/Users/x/proj-wt", startedAt: 1,
                      kind: kind, name: name, nameSource: nameSource, status: status,
                      statusUpdatedAt: (statusAt ?? now).timeIntervalSince1970 * 1000,
                      updatedAt: now.timeIntervalSince1970 * 1000, waitingFor: waitingFor)
    }

    private func hook(_ kind: FleetHookEvent.Kind, at: Date, message: String? = nil) -> FleetHookEvent {
        FleetHookEvent(kind: kind, message: message, receivedAt: at, cwd: nil)
    }

    private func derive(_ s: SessionSummary, _ r: RegistryEntry?, _ h: FleetHookEvent?) -> FleetState {
        FleetStateEngine.state(summary: s, registry: r, hookEvent: h, now: now, activeThreshold: threshold).state
    }

    // MARK: precedence

    func testFreshHookBeatsRegistry() {
        let h = hook(.permissionPrompt, at: now.addingTimeInterval(-5))
        XCTAssertEqual(derive(summary(), registry(status: "busy", statusAt: now.addingTimeInterval(-30)), h), .blockedOnPermission)
    }

    func testStopHookIsYourTurn() {
        let h = hook(.yourTurn, at: now.addingTimeInterval(-5))
        XCTAssertEqual(derive(summary(), nil, h), .waitingOnUser(reason: "Finished, ready for review"))
    }

    func testRegistryWaitingBeatsTranscript() {
        let r = registry(status: "waiting", waitingFor: "input needed")
        XCTAssertEqual(derive(summary(last: "2026-09-23T12:09:50.000Z"), r, nil), .waitingOnUser(reason: "input needed"))
    }

    func testRegistryBusyAndIdle() {
        XCTAssertEqual(derive(summary(), registry(status: "busy"), nil), .working)
        XCTAssertEqual(derive(summary(), registry(status: "shell"), nil), .working)
        XCTAssertEqual(derive(summary(), registry(status: "idle"), nil), .idle)
    }

    func testUnknownRegistryStatusIsNeverDone() {
        XCTAssertEqual(derive(summary(last: "2026-09-23T11:00:00.000Z"), registry(status: "mystery"), nil), .idle)
        XCTAssertEqual(derive(summary(last: "2026-09-23T12:09:50.000Z"), registry(status: "mystery"), nil), .working)
    }

    func testTranscriptFallback() {
        XCTAssertEqual(derive(summary(last: "2026-09-23T12:09:30.000Z"), nil, nil), .working)
        XCTAssertEqual(derive(summary(last: "2026-09-23T11:00:00.000Z"), nil, nil), .done)
        XCTAssertEqual(derive(summary(last: "2026-09-23T11:00:00.000Z", hasError: true), nil, nil), .failed)
    }

    // MARK: staleness

    func testHookClearedByNewerTranscriptActivity() {
        let h = hook(.permissionPrompt, at: ISO8601.parse("2026-09-23T11:59:00.000Z")!)
        XCTAssertTrue(FleetStateEngine.hookEventIsStale(h, lastTimestamp: "2026-09-23T12:00:00.000Z", registry: nil))
        XCTAssertEqual(derive(summary(last: "2026-09-23T12:09:30.000Z"), nil, h), .working)
        XCTAssertEqual(derive(summary(), nil, h), .done, "stale hook, 10 minutes quiet, no process")
    }

    func testHookClearedByRegistryBusyAfterIt() {
        let h = hook(.permissionPrompt, at: now.addingTimeInterval(-20))
        let r = registry(status: "busy", statusAt: now.addingTimeInterval(-10))
        XCTAssertTrue(FleetStateEngine.hookEventIsStale(h, lastTimestamp: "2026-09-23T11:00:00.000Z", registry: r))
        XCTAssertEqual(derive(summary(last: "2026-09-23T11:00:00.000Z"), r, h), .working)
    }

    func testHookNotClearedByRegistryIdleAfterIt() {
        let h = hook(.permissionPrompt, at: now.addingTimeInterval(-20))
        let r = registry(status: "idle", statusAt: now.addingTimeInterval(-10))
        XCTAssertFalse(FleetStateEngine.hookEventIsStale(h, lastTimestamp: "2026-09-23T11:00:00.000Z", registry: r))
    }

    // MARK: subagent cost folding

    private func costed(_ s: SessionSummary, agentId: String? = nil, spawned: [String] = [],
                        days: [(String, Double)]) -> SessionSummary {
        SessionSummary(
            id: s.id, projectId: s.projectId, slug: nil, title: s.title,
            firstTimestamp: s.firstTimestamp, lastTimestamp: s.lastTimestamp, messageCount: 1, primaryModel: nil,
            totalInputTokens: 0, totalOutputTokens: 0, totalCacheReadTokens: 0,
            totalCacheCreationTokens: 0, totalCacheCreation5mTokens: 0,
            totalCacheCreation1hTokens: 0, compactionCount: 0,
            estimatedCost: days.reduce(0) { $0 + $1.1 },
            hasError: false, modelBreakdown: [], toolCallCount: 0,
            observability: .empty, isSubagent: s.isSubagent,
            dailyContributions: days.map {
                DailyContribution(date: $0.0, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0,
                                  cacheCreationTokens: 0, cacheCreation5mTokens: 0, cacheCreation1hTokens: 0,
                                  estimatedCost: $0.1, modelBreakdown: [])
            },
            agentId: agentId,
            spawnedAgentIds: spawned
        )
    }

    func testSubagentCostFoldsIntoParentIncludingNested() {
        let today = ISO8601.localDayKey(for: now)
        let parent = costed(summary(id: "p"), spawned: ["a1"], days: [(today, 10)])
        let child = costed(summary(id: "agent-a1", isSubagent: true), agentId: "a1", spawned: ["a2"],
                           days: [(today, 4), ("2026-09-01", 1)])
        let grandchild = costed(summary(id: "agent-a2", isSubagent: true), agentId: "a2", days: [(today, 2)])
        let stranger = costed(summary(id: "agent-zz", isSubagent: true), agentId: "zz", days: [(today, 50)])

        let agents = FleetStateEngine.buildAgents(
            sessions: [parent, child, grandchild, stranger], registry: [], hookEvents: [:],
            now: now, activeThreshold: threshold, recentWindow: window)
        let agent = try! XCTUnwrap(agents.first)
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(Set(agent.subagents.map(\.id)), ["agent-a1", "agent-a2"])
        XCTAssertEqual(agent.subagentCost, 7, accuracy: 1e-9)
        XCTAssertEqual(agent.totalCost, 17, accuracy: 1e-9)
        XCTAssertEqual(agent.cost(onDay: today), 16, accuracy: 1e-9)
        XCTAssertEqual(FleetStateEngine.spendOnDay(agents, now: now), 16, accuracy: 1e-9)
    }

    func testSpawnCycleDoesNotLoop() {
        let a = costed(summary(id: "agent-a", isSubagent: true), agentId: "a", spawned: ["b"], days: [])
        let b = costed(summary(id: "agent-b", isSubagent: true), agentId: "b", spawned: ["a"], days: [])
        let parent = costed(summary(id: "p"), spawned: ["a"], days: [])
        let found = FleetStateEngine.descendants(of: parent, in: ["a": a, "b": b])
        XCTAssertEqual(Set(found.map(\.id)), ["agent-a", "agent-b"])
    }

    // MARK: buildAgents

    func testBuildAgentsWindowSubagentsAndFlags() {
        let sessions = [
            summary(id: "old", last: "2026-09-20T12:00:00.000Z"),
            summary(id: "sub", isSubagent: true),
            summary(id: "live-old", last: "2026-09-20T12:00:00.000Z"),
            summary(id: "bypass", bypass: true),
            summary(id: "bg", kind: "bg"),
        ]
        let reg = [registry(sessionId: "live-old", status: "busy")]
        let agents = FleetStateEngine.buildAgents(
            sessions: sessions, registry: reg, hookEvents: [:], now: now,
            activeThreshold: threshold, recentWindow: window)
        let ids = Set(agents.map(\.id))
        XCTAssertEqual(ids, ["live-old", "bypass", "bg"], "old excluded, subagent excluded, live-old kept via registry")
        XCTAssertTrue(agents.first { $0.id == "live-old" }!.isLive)
        XCTAssertTrue(agents.first { $0.id == "bypass" }!.isBypass)
        XCTAssertTrue(agents.first { $0.id == "bg" }!.isBackgroundJob)
        XCTAssertEqual(agents.first { $0.id == "live-old" }!.focusNeedle, "proj-wt")
        XCTAssertEqual(agents.first { $0.id == "bypass" }!.focusNeedle, "proj")
    }

    func testBackgroundFlagFromRegistryKind() {
        let agents = FleetStateEngine.buildAgents(
            sessions: [summary()], registry: [registry(status: "idle", kind: "bg")], hookEvents: [:],
            now: now, activeThreshold: threshold, recentWindow: window)
        XCTAssertEqual(agents.first?.isBackgroundJob, true)
    }

    func testAttentionQueueOldestFirst() {
        let sessions = [summary(id: "a"), summary(id: "b"), summary(id: "c")]
        let events = [
            "a": hook(.permissionPrompt, at: now.addingTimeInterval(-10)),
            "b": hook(.genericBlock, at: now.addingTimeInterval(-300), message: "Plan approval"),
        ]
        let agents = FleetStateEngine.buildAgents(
            sessions: sessions, registry: [], hookEvents: events, now: now,
            activeThreshold: threshold, recentWindow: window)
        let queue = FleetStateEngine.attentionQueue(agents)
        XCTAssertEqual(queue.map(\.id), ["b", "a"])
        XCTAssertEqual(queue.first?.state, .waitingOnUser(reason: "Plan approval"))
        XCTAssertEqual(agents.map(\.id), ["a", "b", "c"], "board sorts blocked, then waiting, then the rest")
    }

    func testDuplicateRegistryEntriesKeepNewest() {
        let older = RegistryEntry(pid: 2, sessionId: "s1", cwd: "/old", startedAt: 1, status: "idle",
                                  statusUpdatedAt: 1, updatedAt: 1)
        let newer = registry(status: "busy")
        let agents = FleetStateEngine.buildAgents(
            sessions: [summary()], registry: [older, newer], hookEvents: [:],
            now: now, activeThreshold: threshold, recentWindow: window)
        XCTAssertEqual(agents.first?.registry?.pid, 1)
        XCTAssertEqual(agents.first?.state, .working)
    }

    func testParkedTerminalIsNotASecondLiveAgent() {
        // Shape from Claude Code 2.1.296: the terminal keeps reporting busy
        // after its conversation moves into background job "job1".
        let terminal = RegistryEntry(pid: 1, sessionId: "parent", kind: "interactive", status: "busy",
                                     statusUpdatedAt: 1, updatedAt: 1, parkedJobId: "job1")
        let job = RegistryEntry(pid: 2, sessionId: "job", kind: "bg", jobId: "job1", status: "busy",
                                statusUpdatedAt: 1, updatedAt: 1)
        let agents = FleetStateEngine.buildAgents(
            sessions: [summary(id: "parent"), summary(id: "job", kind: "bg")], registry: [terminal, job],
            hookEvents: [:], now: now, activeThreshold: threshold, recentWindow: window)

        let parent = try! XCTUnwrap(agents.first { $0.id == "parent" })
        XCTAssertFalse(parent.isLive)
        XCTAssertEqual(parent.state, .done, "the parent session ended at the handoff")
        XCTAssertEqual(agents.filter(\.isLive).map(\.id), ["job"])
        XCTAssertNil(FleetStateEngine.registryBySession([terminal])["parent"],
                     "exit tracking reads this map: closing the terminal must not record a mid-turn exit")
    }

    func testBusyToParkedTransitionIsNotAnExit() {
        // Claudoscope saw the terminal busy; on the next read it is parked on job
        // "job1", so it drops out of registryBySession while still registered.
        let busy = RegistryEntry(pid: 1, sessionId: "parent", kind: "interactive", status: "busy",
                                 statusUpdatedAt: 1, updatedAt: 1)
        let parked = RegistryEntry(pid: 1, sessionId: "parent", kind: "interactive", status: "busy",
                                   statusUpdatedAt: 2, updatedAt: 2, parkedJobId: "job1")
        let job = RegistryEntry(pid: 2, sessionId: "job", kind: "bg", jobId: "job1", status: "busy",
                                statusUpdatedAt: 2, updatedAt: 2)
        XCTAssertNil(FleetStateEngine.registryBySession([parked, job])["parent"])
        XCTAssertFalse(FleetStateEngine.isMidTurnExit(busy, hookEvent: nil, registry: [parked, job]),
                       "a handoff to a background job is not a crash")
        XCTAssertTrue(FleetStateEngine.isMidTurnExit(busy, hookEvent: nil, registry: [job]),
                      "the same busy process vanishing is still a mid-turn exit")
        let otherParked = RegistryEntry(pid: 3, sessionId: "parent", kind: "interactive", status: "busy",
                                        statusUpdatedAt: 2, updatedAt: 2, parkedJobId: "job1")
        XCTAssertTrue(FleetStateEngine.isMidTurnExit(busy, hookEvent: nil, registry: [otherParked, job]),
                      "another process parked on the same session does not hide this one's crash")
        let reusedPid = RegistryEntry(pid: 1, sessionId: "other", kind: "interactive", status: "busy",
                                      statusUpdatedAt: 2, updatedAt: 2, parkedJobId: "job2")
        XCTAssertTrue(FleetStateEngine.isMidTurnExit(busy, hookEvent: nil, registry: [reusedPid, job]),
                      "a reused pid parked on another session does not hide this one's crash")
    }

    func testMidTurnExitKeepsStopHookAndIdleRules() {
        let busy = registry(status: "busy", statusAt: now.addingTimeInterval(-60))
        XCTAssertFalse(FleetStateEngine.isMidTurnExit(busy, hookEvent: hook(.yourTurn, at: now.addingTimeInterval(-30)), registry: []),
                       "a Stop hook after the last busy report means the turn ended cleanly")
        XCTAssertTrue(FleetStateEngine.isMidTurnExit(busy, hookEvent: hook(.yourTurn, at: now.addingTimeInterval(-90)), registry: []))
        XCTAssertFalse(FleetStateEngine.isMidTurnExit(registry(status: "idle"), hookEvent: nil, registry: []))
    }

    // MARK: crash detection

    private func exit(status: String, statusAt: Date? = nil, at: Date) -> RegistryExit {
        RegistryExit(entry: registry(status: status, statusAt: statusAt), at: at)
    }

    func testRegistryExitMidTurnIsFailedWithReason() {
        let s = summary(last: "2026-09-23T12:09:50.000Z")
        let e = exit(status: "busy", statusAt: now.addingTimeInterval(-60), at: now.addingTimeInterval(-5))
        let derived = FleetStateEngine.state(summary: s, registry: nil, hookEvent: nil, exit: e,
                                             now: now, activeThreshold: threshold)
        XCTAssertEqual(derived.state, .failed, "exit beats transcript-recency Working")
        XCTAssertEqual(derived.since, e.at)
        XCTAssertEqual(derived.failureReason, "Process exited mid-turn")
    }

    func testRegistryExitAfterStopHookIsNotFailure() {
        let e = exit(status: "busy", statusAt: now.addingTimeInterval(-60), at: now.addingTimeInterval(-5))
        let h = hook(.yourTurn, at: now.addingTimeInterval(-30))
        XCTAssertFalse(FleetStateEngine.exitedMidTurn(e, hookEvent: h, lastTimestamp: "2026-09-23T12:00:00.000Z"))
        let derived = FleetStateEngine.state(summary: summary(), registry: nil, hookEvent: h, exit: e,
                                             now: now, activeThreshold: threshold)
        XCTAssertNotEqual(derived.state, .failed)
        XCTAssertNil(derived.failureReason)
    }

    func testRegistryExitClearedByTranscriptActivity() {
        let e = exit(status: "busy", at: now.addingTimeInterval(-30))
        XCTAssertFalse(FleetStateEngine.exitedMidTurn(e, hookEvent: nil, lastTimestamp: "2026-09-23T12:09:50.000Z"))
        let derived = FleetStateEngine.state(summary: summary(last: "2026-09-23T12:09:50.000Z"), registry: nil,
                                             hookEvent: nil, exit: e, now: now, activeThreshold: threshold)
        XCTAssertEqual(derived.state, .working)
    }

    func testRegistryExitIgnoredWhenIdle() {
        let e = exit(status: "idle", at: now.addingTimeInterval(-5))
        XCTAssertFalse(FleetStateEngine.exitedMidTurn(e, hookEvent: nil, lastTimestamp: "2026-09-23T12:00:00.000Z"))
        XCTAssertEqual(FleetStateEngine.state(summary: summary(), registry: nil, hookEvent: nil, exit: e,
                                              now: now, activeThreshold: threshold).state, .done)
    }

    func testBuildAgentsCarriesFailureReason() {
        let agents = FleetStateEngine.buildAgents(
            sessions: [summary(id: "s1"), summary(id: "s2")], registry: [], hookEvents: [:],
            exits: ["s1": exit(status: "shell", at: now.addingTimeInterval(-5))],
            now: now, activeThreshold: threshold, recentWindow: window)
        XCTAssertEqual(agents.first { $0.id == "s1" }?.state, .failed)
        XCTAssertEqual(agents.first { $0.id == "s1" }?.failureReason, "Process exited mid-turn")
        XCTAssertNil(agents.first { $0.id == "s2" }?.failureReason)
    }

    // MARK: periodic refresh

    func testNeedsPeriodicRefreshForNonLiveWorking() {
        let build: ([SessionSummary], [RegistryEntry]) -> [FleetAgent] = { sessions, reg in
            FleetStateEngine.buildAgents(sessions: sessions, registry: reg, hookEvents: [:], now: self.now,
                                         activeThreshold: self.threshold, recentWindow: self.window)
        }
        XCTAssertTrue(FleetStateEngine.needsPeriodicRefresh(build([summary(last: "2026-09-23T12:09:30.000Z")], [])))
        XCTAssertFalse(FleetStateEngine.needsPeriodicRefresh(build([summary(last: "2026-09-23T12:00:00.000Z")], [])))
        XCTAssertFalse(FleetStateEngine.needsPeriodicRefresh(build([summary()], [registry(status: "busy")])))
    }

    func testNeedsPeriodicRefreshForAttentionAgents() {
        let agents = FleetStateEngine.buildAgents(
            sessions: [summary()], registry: [registry(status: "waiting")], hookEvents: [:],
            now: now, activeThreshold: threshold, recentWindow: window)
        XCTAssertTrue(FleetStateEngine.needsPeriodicRefresh(agents))
    }

    func testNonLiveWorkingBecomesDoneAfterThreshold() {
        let s = summary(last: "2026-09-23T12:10:00.000Z")
        XCTAssertEqual(FleetStateEngine.state(summary: s, registry: nil, hookEvent: nil, now: now,
                                              activeThreshold: threshold).state, .working)
        XCTAssertEqual(FleetStateEngine.state(summary: s, registry: nil, hookEvent: nil, now: now.addingTimeInterval(61),
                                              activeThreshold: threshold).state, .done)
    }

    // MARK: registry name

    func testDisplayNameFromRegistry() {
        func agent(_ r: RegistryEntry?) -> FleetAgent? {
            FleetStateEngine.buildAgents(sessions: [summary()], registry: r.map { [$0] } ?? [], hookEvents: [:],
                                         now: now, activeThreshold: threshold, recentWindow: window).first
        }
        XCTAssertEqual(agent(registry(status: "idle", name: "fix-gauge", nameSource: "auto"))?.displayName, "fix-gauge")
        XCTAssertNil(agent(registry(status: "idle", name: "", nameSource: "auto"))?.displayName)
        XCTAssertNil(agent(registry(status: "idle", name: "proj-9b", nameSource: "derived"))?.displayName)
        XCTAssertNil(agent(nil)?.displayName)
    }

    func testSessionNamePrefersTranscriptThenRegistry() {
        func agent(_ s: SessionSummary, _ r: RegistryEntry?) -> FleetAgent? {
            FleetStateEngine.buildAgents(sessions: [s], registry: r.map { [$0] } ?? [], hookEvents: [:],
                                         now: now, activeThreshold: threshold, recentWindow: window).first
        }
        let named = summary(sessionName: "Fix the gauge")
        let autoSlug = registry(status: "idle", name: "gauge-work", nameSource: "auto")
        // The transcript name wins while live, so the card keeps it after the process exits.
        XCTAssertEqual(agent(named, autoSlug)?.sessionName, "Fix the gauge")
        XCTAssertEqual(agent(named, nil)?.sessionName, "Fix the gauge")
        // No transcript name: the live registry name, unless it is derived.
        XCTAssertEqual(agent(summary(), autoSlug)?.sessionName, "gauge-work")
        XCTAssertEqual(agent(summary(sessionName: ""), autoSlug)?.sessionName, "gauge-work")
        XCTAssertNil(agent(summary(), registry(status: "idle", name: "proj-9b", nameSource: "derived"))?.sessionName)
        XCTAssertNil(agent(summary(), nil)?.sessionName)
    }

    func testProjectTagLabelKeepsTheTail() {
        let exact = String(repeating: "a", count: FleetAgent.projectTagMaxCharacters)
        XCTAssertEqual(FleetAgent.projectTagLabel(exact), exact)
        XCTAssertEqual(FleetAgent.projectTagLabel("Home-Obsidian-Memory"), "Home-Obsidian-Memory")
        let long = "Home-Work-Repositories-GitHub-Personal-Home-Assistant"
        let label = FleetAgent.projectTagLabel(long)
        XCTAssertEqual(label.count, FleetAgent.projectTagMaxCharacters)
        XCTAssertEqual(label, "…Personal-Home-Assistant")
    }

    func testProjectTagHiddenWhenNameIsTheProject() {
        func agent(_ s: SessionSummary) -> FleetAgent? {
            FleetStateEngine.buildAgents(sessions: [s], registry: [], hookEvents: [:],
                                         now: now, activeThreshold: threshold, recentWindow: window).first
        }
        XCTAssertEqual(agent(summary(sessionName: "Fix the gauge"))?.showsProjectTag, true)
        XCTAssertEqual(agent(summary(sessionName: "PROJ"))?.showsProjectTag, false)
        XCTAssertEqual(agent(summary())?.showsProjectTag, false)
    }

    // MARK: grouping

    func testGroupedByProjectSortsByNameKeepsOrder() {
        func s(_ id: String, _ project: String) -> SessionSummary { summary(id: id, project: project) }
        let agents = FleetStateEngine.buildAgents(
            sessions: [s("a", "-Users-x-zeta"), s("b", "-Users-x-Alpha"), s("c", "-Users-x-zeta")],
            registry: [], hookEvents: [:], now: now, activeThreshold: threshold, recentWindow: window)
        let groups = FleetStateEngine.groupedByProject(agents)
        XCTAssertEqual(groups.map(\.project), ["Alpha", "zeta"])
        XCTAssertEqual(groups.last?.agents.map(\.id), agents.filter { $0.projectName == "zeta" }.map(\.id))
    }

    // MARK: hook classification

    func testClassifyHookEvent() {
        XCTAssertEqual(FleetStateEngine.classifyHookEvent(notificationType: "permission_prompt", hookEventName: "Notification", message: nil), .permissionPrompt)
        XCTAssertEqual(FleetStateEngine.classifyHookEvent(notificationType: "elicitation_dialog", hookEventName: "Notification", message: nil), .elicitation)
        XCTAssertNil(FleetStateEngine.classifyHookEvent(notificationType: "idle_prompt", hookEventName: "Notification", message: nil))
        XCTAssertNil(FleetStateEngine.classifyHookEvent(notificationType: "auth_success", hookEventName: "Notification", message: nil))
        XCTAssertEqual(FleetStateEngine.classifyHookEvent(notificationType: nil, hookEventName: "Stop", message: nil), .yourTurn)
        XCTAssertEqual(FleetStateEngine.classifyHookEvent(notificationType: nil, hookEventName: "Notification", message: "Claude needs your permission"), .permissionPrompt)
        XCTAssertEqual(FleetStateEngine.classifyHookEvent(notificationType: "", hookEventName: "Notification", message: "Plan ready"), .genericBlock)
    }
}
