import Foundation

/// One running Claude Code process, as written by Claude Code itself to
/// `~/.claude/sessions/<pid>.json`. Undocumented format (2.1.280): every field
/// beyond pid and sessionId is optional so a shape change degrades to "less
/// detail", never to a decode failure. The sibling `<pid>.<sha>.key` files hold
/// per-process secrets and are never read.
struct RegistryEntry: Decodable, Sendable, Equatable, Identifiable {
    var id: Int { pid }
    let pid: Int
    let sessionId: String
    let cwd: String?
    let startedAt: Double?          // epoch ms
    let procStart: String?
    let version: String?
    let kind: String?               // "interactive" | "bg"
    let jobId: String?
    let name: String?
    let nameSource: String?         // "auto" (topic slug) | "derived" (folder + hash) | ...
    let status: String?             // busy | idle | shell | waiting | ...
    let statusUpdatedAt: Double?    // epoch ms
    let updatedAt: Double?          // epoch ms
    let waitingFor: String?
    /// Set (2.1.296) on an interactive terminal whose conversation moved into
    /// a background job; the job's own entry is the live one.
    let parkedJobId: String?

    enum CodingKeys: String, CodingKey {
        case pid, sessionId, cwd, startedAt, procStart, version, kind, jobId, name, nameSource
        case status, statusUpdatedAt, updatedAt, waitingFor, parkedJobId
    }

    init(pid: Int, sessionId: String, cwd: String? = nil, startedAt: Double? = nil,
         procStart: String? = nil, version: String? = nil, kind: String? = nil,
         jobId: String? = nil, name: String? = nil, nameSource: String? = nil, status: String? = nil,
         statusUpdatedAt: Double? = nil, updatedAt: Double? = nil, waitingFor: String? = nil,
         parkedJobId: String? = nil) {
        self.pid = pid
        self.sessionId = sessionId
        self.cwd = cwd
        self.startedAt = startedAt
        self.procStart = procStart
        self.version = version
        self.kind = kind
        self.jobId = jobId
        self.name = name
        self.nameSource = nameSource
        self.status = status
        self.statusUpdatedAt = statusUpdatedAt
        self.updatedAt = updatedAt
        self.waitingFor = waitingFor
        self.parkedJobId = parkedJobId
    }

    var isBackground: Bool { kind == "bg" }
    /// The terminal handed its conversation to a background job, so its
    /// session ended at the handoff even though the process stays alive.
    var isParked: Bool { !(parkedJobId ?? "").isEmpty }
    var statusDate: Date? { statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var startedDate: Date? { startedAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
    /// Last path component of the working directory, used as the terminal
    /// title needle. More precise than the decoded project name for worktrees.
    var cwdFolderName: String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }
}

enum FleetState: Equatable, Sendable, Hashable {
    case blockedOnPermission
    case waitingOnUser(reason: String)
    case working
    case idle
    case failed
    case done

    /// Attention order: what needs the user comes first.
    var sortRank: Int {
        switch self {
        case .blockedOnPermission: return 0
        case .waitingOnUser: return 1
        case .working: return 2
        case .idle: return 3
        case .failed: return 4
        case .done: return 5
        }
    }

    var label: String {
        switch self {
        case .blockedOnPermission: return "Blocked on permission"
        case .waitingOnUser: return "Waiting on you"
        case .working: return "Working"
        case .idle: return "Idle"
        case .failed: return "Failed"
        case .done: return "Done"
        }
    }

    var needsAttention: Bool { sortRank <= 1 }

    /// Stable identifier for filter pills (reasons vary per agent).
    var filterKey: String {
        switch self {
        case .blockedOnPermission: return "blocked"
        case .waitingOnUser: return "waiting"
        case .working: return "working"
        case .idle: return "idle"
        case .failed: return "failed"
        case .done: return "done"
        }
    }
}

/// The last hook event Claudoscope saw for a session, captured from the
/// Notification/Stop hook spool before the notification service drains it.
struct FleetHookEvent: Sendable, Equatable {
    enum Kind: Sendable, Equatable { case permissionPrompt, elicitation, genericBlock, yourTurn }
    let kind: Kind
    let message: String?
    let receivedAt: Date
    let cwd: String?
}

/// A registry entry that vanished while Claude Code reported it busy.
/// Cleared once the transcript moves past `at`.
struct RegistryExit: Sendable, Equatable {
    let entry: RegistryEntry
    let at: Date
}

/// One card on the Fleet board: a session joined with its live registry entry
/// (if the process is running) and its derived state.
struct FleetAgent: Identifiable, Sendable, Equatable {
    var id: String { summary.id }
    let summary: SessionSummary
    let registry: RegistryEntry?
    let state: FleetState
    /// When the current state began: registry statusUpdatedAt, hook receivedAt,
    /// or the transcript's last activity.
    let since: Date
    let isLive: Bool
    let isBackgroundJob: Bool
    let isBypass: Bool
    /// Why a `.failed` agent failed, when the board knows more than the
    /// transcript's error flag (a process that exited mid-turn).
    var failureReason: String? = nil
    /// Every subagent this session spawned, nested ones included. Their spend
    /// is the agent's spend, so cost figures fold them in.
    var subagents: [SessionSummary] = []

