import Foundation

/// Per-day accumulators used while parsing a session's billed messages. Mutable
/// structs held in a `[localDay: DayAcc]` map; the parser derives the immutable
/// `DailyContribution`s and the lump totals from them at the end, so there is a
/// single source of truth and the two can never disagree.
private struct ModelDayAcc {
    var inputTokens = 0
    var outputTokens = 0
    var cacheReadTokens = 0
    var estimatedCost = 0.0
    var turnCount = 0
}

/// Key for the per-day MCP accumulator. A struct rather than a joined
/// "server/tool" string so consumers never have to re-split it: the MCPs rail
/// joins on server alone, the analytics table shows both parts.
private struct McpKey: Hashable {
    let server: String
    let tool: String
}

/// Counters for one attribution key on one day. Same five fields as
/// `ModelDayAcc`, kept separate because attribution is a partial partition
/// while the model breakdown is a total one.
private struct AttrAcc {
    var inputTokens = 0
    var outputTokens = 0
    var cacheReadTokens = 0
    var estimatedCost = 0.0
    var turnCount = 0
}

private struct DayAcc {
    var inputTokens = 0
    var outputTokens = 0
    var cacheReadTokens = 0
    var cacheCreationTokens = 0
    var cacheCreation5mTokens = 0
    var cacheCreation1hTokens = 0
    var estimatedCost = 0.0
    var model: [String: ModelDayAcc] = [:]
    /// Partial partitions. A record can carry a skill tag, an MCP tag, both, or
    /// neither, so these accumulate independently of each other and neither
    /// sums to `estimatedCost`.
    var skill: [String: AttrAcc] = [:]
    var mcp: [McpKey: AttrAcc] = [:]
    var plugin: [String: AttrAcc] = [:]
    /// Total partition of billed turns by effort level.
    var effort: [EffortLevel: EffortAcc] = [:]
    var permission: PermissionStats?
}

private struct EffortAcc {
    var turnCount = 0
    var estimatedCost = 0.0
    var thinkingDurationMs = 0
    var estimatedTurnCount = 0
}

