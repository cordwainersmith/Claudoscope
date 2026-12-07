import Foundation

// MARK: - Parsed Session (full detail)

struct ParsedSession: Sendable {
    let id: String
    let projectId: String
    let slug: String?
    let records: [ParsedRecordRaw]
    let toolResultMap: [String: ToolResultEntry]
    let metadata: SessionMetadata
    let parentSessionId: String?
    let isSubagent: Bool
    /// uuids of records a continued session's file copied in from its parent
    /// transcript. They render in the chat but belong to the parent, so views
    /// that compute this session's own figures skip them.
    let copiedRecordUUIDs: Set<String>

    init(id: String, projectId: String, slug: String?, records: [ParsedRecordRaw], toolResultMap: [String: ToolResultEntry], metadata: SessionMetadata, parentSessionId: String?, isSubagent: Bool = false, copiedRecordUUIDs: Set<String> = []) {
        self.id = id
        self.projectId = projectId
        self.slug = slug
        self.records = records
        self.toolResultMap = toolResultMap
        self.metadata = metadata
        self.parentSessionId = parentSessionId
        self.isSubagent = isSubagent
        self.copiedRecordUUIDs = copiedRecordUUIDs
    }

    /// Whether `record` is one of the parent's copies.
    func isCopiedFromParent(_ record: ParsedRecordRaw) -> Bool {
        record.uuid.map(copiedRecordUUIDs.contains) ?? false
    }

    /// `records` without the parent's copies.
    var ownRecords: [ParsedRecordRaw] {
        copiedRecordUUIDs.isEmpty ? records : records.filter { !isCopiedFromParent($0) }
    }
}

struct ToolResultEntry: Sendable {
    let content: String
    let isError: Bool
    let timestamp: String?
    var toolDenialKind: String? = nil
    var permissionDecision: PermissionDecisionRaw? = nil
}

// MARK: - Session Metadata

struct SessionMetadata: Sendable {
    let firstTimestamp: String
    let lastTimestamp: String
    let messageCount: Int
    let userMessageCount: Int
    let assistantMessageCount: Int
    let totalInputTokens: Int
    let totalOutputTokens: Int
    let totalCacheReadTokens: Int
    let totalCacheCreationTokens: Int
    let models: [String]
    let compactionCount: Int
    let turnDurations: [TurnDuration]
    let effortDistribution: EffortDistribution
    let maxIdleGapSeconds: Double
    let idleGapAfterTimestamp: String?
    let compactionEvents: [CompactionEvent]
    let parallelToolGroups: [ParallelToolGroup]
    let errorDetails: [SessionErrorDetail]
}

// MARK: - Session Summary (lightweight for sidebar)