    var subagentCost: Double { subagents.reduce(0) { $0 + $1.estimatedCost } }
    var totalCost: Double { summary.estimatedCost + subagentCost }

    /// Billed cost on one LOCAL day ("YYYY-MM-DD"), subagents included.
    func cost(onDay key: String) -> Double {
        ([summary] + subagents).reduce(0) { total, s in
            total + s.dailyContributions.filter { $0.date == key }.reduce(0) { $0 + $1.estimatedCost }
        }
    }

    /// Terminal tab title needle: the registry cwd folder when live, else the
    /// decoded project folder name.
    var focusNeedle: String {
        registry?.cwdFolderName ?? decodeProjectName(summary.projectId)
    }

    /// The session name Claude Code shows. "derived" names are the project
    /// folder plus a hash, which repeats `projectName`, so only other sources
    /// (an auto topic slug, a user rename) are shown.
    var displayName: String? {
        guard let reg = registry, let name = reg.name, !name.isEmpty, reg.nameSource != "derived" else { return nil }
        return name
    }

    var projectName: String {
        summary.isCowork ? "Cowork" : decodeProjectName(summary.projectId)
    }

    /// What a card leads with: the name stored in the transcript, else the live
    /// registry name. The transcript comes first because it outlives the
    /// process: a card keeps its name when it moves from Working to Landed, and
    /// sessions without a registry entry (such as one run under another
    /// CLAUDE_CONFIG_DIR) still show theirs. Nil when the session has no name;
    /// cards then lead with the project.
    var sessionName: String? {
        if let name = summary.sessionName, !name.isEmpty { return name }
        return displayName
    }

    /// A card that leads with `sessionName` carries the project as a tag,
    /// unless the name already reads as the project.
    var showsProjectTag: Bool {
        guard let sessionName else { return false }
        return sessionName.caseInsensitiveCompare(projectName) != .orderedSame
    }

    /// The project tag's text: the tail of the folder name, so the tag stays
    /// short enough not to crowd out the session name.
    var projectTagLabel: String {
        Self.projectTagLabel(projectName)
    }

    static let projectTagMaxCharacters = 24

    static func projectTagLabel(_ project: String) -> String {
        guard project.count > projectTagMaxCharacters else { return project }
        return "…" + project.suffix(projectTagMaxCharacters - 1)
    }

    var branchLabel: String? {
        summary.worktreeBranch ?? summary.worktreeName ?? summary.gitBranch
    }

    var startedAt: Date {
        ISO8601.parse(summary.firstTimestamp) ?? registry?.startedDate ?? since
    }

    /// Lifetime average spend rate. Nil for sessions younger than five minutes,
    /// where one expensive first turn would read as an absurd hourly rate.
    func burnRatePerHour(now: Date) -> Double? {
        let end = isLive ? now : (ISO8601.parse(summary.lastTimestamp) ?? now)
        let hours = end.timeIntervalSince(startedAt) / 3600
        guard hours >= 5.0 / 60, totalCost > 0 else { return nil }
        return totalCost / hours
    }

    /// When the prompt cache written by the latest turn goes cold.
    func cacheExpiry() -> Date? {
        guard let turn = summary.latestTurn, let ttl = turn.cacheTTLSeconds,
              let last = turn.turnTimestamp.flatMap(ISO8601.parse) else { return nil }
        return last.addingTimeInterval(TimeInterval(ttl))
    }

    func isCacheAboutToExpire(now: Date, within: TimeInterval = FleetStateEngine.cacheExpiryWarning) -> Bool {
        guard let expiry = cacheExpiry() else { return false }
        return expiry > now && expiry <= now.addingTimeInterval(within)
    }

    func hasWaitedLong(now: Date) -> Bool {
        state.needsAttention && now.timeIntervalSince(since) >= FleetStateEngine.longWait
    }

    /// A waiting agent that has waited long or is about to lose its cache.
    func isEscalated(now: Date) -> Bool {
        state.needsAttention && (hasWaitedLong(now: now) || isCacheAboutToExpire(now: now))
    }

    /// Shell line that resumes this session, `cd`-ing into the checkout first
    /// when the path is known.
    func resumeCommand(projectPath: String?) -> String {
        let resume = "claude --resume \(summary.id)"
        guard let projectPath, !projectPath.isEmpty else { return resume }
        return "cd \(Self.shellSingleQuoted(projectPath)) && \(resume)"
    }

    static func shellSingleQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Share of prompt tokens served from cache.
    var cacheHitRate: Double? {
        let prompt = summary.totalInputTokens + summary.totalCacheReadTokens + summary.totalCacheCreationTokens
        guard prompt > 0 else { return nil }
        return Double(summary.totalCacheReadTokens) / Double(prompt)
    }
}

/// A one-shot request from outside the dashboard window (popover, hotkey,
/// notification tap) to select a session. Consumed next to `requestedRail`.
struct RequestedSelection: Equatable, Sendable {
    let projectId: String
    let sessionId: String
    /// Session tab to open: "chat", "chat:blocked" or "files".
    var tab: String? = nil
}

/// A one-shot request to open a tab of a specific session's detail view.
/// Keyed by session so the previously selected session, which renders for a
/// moment while the target loads, cannot consume it.
struct RequestedSessionTab: Equatable, Sendable {
    let sessionId: String
    let tab: String
}