/// Stream-parses Claude Code JSONL session files.
/// Port of server/services/session-parser.ts
actor SessionParser {
    /// Version stamp for the persistent summary cache (SessionSummaryStore).
    /// Cached SessionSummary blobs are valid only while this matches the value
    /// stored in the cache's meta table; a mismatch wipes the cache and
    /// reparses everything on next launch. BUMP THIS when any of the following
    /// change, or users silently keep stale numbers:
    ///  (a) parse/billing/dedup logic (orphan billing, sidechain handling,
    ///      context-fork stripping, usage accumulation, stop_reason handling)
    ///  (b) any field on SessionSummary or its nested types (an added field
    ///      makes old blobs undecodable, which degrades into a silent full
    ///      reparse; the bump makes the wipe explicit)
    ///  (c) getModelFamily detection regexes (they steer pricing lookup)
    /// Pricing rate-table edits do NOT need a bump: rates are hashed into the
    /// cache's pricing key, as are the dated-rate windows. See
    /// docs/sqlite-persistence-roadmap.md, section 9.
    /// 9: SessionSummary gained everBypassedPermissions / lastPermissionMode /
    ///    gitBranch (Fleet view).
    /// 10: SessionSummary gained latestTurn (Fleet context gauge, last action).
    /// 11: LatestTurn gained turnTimestamp / cacheTTLSeconds / lastPrompt.
    /// 12: blockedActionCount / changedFileCount; bare-string toolUseResult
    ///     records decode instead of dropping the line.
    /// 13: denial markers + toolDenialKind in blocked counts, attributionPlugin
    ///     cost partition.
    /// 14: prompt-length pricing tier (Haiku 5.5 over 100K tokens) and the
    ///     Sonnet 5.5 / Mythos 5.1 rate splits.
    /// 15: a continued session's copies of its parent transcript are left out
    ///     of its figures; continuedInSessionId / continuedFromSessionId.
    /// 16: api-request* lines skipped; recorded effort; model fallbacks;
    ///     permission decisions.
    /// 17: permission-stats keys fall back to the reasonCode prefix; REPL
    ///     (Code Mode) code as a lite tool target.
    /// 18: sessionName (rename or ai-title, no slug / first-prompt fallback).
    /// 19: messageCount counts user and assistant turns only, not every
    ///     transcript line (bookkeeping records roughly doubled it).
    static let parserVersion: Int = 19

    /// A user or assistant turn, as "N msgs" counts them. Bookkeeping records
    /// (queue operations, modes, cost state, file-history snapshots, system
    /// lines) and compact summaries are not messages.
    static func isConversationMessage(_ raw: ParsedRecordRaw) -> Bool {
        (raw.type == .user || raw.type == .assistant)
            && raw.isCompactSummary != true
            && raw.isVisibleInTranscriptOnly != true
    }

    /// Request-log records (`api-request`, `api-request-shape`,
    /// `api-request-blob`, Claude Code 2.1.300+) describe what was sent to the
    /// API, not the conversation. Decoding them as transcript records inflated
    /// message counts and moved timestamps, and the blob lines can be large, so
    /// every parse loop drops them before JSON decoding. Claude Code writes
    /// `type` as the first key of these records.
    static func isRequestLogLine<S: StringProtocol>(_ line: S) -> Bool {
        line.hasPrefix("{\"type\":\"api-request")
    }

    private let liteDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.userInfo[.decodeMode] = DecodeMode.lite
        return d
    }()
    private let fullDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.userInfo[.decodeMode] = DecodeMode.full
        return d
    }()

    /// Cache of a parent transcript's billable assistant `message.id`s, keyed by
    /// the parent file path and validated by mtime. Used to strip parent-replayed
    /// records out of context-forking subagent files (auto-compact / aside) so
    /// their copied usage blocks aren't billed twice.
    private var parentMsgIdCache: [String: (mtime: Date, ids: Set<String>)] = [:]
    private static let parentMsgIdCacheLimit = 16

    /// Every record uuid of a continued session's parent transcript, keyed by
    /// path and validated by mtime. See `continuationParentUUIDs`.
    private var continuationUUIDCache: [String: (mtime: Date, uuids: Set<String>)] = [:]
    private static let continuationUUIDCacheLimit = 16

    /// Collects every `message.id` whose record carries `stop_reason`, used to
    /// distinguish ordinary streaming intermediates (dropped because the
    /// stop_reason record carries cumulative usage) from "orphan" records
    /// whose stream never produced a stop_reason record (aborted streams,
    /// transcript truncation, crashes). Anthropic still bills orphan calls,
    /// so we count one record per orphan msg.id.
    ///
    /// The set is now derived from an in-memory list of records: `parse` and
    /// `parseMetadata` stream the file once into a buffer, then call this.
    /// Previously this re-read the entire file from disk, doubling I/O.
    private func collectStopReasonMessageIds(_ records: [ParsedRecordRaw]) -> Set<String> {
        var ids = Set<String>()
        for raw in records {
            if raw.type == .assistant,
               let msg = raw.message,
               msg.stopReason != nil,
               let id = msg.id {
                ids.insert(id)
            }
        }
        return ids
    }

    /// For each orphan msg.id (no stop_reason record anywhere in the file),
    /// pick the index of the record carrying the LARGEST cumulative usage.
    /// Aborted streams persist several intermediates sharing one msg.id with
    /// growing usage; the final, largest record is the one Anthropic billed.
    /// Records without a msg.id never enter the map, so they stay billed
    /// individually by the existing per-record path. Ties resolve to the LAST
    /// occurrence (`>=`), matching the stream's final write.
    private func selectOrphanBillingIndices(
        _ records: [ParsedRecordRaw],
        stopReasonMsgIds: Set<String>
    ) -> [String: Int] {
        var chosen: [String: Int] = [:]
        var bestTotal: [String: Int] = [:]
        for (idx, raw) in records.enumerated() {
            guard raw.type == .assistant,
                  let msg = raw.message,
                  let id = msg.id,
                  !stopReasonMsgIds.contains(id),
                  let usage = msg.usage else { continue }
            let total = (usage.inputTokens ?? 0) + (usage.outputTokens ?? 0)
                + (usage.cacheReadInputTokens ?? 0) + (usage.cacheCreationInputTokens ?? 0)
            if let prev = bestTotal[id], total < prev { continue }
            bestTotal[id] = total
            chosen[id] = idx
        }
        return chosen
    }

    /// Context-forking subagent transcripts (auto-compact, aside questions)
    /// replay the parent's history verbatim — same msg.ids, same usage blocks —
    /// before issuing their one genuinely new API call. Ordinary `agent-<hash>`
    /// subagents do not, so the prefix gate is deliberately narrow.
    /// Internal (not private): the summary cache fingerprints these files with
    /// their parent's stat as well, and must use the exact same gate.
    static func isContextForkFilename(_ fileName: String) -> Bool {
        fileName.hasPrefix("agent-acompact-") || fileName.hasPrefix("agent-aside_question-")
    }

    /// True for a context-forking subagent file in its canonical location
    /// (`.../subagents/agent-acompact-*` or `agent-aside_question-*`). The
    /// cache fingerprints these files with their parent transcript's stat as
    /// well; this is the shared gate for that decision.
    static func isContextForkSubagentFile(_ url: URL) -> Bool {
        url.deletingLastPathComponent().lastPathComponent == "subagents"
            && isContextForkFilename(url.lastPathComponent)
    }

    /// Parent transcript URL for a subagent file at
    /// `<project>/<parentUuid>/subagents/<sub>.jsonl`: the parent lives at
    /// `<project>/<parentUuid>.jsonl`. Shared with the scanner's cache
    /// fingerprinting so the two can never disagree on the parent path.
    static func parentTranscriptURL(forSubagentFile url: URL) -> URL {
        url.deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathExtension("jsonl")
    }

    /// Billable assistant msg.ids of the parent transcript for a subagent file
    /// at `<project>/<parentUuid>/subagents/<sub>.jsonl`. The parent lives at
    /// `<project>/<parentUuid>.jsonl`. Synchronous on purpose: the actor's
    /// reentrancy safety depends on no `await` between the dedup decision and
    /// the seen-id inserts in the billing loops.
    private func parentAssistantMessageIds(forSubagentFileAt url: URL) -> Set<String> {
        let parentURL = Self.parentTranscriptURL(forSubagentFile: url)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: parentURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            // Parent missing or unreadable: don't cache, so a parent that
            // appears later (or is rewritten) is picked up on the next parse.
            return []
        }
        if let cached = parentMsgIdCache[parentURL.path], cached.mtime == mtime {
            return cached.ids
        }
        guard let handle = FileHandle(forReadingAtPath: parentURL.path) else { return [] }
        defer { handle.closeFile() }
        var ids = Set<String>()
        for line in StreamingLineReader(fileHandle: handle) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || Self.isRequestLogLine(trimmed) { continue }
            guard let data = trimmed.data(using: .utf8),
                  let raw = try? liteDecoder.decode(ParsedRecordRaw.self, from: data) else { continue }
            if raw.type == .assistant, let msg = raw.message, msg.usage != nil, let id = msg.id {
                ids.insert(id)
            }
        }
        if parentMsgIdCache.count >= Self.parentMsgIdCacheLimit { parentMsgIdCache.removeAll() }
        parentMsgIdCache[parentURL.path] = (mtime, ids)
        return ids
    }

    /// Record uuids of the transcript a continued session was handed off from.
    /// When a conversation moves into a background job (2.1.296), the job's file
    /// carries a copy of the parent's records: same uuids, `sessionId`
    /// rewritten to the job's, so the continuation skip in `parse` and
    /// `parseMetadata` (which matches the parent's sessionId) can't see them.
    /// Nil when there is no usable parent (none given, the file itself, or
    /// unreadable), in which case nothing counts as copied. Synchronous for the
    /// same reentrancy reason as `parentAssistantMessageIds`.
    private func continuationParentUUIDs(_ parent: URL?, for url: URL) -> Set<String>? {
        guard let parent, parent.standardizedFileURL != url.standardizedFileURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: parent.path),
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        if let cached = continuationUUIDCache[parent.path], cached.mtime == mtime {
            return cached.uuids
        }
        guard let handle = FileHandle(forReadingAtPath: parent.path) else { return nil }
        defer { handle.closeFile() }
        var uuids = Set<String>()
        for line in StreamingLineReader(fileHandle: handle) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || Self.isRequestLogLine(trimmed) { continue }
            guard let data = trimmed.data(using: .utf8),
                  let uuid = (try? liteDecoder.decode(ParsedRecordRaw.self, from: data))?.uuid else { continue }
            uuids.insert(uuid)
        }
        if continuationUUIDCache.count >= Self.continuationUUIDCacheLimit { continuationUUIDCache.removeAll() }
        continuationUUIDCache[parent.path] = (mtime, uuids)
        return uuids
    }

    /// Full parse of a JSONL session file into a ParsedSession. A continued
    /// session passes its parent transcript as `continuationParent`.
    func parse(url: URL, sessionId: String, continuationParent: URL? = nil) throws -> ParsedSession {
        guard let fileHandle = FileHandle(forReadingAtPath: url.path) else {
            throw SessionParserError.fileNotFound
        }
        defer { fileHandle.closeFile() }

        var records: [ParsedRecordRaw] = []
        var toolResultMap: [String: ToolResultEntry] = [:]
        var modelsSet = Set<String>()

        var firstTimestamp = ""
        var lastTimestamp = ""
        var userMessageCount = 0
        var assistantMessageCount = 0
        var totalInputTokens = 0
        var totalOutputTokens = 0
        var totalCacheReadTokens = 0
        var totalCacheCreationTokens = 0
        var compactionCount = 0
        var parentSessionId: String?
        var slug: String?
        var isFirstRecord = true
        var projectId = ""
        var seenMessageIds = Set<String>()
        let isSubagentFile = url.deletingLastPathComponent().lastPathComponent == "subagents"

        // Phase 1: stream-decode the file once into a buffer. No filtering here
        // so phase 2's stop-reason set sees the exact same records the legacy
        // two-pass version did.
        var bufferedRecords: [ParsedRecordRaw] = []
        for line in StreamingLineReader(fileHandle: fileHandle) {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || Self.isRequestLogLine(trimmed) { continue }
            guard let lineData = trimmed.data(using: .utf8) else { continue }
            guard let raw = try? fullDecoder.decode(ParsedRecordRaw.self, from: lineData) else {
                continue
            }
            bufferedRecords.append(raw)
        }

        // Phase 2: derive stop-reason set from the buffer (was a separate disk pass).
        let stopReasonMsgIds = collectStopReasonMessageIds(bufferedRecords)
        // Orphan streams (no stop_reason) bill at the max-usage record per msg.id.
        let orphanChosenIndex = selectOrphanBillingIndices(bufferedRecords, stopReasonMsgIds: stopReasonMsgIds)
        // Context-forking subagent files replay the parent's billable msg.ids;
        // exclude those copies from totals (transcript rendering still keeps them).
        let parentReplayMsgIds: Set<String> =
            (isSubagentFile && Self.isContextForkFilename(url.lastPathComponent))
            ? parentAssistantMessageIds(forSubagentFileAt: url) : []
        // A continued session's copies of its parent stay in `records` for the
        // chat but are left out of every figure below.
        let copiedFromParent = continuationParentUUIDs(continuationParent, for: url) ?? []
        var copiedInRecords = Set<String>()

        // Phase 3: replay the buffered records using the original accumulation logic.
        for (idx, record) in bufferedRecords.enumerated() {
            try Task.checkCancellation()

            // Subagent (sidechain) files carry the parent's sessionId on every record by
            // design, which would make the continuation parent-skip branch drop every
            // billable turn. Detect via the per-record isSidechain flag (CLI writes this
            // since Claude Code 2.1.81) with a path-based fallback for older records.
            let isSidechain = record.isSidechain == true || isSubagentFile

            if isFirstRecord {
                isFirstRecord = false
                if !isSidechain, let recSessionId = record.sessionId, recSessionId != sessionId {
                    parentSessionId = recSessionId
                }
            }
            if !isSidechain, let parentId = parentSessionId, record.sessionId == parentId {
                continue
            }

            // Skip compact summaries, progress, transcript-only
            if record.isCompactSummary == true { continue }
            if record.type == .progress { continue }
            if record.isVisibleInTranscriptOnly == true { continue }

            let isOwn = !(record.uuid.map(copiedFromParent.contains) ?? false)
            if !isOwn, let uuid = record.uuid { copiedInRecords.insert(uuid) }

            // Capture slug — keep the latest non-empty one. Claude Code rewrites the
            // random initial slug to a meaningful one as work progresses (or when the
            // user runs /rename), so the last record wins.
            if isOwn, let s = record.slug, !s.isEmpty {
                slug = s
            }

            // Track timestamps
            if isOwn, let ts = record.timestamp {
                if firstTimestamp.isEmpty { firstTimestamp = ts }
                lastTimestamp = ts
            }

            if isOwn, record.type == .user {
                userMessageCount += 1
            }

            if isOwn, record.type == .assistant {
                assistantMessageCount += 1

                // Bill the record if (a) it has stop_reason (the normal final
                // record of a completed stream) or (b) it's an orphan — its
                // msg.id never produces a stop_reason record anywhere in the
                // file (aborted stream, truncated transcript). msg.id dedup
                // below ensures only the first orphan per msg.id is counted.
                let msgId = record.message?.id
                let isOrphan = msgId.map { !stopReasonMsgIds.contains($0) } ?? true
                let isBillable = record.message?.stopReason != nil || isOrphan
                if isBillable, let usage = record.message?.usage {
                    // Dedup by message id (see parseMetadata for context).
                    let alreadyCounted = msgId.map { seenMessageIds.contains($0) } ?? false
                    // Orphan with the same msg.id at a non-max index: skip so only
                    // the max-usage occurrence bills (parse() never `continue`s — the
                    // record must still reach the transcript array / toolResultMap).
                    let isNonChosenOrphan = isOrphan
                        && (msgId.flatMap { orphanChosenIndex[$0] }.map { $0 != idx } ?? false)
                    // Parent history replayed into a context-forking subagent file.
                    let isParentReplay = msgId.map { parentReplayMsgIds.contains($0) } ?? false
                    if !alreadyCounted && !isNonChosenOrphan && !isParentReplay {
                        if let id = msgId { seenMessageIds.insert(id) }
                        totalInputTokens += usage.inputTokens ?? 0
                        totalOutputTokens += usage.outputTokens ?? 0
                        totalCacheReadTokens += usage.cacheReadInputTokens ?? 0
                        totalCacheCreationTokens += usage.cacheCreationInputTokens ?? 0
                    }
                }

                if let model = record.message?.model {
                    modelsSet.insert(model)
                }
            }

            // Compaction boundaries
            if isOwn && record.type == .system && record.subtype == "compact_boundary" {
                compactionCount += 1
            }

            // Build tool result map from top-level tool_result records.
            // First-write-wins: top-level and embedded forms can disagree on isError/content shape.
            if record.type == .toolResult, let toolUseId = record.toolUseResult?.toolUseId,
               toolResultMap[toolUseId] == nil {
                toolResultMap[toolUseId] = ToolResultEntry(
                    content: record.toolUseResult?.content ?? "",
                    isError: record.toolUseResult?.isError ?? false,
                    timestamp: record.timestamp,
                    toolDenialKind: record.toolDenialKind,
                    permissionDecision: record.permissionDecision
                )
            }

            // Extract tool_result blocks embedded in user message content arrays
            if record.type == .user, case .blocks(let blocks) = record.message?.content {
                for block in blocks {
                    if block.type == "tool_result", let toolUseId = block.toolUseId,
                       toolResultMap[toolUseId] == nil {
                        let resultText: String
                        if let content = block.content {
                            resultText = content.textContent
                        } else {
                            resultText = ""
                        }
                        toolResultMap[toolUseId] = ToolResultEntry(
                            content: resultText,
                            isError: block.isError ?? false,
                            timestamp: record.timestamp,
                            toolDenialKind: record.toolDenialKind,
                    permissionDecision: record.permissionDecision
                        )
                    }
                }
            }

            records.append(record)
        }

        // Derive projectId from file path
        let pathComponents = url.pathComponents
        if let projectsIndex = pathComponents.lastIndex(of: "projects"),
           projectsIndex + 1 < pathComponents.count {
            projectId = pathComponents[projectsIndex + 1]
        }

        if isSubagentFile {
            // Subagent files live at .../<parentId>/subagents/<subId>.jsonl — restore the
            // parent-session linkage that the per-record skip above intentionally suppresses.
            parentSessionId = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        }

        let metadata = SessionMetadata(
            firstTimestamp: firstTimestamp,
            lastTimestamp: lastTimestamp,
            messageCount: userMessageCount + assistantMessageCount,
            userMessageCount: userMessageCount,
            assistantMessageCount: assistantMessageCount,
            totalInputTokens: totalInputTokens,
            totalOutputTokens: totalOutputTokens,
            totalCacheReadTokens: totalCacheReadTokens,
            totalCacheCreationTokens: totalCacheCreationTokens,
            models: Array(modelsSet),
            compactionCount: compactionCount,
            turnDurations: [],
            effortDistribution: .zero,
            maxIdleGapSeconds: 0,
            idleGapAfterTimestamp: nil,
            compactionEvents: [],
            parallelToolGroups: [],
            errorDetails: []
        )

        return ParsedSession(
            id: sessionId,
            projectId: projectId,
            slug: slug,
            records: records,
            toolResultMap: toolResultMap,
            metadata: metadata,
            parentSessionId: parentSessionId,
            isSubagent: isSubagentFile,
            copiedRecordUUIDs: copiedInRecords
        )
    }

    /// Parse a JSONL transcript that does not live under ~/.claude/projects/.
    /// Used by the Cowork rail, which reads from ~/Library/Application Support/Claude/
    /// where the path-based projectId derivation in `parse(url:sessionId:)`
    /// would yield "". Caller passes an explicit projectId.
    func parseTranscript(url: URL, sessionId: String, projectId: String) throws -> ParsedSession {
        let parsed = try parse(url: url, sessionId: sessionId)
        return ParsedSession(
            id: parsed.id,
            projectId: projectId,
            slug: parsed.slug,
            records: parsed.records,
            toolResultMap: parsed.toolResultMap,
            metadata: parsed.metadata,
            parentSessionId: parsed.parentSessionId,
            isSubagent: parsed.isSubagent,
            copiedRecordUUIDs: parsed.copiedRecordUUIDs
        )
    }

    /// Quick metadata extraction for sidebar listing. A continued session
    /// passes its parent transcript as `continuationParent`.
    func parseMetadata(
        url: URL, sessionId: String, pricingTable: [String: ModelPricing], continuationParent: URL? = nil
    ) throws -> SessionSummary {
        // Single disk pass: stream-decode the file once into a buffered list of
        // lite-decoded records, then process the buffer in memory. Previously
        // we made two disk passes (one for stopReasonMsgIds, one for the main
        // loop), which doubled I/O on the startup path. The lite decoder drops
        // the heaviest field (`input` blob on tool_use blocks) so per-record
        // memory is dominated by `text`/`thinking` content: typically sub-MB
        // per file, well-bounded under ProjectScanner's concurrency cap of 8.
        guard let fileHandle = FileHandle(forReadingAtPath: url.path) else {
            throw SessionParserError.fileNotFound
        }
        defer { fileHandle.closeFile() }

        // Bug fix: use local dedup set instead of actor-level seenUUIDs
        // to avoid cross-session dedup that causes costs to drop to $0 over time
        var localSeenUUIDs = Set<String>()
        // Primary dedup key. Claude Code re-persists the same Anthropic API response
        // (same msg_xxx id) across tool-use turn boundaries: different uuids and
        // timestamps but identical usage block. Counting each copy inflated cost
        // by ~80% on tool-heavy sessions (Igor: $1616 -> $922, vs $898 actual bill).
        var localSeenMessageIds = Set<String>()

        let projectId = deriveProjectId(from: url)
        let isSubagentFile = url.deletingLastPathComponent().lastPathComponent == "subagents"

        // Phase 1: stream-decode the file once. We don't apply any record
        // filters here so that phase 2's stop-reason set is computed over the
        // exact same record set the legacy two-pass version would have seen
        // (it didn't filter either). Phase 3 applies the per-record filters.
        var bufferedRecords: [ParsedRecordRaw] = []
        var lineCount = 0
        var firstLine = ""
        for line in StreamingLineReader(fileHandle: fileHandle) {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || Self.isRequestLogLine(trimmed) { continue }
            lineCount += 1
            if lineCount == 1 { firstLine = trimmed }
            guard let lineData = trimmed.data(using: .utf8) else { continue }
            guard let raw = try? liteDecoder.decode(ParsedRecordRaw.self, from: lineData) else {
                continue
            }
            bufferedRecords.append(raw)
        }

        // Phase 2: derive the stop_reason msg.id set from the in-memory buffer
        // (used by the main loop to distinguish intermediates from orphans).
        let stopReasonMsgIds = collectStopReasonMessageIds(bufferedRecords)
        // Orphan streams (no stop_reason) bill at the max-usage record per msg.id.
        let orphanChosenIndex = selectOrphanBillingIndices(bufferedRecords, stopReasonMsgIds: stopReasonMsgIds)
        // Context-forking subagent files replay the parent's billable msg.ids;
        // exclude those copies from totals.
        let parentReplayMsgIds: Set<String> =
            (isSubagentFile && Self.isContextForkFilename(url.lastPathComponent))
            ? parentAssistantMessageIds(forSubagentFileAt: url) : []
        // A continued session's copies of its parent belong to the parent.
        let parentUUIDs = continuationParentUUIDs(continuationParent, for: url)
        let copiedFromParent = parentUUIDs ?? []
        let continuedFromSessionId = parentUUIDs == nil
            ? nil : continuationParent?.deletingPathExtension().lastPathComponent
        var conversationMessageCount = 0
        // Per-day accumulators (LOCAL day key). The lump token/cost totals and the
        // per-family modelBreakdown are derived from these after the loop.
        var dayAccs: [String: DayAcc] = [:]
        var lastSeenDay: String? = nil
        // Kept keyed by full model id (not family) because primaryModel selection
        // needs per-model-id granularity.
        var modelOutputTokens: [String: Int] = [:]
        var hasError = false
        var slug: String?
        var customTitle: String?
        var aiTitle: String?
        var recordTitle: String?
        var worktreeName: String?
        var worktreeBranch: String?
        var prNumber: Int?
        var prUrl: String?
        // Scalars: one value per file across the corpus, so first non-nil wins.
        var attributionAgent: String?
        var sessionKind: String?
        var continuedInSessionId: String?
        // Permission mode and branch change mid-session: last wins, plus a
        // sticky flag for any bypassPermissions record.
        var everBypassed = false
        var lastPermissionMode: String?
        var gitBranch: String?
        var latestTurn = LatestTurn()
        var isFirstRecord = true
        var parentSessionId: String? = nil
        var firstTimestamp = ""
        var lastTimestamp = ""
        var compactionCount = 0
        var toolCallCount = 0

        // Observability tracking
        var turnDurations: [TurnDuration] = []
        var effortCounts: [EffortLevel: Int] = [:]
        var estimatedEffortTurns = 0
        var fallbackCounts: [String: ModelFallback] = [:]
        var errorDetails: [SessionErrorDetail] = []
        var compactionEvents: [CompactionEvent] = []
        var parallelToolGroups: [ParallelToolGroup] = []
        var lastUserTimestamp: String?
        var turnIndex = 0
        var hadCompactionSinceLast = false
        var turnsSinceLastCompaction = 0
        var hasWorktreeTool = false
        var recordTimestamps: [String] = []

        // Hook runtime aggregation, keyed hookName|command. Only this bounded
        // aggregate lands on SessionSummary; per-event data is never stored.
        var hookAgg: [String: (hookName: String, command: String, fires: Int, errors: Int, totalMs: Int, maxMs: Int)] = [:]
        var stopHookRuns = 0
        var preventedContinuationCount = 0
        func foldHookRun(hookName: String, command: String, durationMs: Int?, isError: Bool) {
            let key = hookName + "|" + command
            var entry = hookAgg[key] ?? (hookName, command, 0, 0, 0, 0)
            entry.fires += 1
            if isError { entry.errors += 1 }
            if let ms = durationMs {
                entry.totalMs += ms
                entry.maxMs = max(entry.maxMs, ms)
            }
            hookAgg[key] = entry
        }

        // Web-search request fee: the count lives on WebSearch tool-result records
        // (toolUseResult.searchCount), NOT in token usage. Billed at the table's
        // flat per-request rate, attributed to the model that issued the search.
        let perSearchFee = webSearchFee(table: pricingTable)
        var lastBilledFamily: String?
        // Carried attribution keys for the same web-search fee, set on every
        // billed assistant record INCLUDING to nil, so an untagged turn clears
        // them instead of leaking the previous skill's tag onto a later fee.
        var lastBilledSkill: String?
        var lastBilledMcp: McpKey?
        var lastBilledPlugin: String?
        var localSeenSearchUUIDs = Set<String>()

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFormatterNoFrac = ISO8601DateFormatter()
        isoFormatterNoFrac.formatOptions = [.withInternetDateTime]

        // LOCAL calendar day (YYYY-MM-DD) for per-day cost attribution and dated
        // rate lookups. Local (not UTC) so it matches Calendar.current.startOfDay
        // used by the "today" filter in SessionStore and AnalyticsTimeRange.
        func localDayKey(_ ts: String) -> String? { ISO8601.localDayKey(ts) }

        // Phase 3: replay the buffered records using the original accumulation
        // logic. Identical semantics to the previous streaming version: the
        // only difference is that we already have the full record set in
        // memory, so the orphan-detection set above can be precomputed.
        var spawnedAgentIds = Set<String>()
        var blockedActionCount = 0
        var changedFiles = Set<String>()
        for (idx, raw) in bufferedRecords.enumerated() {
            try Task.checkCancellation()
            // Before the timestamp capture: the parent's copies must not set
            // this session's start time either.
            if let uuid = raw.uuid, copiedFromParent.contains(uuid) {
                continue
            }
            if let ts = raw.timestamp {
                if firstTimestamp.isEmpty { firstTimestamp = ts }
                lastTimestamp = ts
                if let dk = localDayKey(ts) { lastSeenDay = dk }
            }

            let isSidechain = raw.isSidechain == true || isSubagentFile

            if isFirstRecord {
                isFirstRecord = false
                if !isSidechain, let recSessionId = raw.sessionId, recSessionId != sessionId {
                    parentSessionId = recSessionId
                }
            }
            if !isSidechain, let parentId = parentSessionId, raw.sessionId == parentId {
                continue
            }
            if Self.isConversationMessage(raw) {
                conversationMessageCount += 1
            }
            if let s = raw.slug, !s.isEmpty {
                slug = s
            }
            // /rename writes type:"custom-title" / "agent-name" records that carry
            // these fields; either one is the user's chosen display name. Last wins.
            if let t = raw.customTitle ?? raw.agentName, !t.isEmpty {
                customTitle = t
            }
            // Session-level title (forward-compatible; nil for all current records).
            if let t = raw.title, !t.isEmpty {
                recordTitle = t
            }
            // type:"ai-title" — Claude Code's own generated session name. Ranks below
            // a user /rename but above the slug. Last wins; the CLI regenerates it as
            // the session's subject becomes clearer.
            if let t = raw.aiTitle, !t.isEmpty {
                aiTitle = t
            }
            // type:"worktree-state" / type:"pr-link" — where the session ran and what
            // it opened. Last wins: a session can be relocated, and a re-pushed branch
            // restamps the PR.
            if let w = raw.worktreeSession {
                if let name = w.worktreeName, !name.isEmpty { worktreeName = name }
                if let branch = w.worktreeBranch, !branch.isEmpty { worktreeBranch = branch }
            }
            if let url = raw.prUrl, !url.isEmpty {
                prUrl = url
                prNumber = raw.prNumber
            }
            // Session-scoped attribution scalars. First non-nil wins: a subagent
            // file carries one agent type throughout, and sessionKind does not
            // change mid-session.
            if attributionAgent == nil, let a = raw.attributionAgent, !a.isEmpty {
                attributionAgent = a
            }
            if sessionKind == nil, let k = raw.sessionKind, !k.isEmpty {
                sessionKind = k
            }
            if let next = raw.continuedInSessionId, !next.isEmpty {
                continuedInSessionId = next
            }
            if let mode = raw.permissionMode, !mode.isEmpty {
                lastPermissionMode = mode
                if mode == "bypassPermissions" { everBypassed = true }
            }
            if let branch = raw.gitBranch, !branch.isEmpty {
                gitBranch = branch
            }
            if let prompt = raw.lastPrompt, !prompt.isEmpty {
                latestTurn.lastPrompt = Self.shortToolTarget(prompt)
            }

            // Track user timestamps for turn duration computation
            if raw.type == .user {
                lastUserTimestamp = raw.timestamp
            }

            if raw.type == .assistant {
                // Count tool_use blocks for tool call count, and sum thinking chars
                var turnToolNames: [String] = []
                var turnThinkingChars = 0
                if case .blocks(let blocks) = raw.message?.content {
                    let toolUseBlocks = blocks.filter { $0.type == "tool_use" }
                    toolCallCount += toolUseBlocks.count
                    turnToolNames = toolUseBlocks.compactMap(\.name)
                    if let lastTool = toolUseBlocks.last, let name = lastTool.name {
                        latestTurn.toolName = name
                        latestTurn.toolTarget = lastTool.toolTarget.map(Self.shortToolTarget)
                        latestTurn.toolTimestamp = raw.timestamp
                    }
                    if !hasWorktreeTool && turnToolNames.contains(where: { $0 == "EnterWorktree" || $0 == "ExitWorktree" }) {
                        hasWorktreeTool = true
                    }
                    for block in blocks where block.type == "thinking" {
                        turnThinkingChars += block.thinking?.count ?? 0
                    }
                }

                // Bill the record if (a) it has stop_reason (final record of a
                // completed stream, carrying cumulative usage) or (b) it's an
                // orphan — no record with this msg.id ever has stop_reason in
                // the file (aborted streams, truncated transcripts). msg.id
                // dedup below keeps each orphan to a single occurrence.
                let orphanMsgId = raw.message?.id
                let isOrphan = orphanMsgId.map { !stopReasonMsgIds.contains($0) } ?? true
                let isBillable = raw.message?.stopReason != nil || isOrphan
                if isBillable, let usage = raw.message?.usage {
                    // Orphan with the same msg.id at a non-max index: skip so only the
                    // max-usage occurrence bills. Must run BEFORE the seen-id inserts,
                    // or the chosen record gets deduped to zero.
                    if isOrphan, let mid = orphanMsgId, let chosen = orphanChosenIndex[mid], chosen != idx { continue }
                    // Parent history replayed into a context-forking subagent file:
                    // the genuinely-new calls have ids not present in the parent.
                    if let mid = orphanMsgId, parentReplayMsgIds.contains(mid) { continue }
                    // Primary dedup: same Anthropic message id = same billable API call.
                    if let msgId = raw.message?.id {
                        if localSeenMessageIds.contains(msgId) { continue }
                        localSeenMessageIds.insert(msgId)
                    }
                    // Secondary dedup: same record uuid (legacy continuation-file case).
                    if let uuid = raw.uuid {
                        if localSeenUUIDs.contains(uuid) { continue }
                        localSeenUUIDs.insert(uuid)
                    }

                    let msgInput = usage.inputTokens ?? 0
                    let msgOutput = usage.outputTokens ?? 0
                    let msgCacheRead = usage.cacheReadInputTokens ?? 0
                    let msgCacheCreate = usage.cacheCreationInputTokens ?? 0
                    let msgContext = msgInput + msgCacheRead + msgCacheCreate
                    if msgContext > 0 {
                        latestTurn.contextTokens = msgContext
                        latestTurn.contextWindowTokens = ContextWindow.tokens(for: raw.message?.model)
                        latestTurn.turnTimestamp = raw.timestamp ?? latestTurn.turnTimestamp
                    }

                    // The breakdown object is often present but with no sub-fields
                    // populated; in that case the legacy total is authoritative and
                    // attributed to the default 5m tier. Only when the breakdown has
                    // at least one explicit sub-field do we trust it over the total
                    // (this is the case the audit's "double-count" warned about).
                    let breakdown5m = usage.cacheCreation?.ephemeral5mInputTokens
                    let breakdown1h = usage.cacheCreation?.ephemeral1hInputTokens
                    let msgCache5m: Int
                    let msgCache1h: Int
                    if breakdown5m != nil || breakdown1h != nil {
                        msgCache5m = breakdown5m ?? 0
                        msgCache1h = breakdown1h ?? 0
                    } else {
                        msgCache5m = msgCacheCreate
                        msgCache1h = 0
                    }
                    // A pure cache-read turn keeps the tier the session last wrote.
                    if msgCache1h > 0 {
                        latestTurn.cacheTTLSeconds = 3600
                    } else if msgCache5m > 0 {
                        latestTurn.cacheTTLSeconds = 300
                    }

                    // Fast mode: usage.speed is per assistant message (sibling of
                    // service_tier inside the usage block), so the multiplier applies
                    // at the same granularity as this per-message cost.
                    let speed = usage.speed
                    let isFastMode = speed != nil && speed != "standard"
                    let speedMultiplier = isFastMode ? fastModeRateMultiplier : 1.0

                    // The LOCAL day this message landed on. lastSeenDay tracks the most
                    // recent timestamped record (updated at the top of the loop), so a
                    // billable record missing its own timestamp falls back to that day.
                    // The "1970-01-01" sentinel only applies to a file with no parseable
                    // timestamp anywhere, which keeps the derived lump == sum(contributions)
                    // invariant intact (that day never matches a real date window); it
                    // sorts below every dated rate cutoff, so such a file bills at
                    // introductory rates where one applies.
                    let dayKey = lastSeenDay ?? "1970-01-01"

                    // Cost per-message using each message's actual model, priced at the
                    // rate in effect on that message's own day, so historical cost does
                    // not shift when a dated rate window closes.
                    let msgCost = estimateCostFromTokens(
                        model: raw.message?.model,
                        inputTokens: msgInput,
                        outputTokens: msgOutput,
                        cacheReadTokens: msgCacheRead,
                        cacheCreation5mTokens: msgCache5m,
                        cacheCreation1hTokens: msgCache1h,
                        table: pricingTable,
                        on: dayKey,
                        speedMultiplier: speedMultiplier
                    )

                    // Recorded effort (2.1.29x+) wins; older records fall back to
                    // the thinking/output heuristic and are counted as estimated.
                    let recordedEffort = ObservabilityAnalyzer.recordedEffort(
                        effort: raw.effort, perTurnEffort: raw.perTurnEffort
                    )
                    let effort = recordedEffort ?? ObservabilityAnalyzer.classifyEffort(
                        thinkingChars: turnThinkingChars,
                        outputTokens: msgOutput,
                        stopReason: raw.message?.stopReason
                    )

                    if let requested = raw.requestedModel, let served = raw.message?.model,
                       served != "<synthetic>" {
                        let req = canonicalModelId(requested)
                        let srv = canonicalModelId(served)
                        if req != srv {
                            let key = req + "|" + srv
                            let prior = fallbackCounts[key]?.count ?? 0
                            fallbackCounts[key] = ModelFallback(requested: req, served: srv, count: prior + 1)
                        }
                    }

                    var day = dayAccs[dayKey] ?? DayAcc()
                    var effortAcc = day.effort[effort] ?? EffortAcc()
                    effortAcc.turnCount += 1
                    effortAcc.estimatedCost += msgCost
                    effortAcc.thinkingDurationMs += raw.thinkingDurationMs ?? 0
                    if recordedEffort == nil { effortAcc.estimatedTurnCount += 1 }
                    day.effort[effort] = effortAcc
                    day.inputTokens += msgInput
                    day.outputTokens += msgOutput
                    day.cacheReadTokens += msgCacheRead
                    day.cacheCreationTokens += msgCacheCreate
                    day.cacheCreation5mTokens += msgCache5m
                    day.cacheCreation1hTokens += msgCache1h
                    day.estimatedCost += msgCost
                    if let model = raw.message?.model {
                        let family = getModelFamily(model)
                        modelOutputTokens[model, default: 0] += msgOutput
                        var m = day.model[family] ?? ModelDayAcc()
                        m.inputTokens += msgInput
                        m.outputTokens += msgOutput
                        m.cacheReadTokens += msgCacheRead
                        m.estimatedCost += msgCost
                        m.turnCount += 1
                        day.model[family] = m
                        // Web-search fees (billed on the following tool-result record)
                        // attribute to the model that issued the search.
                        lastBilledFamily = family
                    }

                    // Attribution: independent partial partitions. A record can
                    // carry a skill tag, an MCP tag, both, or neither, so these
                    // are two separate `if`s, never an either/or.
                    if let skill = raw.attributionSkill, !skill.isEmpty {
                        var a = day.skill[skill] ?? AttrAcc()
                        a.inputTokens += msgInput
                        a.outputTokens += msgOutput
                        a.cacheReadTokens += msgCacheRead
                        a.estimatedCost += msgCost
                        a.turnCount += 1
                        day.skill[skill] = a
                        lastBilledSkill = skill
                    } else {
                        lastBilledSkill = nil
                    }
                    if let tool = raw.attributionMcpTool, !tool.isEmpty {
                        let key = McpKey(server: raw.attributionMcpServer ?? "", tool: tool)
                        var a = day.mcp[key] ?? AttrAcc()
                        a.inputTokens += msgInput
                        a.outputTokens += msgOutput
                        a.cacheReadTokens += msgCacheRead
                        a.estimatedCost += msgCost
                        a.turnCount += 1
                        day.mcp[key] = a
                        lastBilledMcp = key
                    } else {
                        lastBilledMcp = nil
                    }
                    if let plugin = raw.attributionPlugin, !plugin.isEmpty {
                        var a = day.plugin[plugin] ?? AttrAcc()
                        a.inputTokens += msgInput
                        a.outputTokens += msgOutput
                        a.cacheReadTokens += msgCacheRead
                        a.estimatedCost += msgCost
                        a.turnCount += 1
                        day.plugin[plugin] = a
                        lastBilledPlugin = plugin
                    } else {
                        lastBilledPlugin = nil
                    }
                    dayAccs[dayKey] = day

                    // Observability: compute turn duration
                    var durationMs: Double = 0
                    if let userTs = lastUserTimestamp, let assistantTs = raw.timestamp {
                        let userDate = isoFormatter.date(from: userTs) ?? isoFormatterNoFrac.date(from: userTs)
                        let assistantDate = isoFormatter.date(from: assistantTs) ?? isoFormatterNoFrac.date(from: assistantTs)
                        if let ud = userDate, let ad = assistantDate {
                            durationMs = max(0, ad.timeIntervalSince(ud) * 1000)
                        }
                    }

                    turnDurations.append(TurnDuration(
                        turnIndex: turnIndex,
                        userTimestamp: lastUserTimestamp,
                        assistantTimestamp: raw.timestamp,
                        durationMs: durationMs,
                        isPostCompaction: hadCompactionSinceLast,
                        inputTokens: msgInput,
                        model: raw.message?.model
                    ))

                    effortCounts[effort, default: 0] += 1
                    if recordedEffort == nil { estimatedEffortTurns += 1 }

                    // Observability: parallel tool groups (more than 1 tool_use in one turn)
                    if turnToolNames.count > 1 {
                        parallelToolGroups.append(ParallelToolGroup(
                            turnIndex: turnIndex,
                            timestamp: raw.timestamp,
                            toolNames: turnToolNames,
                            toolCount: turnToolNames.count
                        ))
                    }

                    turnIndex += 1
                    turnsSinceLastCompaction += 1
                    lastUserTimestamp = nil
                }
            }

            if raw.type == .result, raw.message?.stopReason == "error" {
                hasError = true
                let messageText = raw.message?.content?.textContent ?? ""
                let contentText = messageText.isEmpty ? (raw.content ?? "") : messageText
                let classification = ObservabilityAnalyzer.classifyError(
                    contentText: contentText,
                    stopReason: raw.message?.stopReason
                )
                errorDetails.append(SessionErrorDetail(
                    classification: classification,
                    turnIndex: turnIndex,
                    timestamp: raw.timestamp,
                    message: contentText.isEmpty ? "error" : contentText
                ))
            }

            if raw.type == .toolResult, raw.toolUseResult?.isError == true {
                hasError = true
                let contentText = raw.toolUseResult?.content ?? ""
                errorDetails.append(SessionErrorDetail(
                    classification: .toolError,
                    turnIndex: turnIndex,
                    timestamp: raw.timestamp,
                    message: contentText.isEmpty ? "tool error" : contentText
                ))
            }

            if raw.type == .system && raw.subtype == "compact_boundary" {
                compactionCount += 1
                compactionEvents.append(CompactionEvent(
                    index: compactionCount,
                    timestamp: raw.timestamp,
                    preTokens: raw.compactMetadata?.preTokens,
                    turnsSinceLastCompaction: turnsSinceLastCompaction
                ))
                hadCompactionSinceLast = true
                turnsSinceLastCompaction = 0
            }

            if raw.type == .attachment, let att = raw.attachment,
               att.type?.hasPrefix("hook_") == true {
                foldHookRun(
                    hookName: att.hookName ?? att.hookEvent ?? "unknown",
                    command: att.command ?? "",
                    durationMs: att.durationMs,
                    isError: (att.exitCode ?? 0) != 0
                )
            }

            if raw.type == .system && raw.subtype == "stop_hook_summary" {
                stopHookRuns += 1
                if raw.preventedContinuation == true { preventedContinuationCount += 1 }
                // hookErrors is a flat string array with no per-command linkage,
                // so errors are attributed to the batch's first command.
                var stopErrorsLeft = raw.hookErrors?.count ?? 0
                for info in raw.hookInfos ?? [] {
                    let isError = stopErrorsLeft > 0
                    if isError { stopErrorsLeft -= 1 }
                    foldHookRun(
                        hookName: "Stop",
                        command: info.command ?? "",
                        durationMs: info.durationMs,
                        isError: isError
                    )
                }
            }

            if raw.type == .user, let decision = raw.permissionDecision {
                let dayKey = raw.timestamp.flatMap(localDayKey) ?? lastSeenDay ?? "1970-01-01"
                var day = dayAccs[dayKey] ?? DayAcc()
                var stats = day.permission ?? PermissionStats()
                let keyed = PermissionDecisionRaw(
                    decision: decision.decision, source: decision.source, reasonType: decision.statsReason,
                    ruleSource: decision.ruleSource, circuitBreaker: decision.circuitBreaker
                )
                stats.record(keyed, sandboxed: raw.sandboxed)
                day.permission = stats
                dayAccs[dayKey] = day
            }

            // A refusal is not a failure, so it stays out of hasError.
            if raw.type == .user, let result = raw.toolUseResult {
                if raw.toolDenialKind != nil
                    || raw.permissionDecision?.isReject == true
                    || (result.isBareString && ObservabilityAnalyzer.isBareDenialResult(result.content)) {
                    blockedActionCount += 1
                }
                if result.hasStructuredPatch, let path = result.filePath, !path.isEmpty {
                    changedFiles.insert(path)
                }
            }

            if let childId = raw.toolUseResult?.childAgentId, !childId.isEmpty {
                spawnedAgentIds.insert(ObservabilityAnalyzer.normalizeAgentId(childId))
            }

            // Web-search request fee. Dedup by record uuid so a streaming/replayed
            // tool-result is billed once. Fee lands on the day it occurred and on
            // the model family of the assistant that issued the search, keeping the
            // lump == sum(contributions) and per-family reconciliation intact.
            if perSearchFee > 0, let searchCount = raw.toolUseResult?.searchCount, searchCount > 0 {
                let isDuplicate = raw.uuid.map { !localSeenSearchUUIDs.insert($0).inserted } ?? false
                if !isDuplicate {
                    let dayKey = lastSeenDay ?? "1970-01-01"
                    var day = dayAccs[dayKey] ?? DayAcc()
                    let fee = Double(searchCount) * perSearchFee
                    day.estimatedCost += fee
                    if let family = lastBilledFamily {
                        var m = day.model[family] ?? ModelDayAcc()
                        m.estimatedCost += fee
                        day.model[family] = m
                    }
                    // Mirror the fee into the carried attribution groups so a
                    // day's attribution stays consistent with its cost. A search
                    // issued from an untagged turn has nil carried keys and its
                    // fee correctly lands only in the unattributed remainder.
                    if let skill = lastBilledSkill {
                        var a = day.skill[skill] ?? AttrAcc()
                        a.estimatedCost += fee
                        day.skill[skill] = a
                    }
                    if let key = lastBilledMcp {
                        var a = day.mcp[key] ?? AttrAcc()
                        a.estimatedCost += fee
                        day.mcp[key] = a
                    }
                    if let plugin = lastBilledPlugin {
                        var a = day.plugin[plugin] ?? AttrAcc()
                        a.estimatedCost += fee
                        day.plugin[plugin] = a
                    }
                    dayAccs[dayKey] = day
                }
            }

            if let ts = raw.timestamp { recordTimestamps.append(ts) }
        }

        let title = deriveTitle(title: recordTitle, customTitle: customTitle, aiTitle: aiTitle, slug: slug, firstLine: firstLine, sessionId: sessionId)
        let primaryModel = modelOutputTokens.max(by: { $0.value < $1.value })?.key

        // Derive the lump totals, the per-family modelBreakdown, and the immutable
        // dailyContributions from the day buckets in a single pass. Everything billed
        // flows through dayAccs, so these three views are guaranteed to reconcile.
        var totalInputTokens = 0
        var totalOutputTokens = 0
        var totalCacheReadTokens = 0
        var totalCacheCreationTokens = 0
        var totalCacheCreation5mTokens = 0
        var totalCacheCreation1hTokens = 0
        var perMessageCost = 0.0
        var familyInput: [String: Int] = [:]
        var familyOutput: [String: Int] = [:]
        var familyCacheRead: [String: Int] = [:]
        var familyCost: [String: Double] = [:]
        var familyTurns: [String: Int] = [:]
        // Session-level attribution rollups, folded in the same pass as the
        // per-day arrays so the two levels cannot disagree.
        var skillAcc: [String: AttrAcc] = [:]
        var mcpAcc: [McpKey: AttrAcc] = [:]
        var pluginAcc: [String: AttrAcc] = [:]

        let dailyContributions: [DailyContribution] = dayAccs.keys.sorted().map { dayKey in
            let acc = dayAccs[dayKey]!
            totalInputTokens += acc.inputTokens
            totalOutputTokens += acc.outputTokens
            totalCacheReadTokens += acc.cacheReadTokens
            totalCacheCreationTokens += acc.cacheCreationTokens
            totalCacheCreation5mTokens += acc.cacheCreation5mTokens
            totalCacheCreation1hTokens += acc.cacheCreation1hTokens
            perMessageCost += acc.estimatedCost
            let models = acc.model.keys.sorted().map { family -> ModelDayCost in
                let m = acc.model[family]!
                familyInput[family, default: 0] += m.inputTokens
                familyOutput[family, default: 0] += m.outputTokens
                familyCacheRead[family, default: 0] += m.cacheReadTokens
                familyCost[family, default: 0] += m.estimatedCost
                familyTurns[family, default: 0] += m.turnCount
                return ModelDayCost(
                    model: family,
                    inputTokens: m.inputTokens,
                    outputTokens: m.outputTokens,
                    cacheReadTokens: m.cacheReadTokens,
                    estimatedCost: m.estimatedCost,
                    turnCount: m.turnCount
                )
            }
            let skills = acc.skill.keys.sorted().map { key -> SkillAttribution in
                let a = acc.skill[key]!
                var roll = skillAcc[key] ?? AttrAcc()
                roll.inputTokens += a.inputTokens
                roll.outputTokens += a.outputTokens
                roll.cacheReadTokens += a.cacheReadTokens
                roll.estimatedCost += a.estimatedCost
                roll.turnCount += a.turnCount
                skillAcc[key] = roll
                return SkillAttribution(
                    skill: key,
                    inputTokens: a.inputTokens,
                    outputTokens: a.outputTokens,
                    cacheReadTokens: a.cacheReadTokens,
                    estimatedCost: a.estimatedCost,
                    turnCount: a.turnCount
                )
            }
            let mcps = acc.mcp.keys
                .sorted { ($0.server, $0.tool) < ($1.server, $1.tool) }
                .map { key -> McpAttribution in
                    let a = acc.mcp[key]!
                    var roll = mcpAcc[key] ?? AttrAcc()
                    roll.inputTokens += a.inputTokens
                    roll.outputTokens += a.outputTokens
                    roll.cacheReadTokens += a.cacheReadTokens
                    roll.estimatedCost += a.estimatedCost
                    roll.turnCount += a.turnCount
                    mcpAcc[key] = roll
                    return McpAttribution(
                        server: key.server,
                        tool: key.tool,
                        inputTokens: a.inputTokens,
                        outputTokens: a.outputTokens,
                        cacheReadTokens: a.cacheReadTokens,
                        estimatedCost: a.estimatedCost,
                        turnCount: a.turnCount
                    )
                }
            let plugins = acc.plugin.keys.sorted().map { key -> PluginAttribution in
                let a = acc.plugin[key]!
                var roll = pluginAcc[key] ?? AttrAcc()
                roll.inputTokens += a.inputTokens
                roll.outputTokens += a.outputTokens
                roll.cacheReadTokens += a.cacheReadTokens
                roll.estimatedCost += a.estimatedCost
                roll.turnCount += a.turnCount
                pluginAcc[key] = roll
                return PluginAttribution(
                    plugin: key,
                    inputTokens: a.inputTokens,
                    outputTokens: a.outputTokens,
                    cacheReadTokens: a.cacheReadTokens,
                    estimatedCost: a.estimatedCost,
                    turnCount: a.turnCount
                )
            }
            let efforts = EffortLevel.allCases.compactMap { level -> EffortDayCost? in
                guard let e = acc.effort[level] else { return nil }
                return EffortDayCost(
                    level: level,
                    turnCount: e.turnCount,
                    estimatedCost: e.estimatedCost,
                    thinkingDurationMs: e.thinkingDurationMs,
                    estimatedTurnCount: e.estimatedTurnCount
                )
            }
            return DailyContribution(
                date: dayKey,
                inputTokens: acc.inputTokens,
                outputTokens: acc.outputTokens,
                cacheReadTokens: acc.cacheReadTokens,
                cacheCreationTokens: acc.cacheCreationTokens,
                cacheCreation5mTokens: acc.cacheCreation5mTokens,
                cacheCreation1hTokens: acc.cacheCreation1hTokens,
                estimatedCost: acc.estimatedCost,
                modelBreakdown: models,
                skillBreakdown: skills,
                mcpBreakdown: mcps,
                pluginBreakdown: plugins,
                effortBreakdown: efforts.isEmpty ? nil : efforts,
                permissionStats: acc.permission
            )
        }

        let modelBreakdown = familyTurns.keys.map { family in
            ModelTokenBreakdown(
                model: family,
                inputTokens: familyInput[family, default: 0],
                outputTokens: familyOutput[family, default: 0],
                cacheReadTokens: familyCacheRead[family, default: 0],
                estimatedCost: familyCost[family, default: 0],
                turnCount: familyTurns[family, default: 0]
            )
        }.sorted { $0.estimatedCost > $1.estimatedCost }

        let skillBreakdown = skillAcc.map { key, a in
            SkillAttribution(
                skill: key,
                inputTokens: a.inputTokens,
                outputTokens: a.outputTokens,
                cacheReadTokens: a.cacheReadTokens,
                estimatedCost: a.estimatedCost,
                turnCount: a.turnCount
            )
        }.sorted { $0.estimatedCost > $1.estimatedCost }

        let mcpBreakdown = mcpAcc.map { key, a in
            McpAttribution(
                server: key.server,
                tool: key.tool,
                inputTokens: a.inputTokens,
                outputTokens: a.outputTokens,
                cacheReadTokens: a.cacheReadTokens,
                estimatedCost: a.estimatedCost,
                turnCount: a.turnCount
            )
        }.sorted { $0.estimatedCost > $1.estimatedCost }

        let pluginBreakdown = pluginAcc.map { key, a in
            PluginAttribution(
                plugin: key,
                inputTokens: a.inputTokens,
                outputTokens: a.outputTokens,
                cacheReadTokens: a.cacheReadTokens,
                estimatedCost: a.estimatedCost,
                turnCount: a.turnCount
            )
        }.sorted { $0.estimatedCost > $1.estimatedCost }

        // Compute idle gap detection from collected timestamps
        let idleGapResult = ObservabilityAnalyzer.detectIdleGaps(timestamps: recordTimestamps)

        let hookRunStats: HookRunStats?
        if hookAgg.isEmpty && stopHookRuns == 0 {
            hookRunStats = nil
        } else {
            let perCommand = hookAgg.values
                .map { HookCommandRunStats(
                    hookName: $0.hookName,
                    command: $0.command,
                    fireCount: $0.fires,
                    errorCount: $0.errors,
                    totalDurationMs: $0.totalMs,
                    maxDurationMs: $0.maxMs
                ) }
                .sorted {
                    if $0.fireCount != $1.fireCount { return $0.fireCount > $1.fireCount }
                    return $0.id < $1.id
                }
            hookRunStats = HookRunStats(
                perCommand: perCommand,
                stopHookRuns: stopHookRuns,
                preventedContinuationCount: preventedContinuationCount
            )
        }

        // Compute session observability
        let observability = ObservabilityAnalyzer.computeObservability(
            turnDurations: turnDurations,
            effortCounts: effortCounts,
            estimatedEffortTurns: estimatedEffortTurns,
            errorDetails: errorDetails,
            idleGapResult: idleGapResult,
            compactionEvents: compactionEvents,
            parallelToolGroups: parallelToolGroups,
            isWorktreeSession: hasWorktreeTool
        )

        return SessionSummary(
            id: sessionId,
            projectId: projectId,
            slug: slug,
            title: title,
            firstTimestamp: firstTimestamp,
            lastTimestamp: lastTimestamp,
            messageCount: conversationMessageCount,
            primaryModel: primaryModel,
            totalInputTokens: totalInputTokens,
            totalOutputTokens: totalOutputTokens,
            totalCacheReadTokens: totalCacheReadTokens,
            totalCacheCreationTokens: totalCacheCreationTokens,
            totalCacheCreation5mTokens: totalCacheCreation5mTokens,
            totalCacheCreation1hTokens: totalCacheCreation1hTokens,
            compactionCount: compactionCount,
            estimatedCost: perMessageCost,
            hasError: hasError,
            modelBreakdown: modelBreakdown,
            toolCallCount: toolCallCount,
            observability: observability,
            isSubagent: isSubagentFile,
            dailyContributions: dailyContributions,
            agentId: isSubagentFile ? ObservabilityAnalyzer.normalizeAgentId(sessionId) : nil,
            spawnedAgentIds: Array(spawnedAgentIds),
            worktreeName: worktreeName,
            worktreeBranch: worktreeBranch,
            prNumber: prNumber,
            prUrl: prUrl,
            hookRunStats: hookRunStats,
            attributionAgent: attributionAgent,
            sessionKind: sessionKind,
            skillBreakdown: skillBreakdown,
            mcpBreakdown: mcpBreakdown,
            pluginBreakdown: pluginBreakdown,
            everBypassedPermissions: everBypassed,
            lastPermissionMode: lastPermissionMode,
            gitBranch: gitBranch,
            latestTurn: latestTurn == LatestTurn() ? nil : latestTurn,
            blockedActionCount: blockedActionCount,
            changedFileCount: changedFiles.count,
            continuedInSessionId: continuedInSessionId,
            continuedFromSessionId: continuedFromSessionId,
            modelFallbacks: fallbackCounts.isEmpty
                ? nil
                : fallbackCounts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.requested < $1.requested },
            sessionName: recordTitle ?? customTitle ?? aiTitle
        )
    }

    /// File paths collapse to their last component; commands and free text to
    /// their first line, capped so a long heredoc never lands in the cache.
    static func shortToolTarget(_ target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") && !trimmed.contains(" ") {
            return URL(fileURLWithPath: trimmed).lastPathComponent
        }
        let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? trimmed
        return firstLine.count > 80 ? String(firstLine.prefix(79)) + "…" : firstLine
    }

    private func deriveProjectId(from url: URL) -> String {
        let components = url.pathComponents
        if let idx = components.lastIndex(of: "projects"), idx + 1 < components.count {
            return components[idx + 1]
        }
        return "unknown"
    }

    private func deriveTitle(title: String?, customTitle: String?, aiTitle: String?, slug: String?, firstLine: String, sessionId: String) -> String {
        // A session-level `title` (if the CLI ever stamps one) wins outright.
        // Then /rename (writes a custom-title record) takes precedence over the
        // slug, since the slug field is never updated when the user renames a session.
        // Claude Code's own generated name (ai-title) sits between the two: chosen by
        // the CLI rather than the user, but rewritten as the session's subject firms
        // up, so it beats the slug, which is stamped once at creation.
        if let title { return title }
        if let customTitle { return customTitle }
        if let aiTitle { return aiTitle }
        if let slug { return slug }

        if let data = firstLine.data(using: .utf8),
           let raw = try? fullDecoder.decode(ParsedRecordRaw.self, from: data),
           raw.type == .user,
           let content = raw.message?.content {

            let text = content.textContent
            if !text.isEmpty {
                let cleaned = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if cleaned.count > 80 {
                    return String(cleaned.prefix(80)) + "..."
                }
                return cleaned
            }
        }

        return String(sessionId.prefix(8))
    }
}

enum SessionParserError: Error {
    case invalidEncoding
    case fileNotFound
}