struct SessionSummary: Identifiable, Sendable, Codable, Equatable {
    let id: String
    let projectId: String
    let slug: String?
    let title: String
    let firstTimestamp: String
    let lastTimestamp: String
    let messageCount: Int
    let primaryModel: String?
    let totalInputTokens: Int
    let totalOutputTokens: Int
    let totalCacheReadTokens: Int
    let totalCacheCreationTokens: Int
    let totalCacheCreation5mTokens: Int
    let totalCacheCreation1hTokens: Int
    let compactionCount: Int
    let estimatedCost: Double
    let hasError: Bool
    let modelBreakdown: [ModelTokenBreakdown]
    let toolCallCount: Int
    let observability: SessionObservability
    let isSubagent: Bool
    /// True for summaries synthesized from Cowork (Claude desktop) sessions.
    /// They feed the menu bar popover only and must never enter the CLI
    /// project index or Analytics (Cowork cost is added there separately).
    let isCowork: Bool
    /// Per-day breakdown of billed cost/tokens, keyed by the LOCAL calendar day
    /// each billable message landed on. Summing these reproduces the lump fields
    /// above; date-windowed analytics sum only the in-range days so a `/resume`d
    /// session's earlier-day spend is not counted under "today".
    let dailyContributions: [DailyContribution]
    /// Subagent linkage (subagent files only): this file's bare agent id and the
    /// bare ids of subagents it spawned (via toolUseResult.agentId).
    let agentId: String?
    let spawnedAgentIds: [String]
    /// Provenance stamped by Claude Code: the worktree a `--worktree` or `/fork`
    /// session ran in, and the PR or GitLab MR it opened. Nil for an ordinary
    /// session in the project checkout. Defaulted so the memberwise init stays
    /// source-compatible with every existing call site.
    var worktreeName: String? = nil
    var worktreeBranch: String? = nil
    var prNumber: Int? = nil
    var prUrl: String? = nil
    /// Aggregated hook runtime extracted from hook_success attachment records
    /// and stop_hook_summary system records. Nil when the session ran no hooks
    /// or the cached blob predates parserVersion 7.
    var hookRunStats: HookRunStats? = nil
    /// Subagent files only: the agent type Claude Code attributed the whole
    /// file to ("Explore", "Plan", "general-purpose"). One value per subagent
    /// file, so a scalar rather than a breakdown. Nil for main sessions.
    var attributionAgent: String? = nil
    /// Claude Code's session classification; "bg" for a background session.
    /// Nil for an ordinary interactive session.
    var sessionKind: String? = nil
    /// Un-windowed rollups of the per-day attribution arrays, for the config
    /// rails and session detail. Date-windowed analytics must fold
    /// `dailyContributions` instead, not these.
    ///
    /// Optional, not a defaulted array: Swift's synthesized Codable ignores
    /// property defaults and throws on a missing key, so a non-optional here
    /// would turn every pre-parserVersion-8 blob into a cache miss. Nil means
    /// "no attribution data in this blob"; [] means "parsed, nothing tagged".
    var skillBreakdown: [SkillAttribution]? = nil
    var mcpBreakdown: [McpAttribution]? = nil
    /// Nil for blobs cached before parserVersion 13.
    var pluginBreakdown: [PluginAttribution]? = nil
    /// Permission mode provenance for the Fleet view. `everBypassedPermissions`
    /// is true if any record in the file ran under bypassPermissions (the mark
    /// sticks for the session's whole life); `lastPermissionMode` is the most
    /// recent mode seen. `gitBranch` is the last branch stamped on a human
    /// prompt. Nil only for blobs cached before parserVersion 9.
    var everBypassedPermissions: Bool? = nil
    var lastPermissionMode: String? = nil
    var gitBranch: String? = nil
    /// The session's most recent billed turn and tool call, for the Fleet
    /// board's context gauge and "last action" line. Nil for blobs cached
    /// before parserVersion 10 or sessions with no assistant turns.
    var latestTurn: LatestTurn? = nil
    /// Tool calls the user or a permission rule refused, and distinct files the
    /// session edited (results carrying a structuredPatch). Nil for blobs cached
    /// before parserVersion 12.
    var blockedActionCount: Int? = nil
    var changedFileCount: Int? = nil
    /// A conversation handed off to a background job: on the parent, the job's
    /// session id from its `continued-in` record; on the job, the parent whose
    /// copied records were left out of its figures. Nil for every other session.
    var continuedInSessionId: String? = nil
    var continuedFromSessionId: String? = nil
    /// Billed turns where the model that answered differs from the one the
    /// client asked for (`requestedModel`), e.g. the automatic retry on another
    /// model after a flagged message. Nil when there were none.
    var modelFallbacks: [ModelFallback]? = nil
    /// The name the session goes by: a `/rename` or Claude Code's generated
    /// `ai-title`. Unlike `title` it never falls back to the slug or the first
    /// prompt, so it is nil when the session has no name. Nil for blobs cached
    /// before parserVersion 18.
    var sessionName: String? = nil

    init(
        id: String,
        projectId: String,
        slug: String?,
        title: String,
        firstTimestamp: String,
        lastTimestamp: String,
        messageCount: Int,
        primaryModel: String?,
        totalInputTokens: Int,
        totalOutputTokens: Int,
        totalCacheReadTokens: Int,
        totalCacheCreationTokens: Int,
        totalCacheCreation5mTokens: Int,
        totalCacheCreation1hTokens: Int,
        compactionCount: Int,
        estimatedCost: Double,
        hasError: Bool,
        modelBreakdown: [ModelTokenBreakdown],
        toolCallCount: Int,
        observability: SessionObservability,
        isSubagent: Bool,
        dailyContributions: [DailyContribution],
        isCowork: Bool = false,
        agentId: String? = nil,
        spawnedAgentIds: [String] = [],
        worktreeName: String? = nil,
        worktreeBranch: String? = nil,
        prNumber: Int? = nil,
        prUrl: String? = nil,
        hookRunStats: HookRunStats? = nil,
        attributionAgent: String? = nil,
        sessionKind: String? = nil,
        skillBreakdown: [SkillAttribution]? = nil,
        mcpBreakdown: [McpAttribution]? = nil,
        pluginBreakdown: [PluginAttribution]? = nil,
        everBypassedPermissions: Bool? = nil,
        lastPermissionMode: String? = nil,
        gitBranch: String? = nil,
        latestTurn: LatestTurn? = nil,
        blockedActionCount: Int? = nil,
        changedFileCount: Int? = nil,
        continuedInSessionId: String? = nil,
        continuedFromSessionId: String? = nil,
        modelFallbacks: [ModelFallback]? = nil,
        sessionName: String? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.slug = slug
        self.title = title
        self.firstTimestamp = firstTimestamp
        self.lastTimestamp = lastTimestamp
        self.messageCount = messageCount
        self.primaryModel = primaryModel
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.totalCacheReadTokens = totalCacheReadTokens
        self.totalCacheCreationTokens = totalCacheCreationTokens
        self.totalCacheCreation5mTokens = totalCacheCreation5mTokens
        self.totalCacheCreation1hTokens = totalCacheCreation1hTokens
        self.compactionCount = compactionCount
        self.estimatedCost = estimatedCost
        self.hasError = hasError
        self.modelBreakdown = modelBreakdown
        self.toolCallCount = toolCallCount
        self.observability = observability
        self.isSubagent = isSubagent
        self.dailyContributions = dailyContributions
        self.isCowork = isCowork
        self.agentId = agentId
        self.spawnedAgentIds = spawnedAgentIds
        self.worktreeName = worktreeName
        self.worktreeBranch = worktreeBranch
        self.prNumber = prNumber
        self.prUrl = prUrl
        self.hookRunStats = hookRunStats
        self.attributionAgent = attributionAgent
        self.sessionKind = sessionKind
        self.skillBreakdown = skillBreakdown
        self.mcpBreakdown = mcpBreakdown
        self.pluginBreakdown = pluginBreakdown
        self.everBypassedPermissions = everBypassedPermissions
        self.lastPermissionMode = lastPermissionMode
        self.gitBranch = gitBranch
        self.latestTurn = latestTurn
        self.blockedActionCount = blockedActionCount
        self.changedFileCount = changedFileCount
        self.continuedInSessionId = continuedInSessionId
        self.continuedFromSessionId = continuedFromSessionId
        self.modelFallbacks = modelFallbacks
        self.sessionName = sessionName
    }
}

/// One requested-to-served model pair and how many billed turns took it. Ids
/// are canonical (`canonicalModelId`).
struct ModelFallback: Sendable, Codable, Equatable {
    let requested: String
    let served: String
    let count: Int
}

struct LatestTurn: Sendable, Codable, Equatable {
    /// input + cache_read + cache_creation of the last billed assistant turn:
    /// the whole prompt the model read, i.e. current context occupancy.
    var contextTokens: Int?
    var contextWindowTokens: Int?
    var toolName: String?
    /// Shortened target: a file's last path component, or a command's first line.
    var toolTarget: String?
    var toolTimestamp: String?
    /// When the last billed turn landed and how long its prompt cache lives
    /// (300 or 3600 seconds, from the tier the session last wrote to).
    var turnTimestamp: String?
    var cacheTTLSeconds: Int?
    /// The user's most recent prompt (type:"last-prompt"), capped for the cache.
    var lastPrompt: String?

    var contextUtilization: Double? {
        guard let used = contextTokens, let window = contextWindowTokens, window > 0 else { return nil }
        return Double(used) / Double(window)
    }
}

struct ModelTokenBreakdown: Sendable, Codable, Equatable {
    let model: String           // model family: "opus", "sonnet", "haiku"
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let estimatedCost: Double
    let turnCount: Int
}

/// Per-family cost/tokens billed on a single calendar day. Lives inside a
/// `DailyContribution`, so the family rollups stay date-accurate under a window.
struct ModelDayCost: Sendable, Codable, Equatable {
    let model: String           // model family: "opus", "sonnet", "haiku"
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let estimatedCost: Double
    let turnCount: Int
}

/// Cost billed on records Claude Code tagged with `attributionSkill`.
///
/// A PARTIAL partition: only about a tenth of billed records carry any
/// attribution tag, so `sum(estimatedCost)` is always <= the enclosing total and
/// the remainder is unattributed. Never render these rows without showing that
/// remainder, and never normalize them to 100%.
struct SkillAttribution: Sendable, Codable, Equatable, Identifiable {
    var id: String { skill }
    /// The raw tag. Comes in two forms — bare ("dataviz") and plugin-qualified
    /// ("frontend-design:frontend-design") — and the same skill can appear in
    /// both, so any join against installed skills needs a normalizer.
    let skill: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let estimatedCost: Double
    let turnCount: Int
}

/// Cost billed on records tagged with `attributionMcpServer` + `attributionMcpTool`.
/// Claude Code tags the turns downstream of an MCP tool result, so this measures
/// spend while that tool's result was driving the turn, not just the call itself.
///
/// Server and tool stay separate fields: the MCPs rail joins on server, the
/// analytics table displays both.
///
/// Independent of `SkillAttribution`, not a sibling slice of it: a single record
/// can carry both tags, so the two sums can together exceed the day's cost.
struct McpAttribution: Sendable, Codable, Equatable, Identifiable {
    var id: String { server + "/" + tool }
    let server: String
    let tool: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let estimatedCost: Double
    let turnCount: Int
}

/// Cost billed on records Claude Code tagged with `attributionPlugin`.
///
/// A PARTIAL partition, exactly like `SkillAttribution`: most billed records
/// carry no plugin tag, so `sum(estimatedCost)` is <= the enclosing total and
/// the remainder is unattributed. Never render these rows without showing that
/// remainder, and never normalize them to 100%. Independent of the skill and
/// MCP partitions: one record can carry a plugin tag and a skill tag.
struct PluginAttribution: Sendable, Codable, Equatable, Identifiable {
    var id: String { plugin }
    let plugin: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let estimatedCost: Double
    let turnCount: Int
}

/// One calendar day's worth of billed activity for a session. `date` is the
/// LOCAL day (YYYY-MM-DD) the messages landed on, fixed at parse time.
struct DailyContribution: Sendable, Codable, Equatable {
    let date: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheCreationTokens: Int
    let cacheCreation5mTokens: Int
    let cacheCreation1hTokens: Int
    let estimatedCost: Double
    let modelBreakdown: [ModelDayCost]
    /// Partial attribution partitions for this day. Optional rather than a
    /// defaulted array because synthesized Codable ignores property defaults:
    /// a non-optional would break decoding of every pre-v8 blob.
    var skillBreakdown: [SkillAttribution]? = nil
    var mcpBreakdown: [McpAttribution]? = nil
    var pluginBreakdown: [PluginAttribution]? = nil
    /// Billed turns per effort level on this day. A total partition: every
    /// billed turn lands in exactly one level.
    var effortBreakdown: [EffortDayCost]? = nil
    /// Approvals and refusals of tool calls on this day.
    var permissionStats: PermissionStats? = nil

    /// A day that exists only because a tool call was approved or refused on
    /// it (e.g. just after midnight, before the next billed turn). Analytics
    /// keeps these out of session, message and cost aggregation.
    var isPermissionOnly: Bool {
        permissionStats != nil && estimatedCost == 0 && inputTokens == 0 && outputTokens == 0
            && cacheReadTokens == 0 && cacheCreationTokens == 0 && modelBreakdown.isEmpty
    }
}

struct EffortDayCost: Sendable, Codable, Equatable {
    let level: EffortLevel
    let turnCount: Int
    let estimatedCost: Double
    let thinkingDurationMs: Int
    /// Turns whose level was inferred because the record predates the field.
    let estimatedTurnCount: Int
}

/// Counts of tool-call permission decisions. `decisions` is keyed
/// "decision|source|reasonType" (reasonType "-" when absent) so a value Claude
/// Code adds later is kept rather than dropped; labels are applied at display.
struct PermissionStats: Sendable, Codable, Equatable {
    var decisions: [String: Int] = [:]
    var circuitBreakers: [String: Int] = [:]
    var denyRuleSources: [String: Int] = [:]
    var sandboxed = 0
    var unsandboxed = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        decisions = try c.decodeIfPresent([String: Int].self, forKey: .decisions) ?? [:]
        circuitBreakers = try c.decodeIfPresent([String: Int].self, forKey: .circuitBreakers) ?? [:]
        denyRuleSources = try c.decodeIfPresent([String: Int].self, forKey: .denyRuleSources) ?? [:]
        sandboxed = try c.decodeIfPresent(Int.self, forKey: .sandboxed) ?? 0
        unsandboxed = try c.decodeIfPresent(Int.self, forKey: .unsandboxed) ?? 0
    }

    static func key(decision: String?, source: String?, reasonType: String?) -> String {
        "\(decision ?? "-")|\(source ?? "-")|\(reasonType ?? "-")"
    }

    mutating func record(_ d: PermissionDecisionRaw, sandboxed isSandboxed: Bool?) {
        decisions[Self.key(decision: d.decision, source: d.source, reasonType: d.reasonType), default: 0] += 1
        if d.isReject {
            if let breaker = d.circuitBreaker, !breaker.isEmpty { circuitBreakers[breaker, default: 0] += 1 }
            if let rule = d.ruleSource, !rule.isEmpty { denyRuleSources[rule, default: 0] += 1 }
        }
        switch isSandboxed {
        case true?: sandboxed += 1
        case false?: unsandboxed += 1
        case nil: break
        }
    }

    mutating func merge(_ other: PermissionStats) {
        decisions.merge(other.decisions, uniquingKeysWith: +)
        circuitBreakers.merge(other.circuitBreakers, uniquingKeysWith: +)
        denyRuleSources.merge(other.denyRuleSources, uniquingKeysWith: +)
        sandboxed += other.sandboxed
        unsandboxed += other.unsandboxed
    }
}
