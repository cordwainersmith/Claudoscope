import AppKit
import Foundation
import Combine

enum AppAppearance: String, CaseIterable {
    case system
    case light
    case dark

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Central observable store for all session/project data.
/// Owns the file watcher and Combine pipeline for reactive updates.
@MainActor @Observable
final class SessionStore {
    var projects: [Project] = [] {
        didSet { sessionIndexCache = nil }
    }
    var sessionsByProject: [String: [SessionSummary]] = [:] {
        didSet { sessionIndexCache = nil }
    }
    var hasActiveSession: Bool = false
    var analyticsData: AnalyticsData = .empty
    var dataCoverage: DataCoverage?
    var selectedAnalyticsProjectId: String?  // nil = all projects
    var analyticsTimeRange: AnalyticsTimeRange = .thirtyDays
    var analyticsCustomFrom: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    var analyticsCustomTo: Date = Date()

    // Global project + date filter (sessions/tools/timeline/plans rails only,
    // sidebar-driven, persists across rail switches). Deliberately separate
    // from the analytics fields above so the two never entangle.
    var globalFilterProjectId: String? = nil  // nil = all projects
    var globalFilterRange: AnalyticsTimeRange = .all
    var globalFilterCustomFrom: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    var globalFilterCustomTo: Date = Date()
    var isLoading: Bool = true
    /// True while the background reconcile pass diffs disk against the summary
    /// cache and re-parses changed files. Gates cost-alert evaluation (alerts
    /// must only ever see complete data) and the scan banner on warm launches.
    var isReconciling: Bool = false
    var scanSessionsProcessed: Int = 0
    var scanSessionsTotal: Int = 0
    var selectedSession: ParsedSession?

    /// One-shot rail navigation requested from outside the dashboard window
    /// (e.g. the menu bar popover's Settings button). FullWindowView observes
    /// this, switches to the requested rail, then clears it back to nil.
    var requestedRail: RailItem?

    // Plans data
    var plans: [PlanSummary] = []
    var selectedPlanDetail: PlanDetail?
    var plansLoading: Bool = false

    // Timeline data
    var timelineEntries: [HistoryEntry] = []
    var timelineLoading: Bool = false

    // Insights data
    var insightsData: InsightsData = .empty
    var insightsLoading: Bool = false

    // Fleet data: live registry entries joined with session summaries and
    // hook events. Rebuilt on every session/registry/hook change; the pure
    // derivation lives in FleetStateEngine.
    var registryEntries: [RegistryEntry] = []
    var fleetAgents: [FleetAgent] = []
    var attentionQueue: [FleetAgent] = []
    var fleetWaitingCount: Int { attentionQueue.count }
    /// Sessions the menu bar counts as live: a live process or a working state,
    /// the same set the popover's Active Sessions card shows.
    var menuBarLiveCount: Int {
        fleetAgents.filter { $0.isLive || $0.state == .working }.count
    }
    /// Some waiting agent waited past `FleetStateEngine.longWait` or is about
    /// to lose its prompt cache. Refreshed on rebuild and by the 15s sweep.
    var fleetAttentionEscalated = false
    /// Today's closed waits and cold restarts, from the `fleet_waits` table.
    var fleetWaitStats: FleetWaitStats.Summary?
    /// Start of each session's open wait, so transcript activity can close it.
    @ObservationIgnored private var openWaitStarts: [String: Date] = [:]
    @ObservationIgnored private var waitStatsTask: Task<Void, Never>?
    static let fleetWaitRetention: TimeInterval = 30 * 24 * 3600
    /// One-shot session selection requested from outside the dashboard
    /// (popover, hotkey, notification tap). Consumed next to `requestedRail`.
    var requestedSelection: RequestedSelection?
    /// One-shot tab for the session detail view, consumed when that session
    /// is shown.
    var requestedSessionTab: RequestedSessionTab?
    @ObservationIgnored private var fleetHookEvents: [String: FleetHookEvent] = [:]
    @ObservationIgnored private var livenessTimer: Timer?
    @ObservationIgnored private var lastRegistryBySession: [String: RegistryEntry] = [:]
    @ObservationIgnored private var registryExits: [String: RegistryExit] = [:]
    static let fleetRecentWindow: TimeInterval = 24 * 3600
    static let livenessSweepInterval: TimeInterval = 15

    // Tasks & Jobs data
    var taskLists: [TaskListSummary] = []
    var jobs: [JobSummary] = []
    var daemonStatus: DaemonStatus?
    var selectedJobTimeline: [JobTimelineEntry] = []
    var tasksJobsLoading: Bool = false

    // Config data
    var hookGroups: [HookEventGroup] = []
    /// Cross-session hook runtime rollup, recomputed with analytics.
    var hookRuntimeAggregates: [HookRuntimeAggregate] = []
    /// Un-windowed cost attribution, for the Skills, MCPs and Agents rails,
    /// which report lifetime spend the way the Hooks rail reports lifetime fires.
    var attributionRollup: AttributionRollup = .empty
    /// Attribution for the current Analytics window and project filter. Kept
    /// separate from `attributionRollup` because the Analytics tab must respect
    /// the time range while the config rails must not.
    var analyticsAttribution: AttributionRollup = .empty
    var commands: [CommandEntry] = []
    var skills: [SkillEntry] = []
    var agents: [AgentEntry] = []
    var mcpServers: [McpServerEntry] = []
    var memoryFiles: [MemoryFile] = []
    var extendedConfig: ExtendedConfig?
    var themes: [ThemeFile] = []
    var plugins: [PluginInfo] = []
    var configLoading: Bool = false

    // Canon data (per-project decision records; read-only viewer). canonData
    // holds the currently-viewed project's records; canonLoadedProjectId lets the
    // session-event piggyback know which project's canon to refresh live.
    var canonData: CanonData?
    var canonDetectedProjectIds: Set<String> = []
    /// Canon install eligibility per project id (containers/subdirs are not their
    /// own install targets). Refreshed by `refreshCanonDetection`.
    private(set) var canonClassification: [String: CanonTargetKind] = [:]
    private var canonLoadedProjectId: String?

    /// Ids whose classification is `.installable` — the only projects the Canon
    /// rail offers canon on. Non-git leaf folders qualify; containers and repo
    /// subdirs do not.
    var canonEligibleProjectIds: Set<String> {
        Set(canonClassification.compactMap { id, kind in
            if case .installable = kind { return id } else { return nil }
        })
    }

    /// Projects shown in the Canon rail: one clean row per installable canonical
    /// root. Other rails keep using the full `projects` list.
    var canonRailProjects: [Project] {
        let eligible = canonEligibleProjectIds
        return projects.filter { eligible.contains($0.id) }
    }

    // Cowork data (Claude desktop app's agentic mode, separate from Claude Code)
    var coworkAvailability: CoworkAvailability = .unknown
    var coworkSessions: [CoworkSession] = []
    var coworkParsedSessionsByID: [String: ParsedSession] = [:]
    /// Billing summaries synthesized per Cowork session via parseMetadata.
    /// Consumed ONLY by the menu bar popover (todaySessions/recentSessions/
    /// activeSessions). Must never be merged into allSessionsWithProjects,
    /// sessionsByProject, recomputeAnalytics, or recomputeDataCoverage.
    var coworkSummaries: [SessionSummary] = []
    var coworkLoading: Bool = false

    // Observability data
    var subagentTree: SubagentNode? = nil
    var sessionBadges: [String: SessionBadgeData] = [:]

    // File changes data (session-detail Files tab). fileChangeSet.sessionKey
    // identifies which session it belongs to; the view ignores a mismatch.
    var fileChangeSet: FileChangeSet?
    var fileChangesLoading: Bool = false
    var fileDiskStates: [String: FileDiskState] = [:]

    // Request anatomy (session-detail Context tab). requestAnatomy.sessionKey
    // identifies which session it belongs to; the view ignores a mismatch.
    var requestAnatomy: RequestAnatomy?
    var requestAnatomyLoading: Bool = false

    // Lint data
    var lintResults: [LintResult] = []
    var lintSummary: LintSummary = .empty
    var lintLoading: Bool = false
    var secretScanLoading: Bool = false

    /// Set to true while HardeningInstaller is mid-install/revert/uninstall.
    /// ClaudeFileWatcher's lint-trigger pipelines short-circuit when this is set
    /// to avoid linting against a partially-written settings.json or CLAUDE.md.
    /// Use `setInstallInProgress(_:)` to flip; it also informs the file watcher
    /// so config events are dropped at the source.
    private(set) var installInProgress: Bool = false

    /// Toggle the install-in-progress flag. MainActor-isolated; also pushes the
    /// state into ClaudeFileWatcher so its FSEvents callback skips configChanged
    /// emissions while the installer is mid-mutation.
    func setInstallInProgress(_ value: Bool) {
        installInProgress = value
        watcher.setInstallInProgress(value)
    }

    // Real-time secret alert
    var activeSecretAlert: SecretAlert?
    var onSecretAlert: ((SecretAlert) -> Void)?
    private var alertedSecrets: [String] = [] {
        didSet { Self.persistAlertedSecrets(alertedSecrets) }
    }

    private static let alertedSecretsKey = "alertedSecretValues"
    private static let alertedSecretsCap = 200

    private static func loadAlertedSecrets() -> [String] {
        let array = UserDefaults.standard.stringArray(forKey: alertedSecretsKey) ?? []
        return Array(array.suffix(alertedSecretsCap))
    }

    private static func persistAlertedSecrets(_ secrets: [String]) {
        UserDefaults.standard.set(secrets, forKey: alertedSecretsKey)
    }

    // Cost alerts: owned by the app, evaluated at the end of recomputeAnalytics().
    @ObservationIgnored var costAlertService: CostAlertService?
    // Session lifecycle notifications: owned by the app, fed spool events and
    // per-session activity from handleFileChange.
    @ObservationIgnored var sessionNotificationService: SessionNotificationService?
    // Canon: owned by the app. The lint pipeline consults it for per-project
    // opt-in gating and the bundled protocol version.
    @ObservationIgnored var canonService: CanonService?
    /// The first Cowork merge adds lifetime totals in one jump; it must
    /// rebaseline the spend ledger, not enter the rolling window.
    @ObservationIgnored private var coworkMergedIntoCostLedger = false

    // Lint caching
    private var lintResultsValid: Bool = false

    var realtimeSecretScanEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(realtimeSecretScanEnabled, forKey: Self.realtimeSecretScanKey)
        }
    }

    private static let realtimeSecretScanKey = "realtimeSecretScanEnabled"

    // Appearance
    var appearance: AppAppearance = .system

    var monochromeMenuBarIcon: Bool = false {
        didSet {
            UserDefaults.standard.set(monochromeMenuBarIcon, forKey: Self.monochromeMenuBarIconKey)
        }
    }

    /// Live-session count badge next to the menu bar icon. Off by default.
    var showMenuBarSessionCount: Bool = false {
        didSet {
            UserDefaults.standard.set(showMenuBarSessionCount, forKey: Self.showMenuBarSessionCountKey)
        }
    }

    var fleetGroupByProject: Bool = false {
        didSet {
            UserDefaults.standard.set(fleetGroupByProject, forKey: Self.fleetGroupByProjectKey)
        }
    }

    private static let monochromeMenuBarIconKey = "monochromeMenuBarIcon"
    private static let showMenuBarSessionCountKey = "showMenuBarSessionCount"
    private static let fleetGroupByProjectKey = "fleetGroupByProject"
    private static let pricingProviderKey = "pricingProvider"
    private static let pricingRegionKey = "pricingRegion"

    // Pricing configuration. Persisted: these feed the summary cache's
    // invalidation key, so a value that silently reset on every launch would
    // report list price until the user revisited Settings, then wipe and
    // reindex the whole cache when they did.
    var pricingProvider: PricingProvider = .anthropic {
        didSet { UserDefaults.standard.set(pricingProvider.rawValue, forKey: Self.pricingProviderKey) }
    }
    var pricingRegion: VertexRegion = .global {
        didSet { UserDefaults.standard.set(pricingRegion.rawValue, forKey: Self.pricingRegionKey) }
    }

    /// An organization's contracted rates from managed settings, resolved once
    /// at launch before the first scan. Empty on an unmanaged machine, where
    /// the resolved table is byte-identical to the built-in one.
    @ObservationIgnored private(set) var managedPricing: ManagedPricingOverride = .none

    var pricingTable: [String: ModelPricing] {
        PricingTables.resolvedTable(
            provider: pricingProvider, region: pricingRegion, managed: managedPricing
        )
    }

    private let claudeDir: URL
    private let parser = SessionParser()
    private let cache = SessionCache()
    /// Persistent summary cache. nil when SQLite is unavailable (corruption
    /// recovery failed twice), in which case every scan degrades to the
    /// full-parse behavior this cache replaced.
    @ObservationIgnored private var summaryStore: SessionSummaryStore?
    /// User data (bookmarks, notes) in its own `user.sqlite`; nil when it could
    /// not be opened, in which case bookmarking is unavailable this launch.
    /// Opened lazily by `loadBookmarks()` (SessionStore+Bookmarks).
    @ObservationIgnored var bookmarkStore: BookmarkStore?
    /// Every bookmark, newest first, plus the lookups the chat rows and
    /// sidebar read per row. All three change together in `applyBookmarks`.
    var bookmarks: [Bookmark] = []
    var bookmarkedUuids: [String: Set<String>] = [:]
    var bookmarkCountsBySession: [String: Int] = [:]
    /// One-shot "scroll this session's chat to this record", set when a
    /// bookmark is opened from the sidebar or the command palette.
    var requestedScrollTarget: RequestedScrollTarget?
    /// The in-flight scan/reconcile pipeline. Rescans cancel-and-AWAIT it
    /// before recomputing global keys so a straggler batch upsert can never
    /// land after a global-key wipe and resurrect stale-priced rows.
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// Continued sessions (a conversation handed off to a background job):
    /// job session id → parent transcript, from the parents'
    /// `continuedInSessionId`. Feeds the parser and the cache fingerprints.
    @ObservationIgnored private var continuationParents: [String: URL] = [:]
    /// Job id → memo key of the parent link it was last re-read for (see
    /// `ContinuationEngine.needsReread`), so an unreadable parent can't loop.
    @ObservationIgnored private var continuationRereads: [String: String] = [:]
    private let watcher: ClaudeFileWatcher
    private let plansService: PlansService
    private let tasksJobsService: TasksJobsService
    private let registryService: SessionRegistryService
    private let insightsService: InsightsService
    private let timelineService: TimelineService
    private let configService: ConfigService
    private let linterService = ConfigLinterService()
    private let fileChangesService = FileChangesService()
    private let requestAnatomyService = RequestAnatomyService()
    private let coworkService = CoworkService()
    private let coworkWatcher = CoworkFileWatcher(supportDir: CoworkService.defaultSupportDir)
    private var cancellables = Set<AnyCancellable>()

    /// All sessions flattened with their project. Built once per change to
    /// `projects`/`sessionsByProject`: the analytics, fleet and popover paths
    /// each read it several times per transcript append, and rebuilding it
    /// copied every summary on every read.
    @ObservationIgnored private var sessionIndexCache: [(session: SessionSummary, project: Project)]?

    var allSessionsWithProjects: [(session: SessionSummary, project: Project)] {
        // Read both inputs through their accessors even on a cache hit so
        // observing views still register the dependency.
        let projects = self.projects
        let sessionsByProject = self.sessionsByProject
        if let cached = sessionIndexCache { return cached }
        var result: [(session: SessionSummary, project: Project)] = []
        for project in projects {
            if let sessions = sessionsByProject[project.id] {
                for session in sessions {
                    result.append((session, project))
                }
            }
        }
        sessionIndexCache = result
        return result
    }

    var globalFilterActive: Bool {
        globalFilterProjectId != nil || globalFilterRange != .all
    }

    private var globalFilterDateBounds: (from: Date?, to: Date?) {
        globalFilterRange.dateRange(customFrom: globalFilterCustomFrom, customTo: globalFilterCustomTo)
    }

    private func withinGlobalFilterDateBounds(_ date: Date?) -> Bool {
        let bounds = globalFilterDateBounds
        guard bounds.from != nil || bounds.to != nil else { return true }
        guard let date else { return false }
        if let from = bounds.from, date < from { return false }
        if let to = bounds.to, date >= to { return false }
        return true
    }

    /// Sessions of one project narrowed by the global filter. Shared by
    /// `filteredProjects` and `filteredSessionsByProject` so each project's
    /// sessions are only ever scanned once per access, not once per project
    /// per access (the latter made a prior version of this O(projects × sessions)).
    private func filteredSessions(inProject projectId: String) -> [SessionSummary] {
        guard let sessions = sessionsByProject[projectId] else { return [] }
        if let selected = globalFilterProjectId, selected != projectId { return [] }
        return sessions.filter { withinGlobalFilterDateBounds(ISO8601.parse($0.lastTimestamp)) }
    }

    /// Projects and sessions narrowed by the global filter. Sessions/Tools
    /// sidebars read these instead of `projects`/`sessionsByProject` directly;
    /// the base collections stay untouched so the popover is unaffected.
    var filteredProjects: [Project] {
        guard globalFilterActive else { return projects }
        return projects.filter { project in
            (globalFilterProjectId == nil || globalFilterProjectId == project.id) &&
            !filteredSessions(inProject: project.id).isEmpty
        }
    }

    var filteredSessionsByProject: [String: [SessionSummary]] {
        guard globalFilterActive else { return sessionsByProject }
        var result: [String: [SessionSummary]] = [:]
        for projectId in sessionsByProject.keys {
            let kept = filteredSessions(inProject: projectId)
            if !kept.isEmpty { result[projectId] = kept }
        }
        return result
    }

    var filteredPlans: [PlanSummary] {
        guard globalFilterActive else { return plans }
        let selectedProjectName = globalFilterProjectId.flatMap { id in
            projects.first(where: { $0.id == id })?.name
        }
        return plans.filter { plan in
            if let selectedProjectName {
                guard let hint = plan.projectHint,
                      hint.localizedCaseInsensitiveContains(selectedProjectName) else { return false }
            }
            return withinGlobalFilterDateBounds(plan.createdAt)
        }
    }

    var filteredTimelineEntries: [HistoryEntry] {
        guard globalFilterActive else { return timelineEntries }
        return timelineEntries.filter { entry in
            if let selected = globalFilterProjectId {
                let matchesProjectId = entry.projectId == selected
                let matchesProjectPath = entry.project?.localizedCaseInsensitiveContains(selected) ?? false
                guard matchesProjectId || matchesProjectPath else { return false }
            }
            return withinGlobalFilterDateBounds(entry.timestamp)
        }
    }

    /// Today's sessions (CLI + Cowork; Cowork rows carry isCowork = true).
    /// Stored, like `recentSessions`/`activeSessions`/today's totals, and
    /// refreshed by `rebuildFleet()`: as computed properties the popover body
    /// walked and date-parsed the whole corpus six times per store change.
    private(set) var todaySessions: [SessionSummary] = []

    /// A session counts as "active" if its last activity was within this many
    /// seconds. Shared by the Active Sessions card (< threshold), the menu bar
    /// dot (`checkActiveSession`), and `recentSessions` (>= threshold) so the
    /// active/recent boundary can never drift out of sync.
    nonisolated static let activeThreshold: TimeInterval = 60

    /// Recent sessions (last 3, any date, CLI + Cowork). Subagents are filtered
    /// out — their UUID titles would push real top-level sessions out of the
    /// popover's list. Currently-active sessions are excluded too: they already
    /// show in the Active Sessions card, so Recent complements it, never mirrors it.
    private(set) var recentSessions: [SessionSummary] = []

    /// LOCAL calendar day (YYYY-MM-DD) of now, matching the day keys the parser
    /// stamps on each `DailyContribution`.
    private static let localDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// Today's stats. Only the cost/tokens billed *today* are counted, not the whole
    /// lifetime of a session that merely happens to be active today: a `/resume` of an
    /// older session must not pull its earlier-day spend into today's total.
    private(set) var todayTokens: Int = 0

    private(set) var todayCost: Double = 0

    private func refreshSessionLists(now: Date) {
        let all = allSessionsWithProjects.map(\.session) + coworkSummaries
        let startOfToday = Calendar.current.startOfDay(for: now)
        let liveIds = Set(registryEntries.map(\.sessionId))

        var today: [SessionSummary] = []
        var active: [SessionSummary] = []
        var recent: [SessionSummary] = []
        for session in all {
            let date = ISO8601.parse(session.lastTimestamp)
            if let date, date >= startOfToday { today.append(session) }
            guard !session.isSubagent else { continue }
            let age = date.map { now.timeIntervalSince($0) }
            if liveIds.contains(session.id) || (age.map { $0 < Self.activeThreshold } ?? false) {
                active.append(session)
            }
            if age.map({ $0 >= Self.activeThreshold }) ?? true {
                // Keep only the three newest; sorting the whole corpus for
                // three rows was the single largest cost of this pass.
                if recent.count < 3 || session.lastTimestamp > recent[2].lastTimestamp {
                    recent.append(session)
                    recent.sort { $0.lastTimestamp > $1.lastTimestamp }
                    if recent.count > 3 { recent.removeLast() }
                }
            }
        }

        let totals = Self.dayTotals(sessions: today, dayKey: Self.localDayFormatter.string(from: now))
        todaySessions = today
        todayTokens = totals.tokens
        todayCost = totals.cost
        activeSessions = active
        recentSessions = recent
    }

    /// Pure fold of one calendar day's billed tokens/cost across a pre-merged
    /// session list. nonisolated + static so unit tests can call it without
    /// constructing a SessionStore (whose init spawns watchers and scans).
    nonisolated static func dayTotals(
        sessions: [SessionSummary],
        dayKey: String
    ) -> (tokens: Int, cost: Double) {
        var tokens = 0
        var cost = 0.0
        for session in sessions {
            for day in session.dailyContributions where day.date == dayKey {
                tokens += day.inputTokens + day.outputTokens
                cost += day.estimatedCost
            }
        }
        return (tokens, cost)
    }

    /// Pure fold of one calendar month's billed tokens/cost. `monthKey` is
    /// "yyyy-MM"; day keys are "yyyy-MM-dd", so a prefix match selects the month.
    nonisolated static func monthTotals(
        sessions: [SessionSummary],
        monthKey: String
    ) -> (tokens: Int, cost: Double) {
        var tokens = 0
        var cost = 0.0
        for session in sessions {
            for day in session.dailyContributions where day.date.hasPrefix(monthKey) {
                tokens += day.inputTokens + day.outputTokens
                cost += day.estimatedCost
            }
        }
        return (tokens, cost)
    }

    /// Sessions eligible for the per-session cost alert: activity within the
    /// last 30 minutes, or listed in `alwaysInclude` (live agents with a
    /// budget), subagents excluded (their UUID titles make useless alerts;
    /// fan-out spend is the rolling rule's job).
    nonisolated static func recentSessionFigures(
        sessions: [SessionSummary],
        now: Date,
        alwaysInclude: Set<String> = [],
        registry: [String: RegistryEntry] = [:]
    ) -> [CostSessionFigure] {
        sessions.compactMap { session in
            guard !session.isSubagent else { return nil }
            if !alwaysInclude.contains(session.id) {
                guard let date = ISO8601.parse(session.lastTimestamp),
                      now.timeIntervalSince(date) < 30 * 60 else { return nil }
            }
            return CostSessionFigure(
                id: session.id,
                title: session.title,
                cost: session.estimatedCost,
                tokens: session.totalInputTokens + session.totalOutputTokens,
                projectId: session.isCowork ? nil : session.projectId,
                focusNeedle: session.isCowork ? nil
                    : (registry[session.id]?.cwdFolderName ?? decodeProjectName(session.projectId))
            )
        }
    }

    func clearAlertedSecrets() {
        alertedSecrets.removeAll()
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.claudeDir = home.appendingPathComponent(".claude")
        self.watcher = ClaudeFileWatcher(claudeDir: claudeDir)
        self.plansService = PlansService(claudeDir: claudeDir)
        self.tasksJobsService = TasksJobsService(claudeDir: claudeDir)
        self.registryService = SessionRegistryService(claudeDir: claudeDir)
        self.insightsService = InsightsService(claudeDir: claudeDir)
        self.timelineService = TimelineService(claudeDir: claudeDir)
        self.configService = ConfigService(claudeDir: claudeDir)
        self.alertedSecrets = Self.loadAlertedSecrets()

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.realtimeSecretScanKey) == nil {
            self.realtimeSecretScanEnabled = true
            defaults.set(true, forKey: Self.realtimeSecretScanKey)
        } else {
            self.realtimeSecretScanEnabled = defaults.bool(forKey: Self.realtimeSecretScanKey)
        }
        self.monochromeMenuBarIcon = defaults.bool(forKey: Self.monochromeMenuBarIconKey)
        self.showMenuBarSessionCount = defaults.bool(forKey: Self.showMenuBarSessionCountKey)
        self.fleetGroupByProject = defaults.bool(forKey: Self.fleetGroupByProjectKey)

        // Both must be settled before performInitialScan() below: the scan's
        // global-key check hashes the resolved rate table, and getting there
        // with the wrong provider or without the managed override would index
        // the corpus at the wrong price and wipe it on the next launch.
        if let raw = defaults.string(forKey: Self.pricingProviderKey),
           let provider = PricingProvider(rawValue: raw) {
            self.pricingProvider = provider
        }
        if let raw = defaults.string(forKey: Self.pricingRegionKey),
           let region = VertexRegion(rawValue: raw) {
            self.pricingRegion = region
        }
        self.managedPricing = ManagedPricingOverride.parse(
            managedSettings: ConfigService.loadManagedSettings()
        )

        setupWatcher()
        setupCoworkWatcher()
        performInitialScan()
        Task { await loadCowork() }
        Task { await reloadRegistry() }
    }

    private func setupWatcher() {
        watcher.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                guard let self else { return }
                Task {
                    await self.handleFileChange(change)
                }
            }
            .store(in: &cancellables)

        // Debounced config reload: collapse bursts of distinct settings.json /
        // plugin manifest events into a single loadConfig call. The watcher itself
        // already debounces per-path at 300ms; this debounces across paths so
        // editing 3 different files doesn't trigger 3 sequential 6-step reloads.
        watcher.changes
            .compactMap { change -> Void? in
                if case .configChanged = change { return () }
                return nil
            }
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.loadConfig(projectId: self.selectedAnalyticsProjectId)
                    await self.recomputeDataCoverage()   // picks up cleanupPeriodDays edits
                }
            }
            .store(in: &cancellables)

        // Debounced insights reload: one /insights run writes up to 50 facet
        // files plus their session-meta, so collapse the burst into one load.
        // This is what refreshes the Insights tab while it is on screen.
        watcher.changes
            .compactMap { change -> Void? in
                if case .insightsChanged = change { return () }
                return nil
            }
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.loadInsights()
                }
            }
            .store(in: &cancellables)

        // Canon liveness (hybrid): canon files live in the repo working tree,
        // outside the watched ~/.claude/ tree, so they can't be watched directly.
        // Instead, piggyback on session events — when a session in the currently
        // viewed canon project updates (exactly when Claude appends records),
        // refresh that project's records. projectId is derived off the publish
        // thread; the loaded-project check runs on main to avoid a data race.
        watcher.changes
            .compactMap { change -> String? in
                switch change {
                case .sessionUpdated(let url), .sessionCreated(let url):
                    return Self.projectId(for: url)
                default:
                    return nil
                }
            }
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] projectId in
                guard let self else { return }
                Task {
                    if self.canonLoadedProjectId == projectId {
                        await self.loadCanon(projectId: projectId)
                    }
                }
            }
            .store(in: &cancellables)

        if !watcher.start() {
            NSLog("[Claudoscope] File watcher failed to start. File changes will not be detected.")
        }
    }

    private func setupCoworkWatcher() {
        coworkWatcher.changes
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.loadCowork() }
            }
            .store(in: &cancellables)

        if !coworkWatcher.start() {
            // Cowork directory may not exist (Claude desktop app not installed).
            // Not an error; the rail will simply remain hidden.
        }
    }

    /// Reload Cowork availability + sessions + parsed transcripts + popover
    /// summaries. Concurrency cap of 8 mirrors ProjectScanner. Map replacement
    /// is atomic at the end so the UI never sees a half-populated state.
    func loadCowork(rebaselineCostLedger: Bool = false) async {
        coworkLoading = true
        let (availability, sessions) = await coworkService.loadSessions()
        let table = pricingTable

        var parsedMap: [String: ParsedSession] = [:]
        var summaries: [SessionSummary] = []
        await withTaskGroup(of: (String, ParsedSession?, SessionSummary?).self) { group in
            var inFlight = 0
            var iterator = sessions.makeIterator()
            while let session = iterator.next() {
                if inFlight >= 8 {
                    if let result = await group.next() {
                        if let parsed = result.1 { parsedMap[result.0] = parsed }
                        if let summary = result.2 { summaries.append(summary) }
                    }
                    inFlight -= 1
                }
                group.addTask { [coworkService] in
                    let data = await coworkService.loadSessionData(for: session, pricingTable: table)
                    return (session.id, data?.parsed, data?.summary)
                }
                inFlight += 1
            }
            for await (id, parsed, summary) in group {
                if let parsed { parsedMap[id] = parsed }
                if let summary { summaries.append(summary) }
            }
        }
        summaries.sort { $0.lastTimestamp > $1.lastTimestamp }

        self.coworkAvailability = availability
        self.coworkSessions = sessions
        self.coworkParsedSessionsByID = parsedMap
        self.coworkSummaries = summaries
        self.coworkLoading = false

        // Cowork totals contribute to the Analytics page's "Est. Cost" card.
        // Recompute so the breakdown stays in sync when sessions land or change.
        let firstCoworkMerge = !coworkMergedIntoCostLedger
        coworkMergedIntoCostLedger = true
        rebuildFleet()
        recomputeAnalytics(rebaselineCostLedger: rebaselineCostLedger || firstCoworkMerge)
    }

    private func performInitialScan() {
        scanTask = Task {
            await self.runScanPipeline(hydrateFirst: true)
        }
    }

    /// The launch/rescan pipeline: open the summary cache, apply global
    /// invalidation keys, hydrate the UI from cached rows (launch only), then
    /// reconcile disk against the cache in the background, parsing only
    /// changed files. With no cache (open failure) the reconcile degenerates
    /// to the full parse this app always did.
    private func runScanPipeline(hydrateFirst: Bool) async {
        if summaryStore == nil {
            summaryStore = SessionSummaryStore.open(at: SessionSummaryStore.defaultURL())
        }
        if bookmarkStore == nil {
            await loadBookmarks()
        }

        scanSessionsProcessed = 0
        scanSessionsTotal = 0

        // Global keys: any mismatch (parser version bump, pricing rates or
        // provider/region change, timezone change) wipes all cached rows so
        // the reconcile below reparses everything.
        if let store = summaryStore {
            let keys = SessionSummaryStore.GlobalCacheKeys(
                parserVersion: SessionParser.parserVersion,
                pricingKey: PricingTables.cacheKey(
                    provider: pricingProvider, region: pricingRegion, managed: managedPricing
                ),
                tzIdentifier: TimeZone.current.identifier
            )
            do {
                let wiped = try await store.checkAndApplyGlobalKeys(keys)
                if wiped {
                    NSLog("[Claudoscope] SummaryCache: global keys changed, cache wiped for reindex")
                }
            } catch {
                NSLog("[Claudoscope] SummaryCache: global key check failed: %@", error.localizedDescription)
            }
            try? await store.pruneWaits(startedBefore: Date().addingTimeInterval(-Self.fleetWaitRetention))
            if let open = try? await store.fetchOpenWaits() {
                for wait in open {
                    openWaitStarts[wait.sessionId] = Date(timeIntervalSince1970: wait.startedAt)
                }
            }
            scheduleWaitStatsRefresh()
        }

        // Hydrate: first paint from SQLite before any JSONL is parsed. Only
        // on launch; a rescan already has a populated in-memory index.
        if hydrateFirst, let store = summaryStore {
            let hydrateStart = Date()
            do {
                let (rows, undecodable) = try await store.fetchAllForHydration()
                if !undecodable.isEmpty {
                    // A model field changed without a parserVersion bump.
                    // Drop the rows so they become plain misses below.
                    try? await store.delete(filePaths: undecodable)
                    NSLog("[Claudoscope] SummaryCache: dropped %d undecodable rows", undecodable.count)
                }
                if !rows.isEmpty {
                    var grouped: [String: [SessionSummary]] = [:]
                    for (projectDir, summary) in rows {
                        grouped[projectDir, default: []].append(summary)
                    }
                    for key in grouped.keys {
                        grouped[key]?.sort(by: ProjectScanner.sessionOrder)
                    }
                    let projectsDir = claudeDir.appendingPathComponent("projects")
                    var hydratedProjects: [Project] = grouped.map { dirName, sessions in
                        Project(
                            id: dirName,
                            name: decodeProjectName(dirName),
                            path: projectsDir.appendingPathComponent(dirName).path,
                            sessionCount: sessions.count
                        )
                    }
                    hydratedProjects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

                    // isReconciling BEFORE the recompute: cost alerts must not
                    // evaluate against hydrated (possibly stale) totals. They
                    // run exactly once, at pipeline end, on complete data.
                    self.isReconciling = true
                    self.projects = hydratedProjects
                    self.sessionsByProject = grouped
                    self.continuationParents = ContinuationEngine.parents(
                        in: grouped, transcriptURL: self.transcriptURL(projectId:sessionId:)
                    )
                    self.isLoading = false
                    self.rebuildFleet()
                    self.recomputeAnalytics()
                    Task { await self.recomputeDataCoverage() }
                    NSLog("[Claudoscope] SummaryCache: hydrated %d sessions in %.0f ms",
                          rows.count, Date().timeIntervalSince(hydrateStart) * 1000)
                }
            } catch {
                NSLog("[Claudoscope] SummaryCache: hydration failed (%@), falling back to full scan",
                      error.localizedDescription)
            }
        }

        // Cold path (no rows) keeps isLoading = true, so launch UX is
        // unchanged; rescans need the flag for the banner and alert gate.
        self.isReconciling = true

        let scanner = ProjectScanner(
            claudeDir: claudeDir,
            parser: parser,
            pricingTable: pricingTable
        )
        let reconcileStart = Date()
        let liveKeys = await scanner.reconcile(
            store: summaryStore,
            continuationParents: continuationParents,
            onProgress: { [weak self] processed, total in
                self?.scanSessionsProcessed = processed
                self?.scanSessionsTotal = total
            },
            applyDelta: { [weak self] delta in
                guard let self else { return }
                for upsert in delta.upserts {
                    self.applySummary(upsert.summary, projectId: upsert.projectDir)
                }
                for deletion in delta.deletions {
                    self.removeSummary(projectId: deletion.projectDir, sessionId: deletion.sessionId)
                }
            }
        )

        if Task.isCancelled {
            // A rescan superseded this run; it owns the flag transitions now.
            return
        }

        // Ghost purge: in-memory entries with neither a file nor a cache row
        // (e.g. watcher inserts made while the cache was unavailable).
        for (projectId, sessions) in sessionsByProject {
            for session in sessions
            where !liveKeys.contains(.init(projectDir: projectId, sessionId: session.id)) {
                removeSummary(projectId: projectId, sessionId: session.id)
            }
        }

        // Finalize: one sort pass and fresh session counts.
        let projectsDir = claudeDir.appendingPathComponent("projects")
        var finalProjects: [Project] = []
        for (projectId, var sessions) in sessionsByProject {
            sessions.sort(by: ProjectScanner.sessionOrder)
            sessionsByProject[projectId] = sessions
            finalProjects.append(Project(
                id: projectId,
                name: decodeProjectName(projectId),
                path: projectsDir.appendingPathComponent(projectId).path,
                sessionCount: sessions.count
            ))
        }
        finalProjects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.projects = finalProjects

        if let store = summaryStore {
            try? await store.setLastFullScanAt(Date())
        }

        NSLog("[Claudoscope] SummaryCache: reconcile finished in %.0f ms (%d changed of %d live files)",
              Date().timeIntervalSince(reconcileStart) * 1000, scanSessionsTotal, liveKeys.count)

        self.isReconciling = false
        self.isLoading = false
        self.rebuildFleet()
        // Rebaseline ALWAYS: on a warm launch the reconcile delta can be a
        // week of appends, which the rolling spend ledger would misread as a
        // burst; on a cold launch the first observe self-baselines anyway.
        self.recomputeAnalytics(rebaselineCostLedger: true)
        await self.recomputeDataCoverage()
    }

    private func handleFileChange(_ change: FileChange) async {
        switch change {
        case .sessionUpdated(let url), .sessionCreated(let url):
            let sessionId = url.deletingPathExtension().lastPathComponent
            let projectId = Self.projectId(for: url)

            // The parse can wait behind the throttle; a copy cached before
            // this write must not be served meanwhile.
            await cache.invalidate(sessionId)
            await refreshThrottle.request(url.path) { [weak self] in
                await self?.refreshSession(url: url, sessionId: sessionId, projectId: projectId) ?? .zero
            }

            // Invalidate lint cache so next Config Health visit rescans
            self.lintResultsValid = false

            // Real-time secret scan: check last 50 lines for secrets
            await scanForRealtimeSecrets(url: url, sessionId: sessionId, projectId: projectId)

        case .sessionDeleted(let url):
            let sessionId = url.deletingPathExtension().lastPathComponent
            let projectId = Self.projectId(for: url)

            refreshThrottle.cancelPending(url.path)
            await cache.invalidate(sessionId)
            self.removeSummary(projectId: projectId, sessionId: sessionId)
            if let store = summaryStore {
                try? await store.delete(filePaths: [url.path])
            }

            self.lintResultsValid = false
            fleetHookEvents[sessionId] = nil
            registryExits[sessionId] = nil
            closeWait(sessionId: sessionId)
            self.scheduleDerivedRefresh()
            // The known-id set shrank; the coverage badge must reflect it.
            await self.recomputeDataCoverage()

        case .notificationEvent(let url):
            // Capture the fleet state change first: the notification service
            // deletes the spool file, and drops it unread when delivery is off.
            recordHookEvent(from: url)
            sessionNotificationService?.handleSpoolFile(url)

        case .registryChanged:
            await reloadRegistry()

        case .configChanged:
            // Handled by the debounced config-reload pipeline in setupWatcher().
            break

        case .insightsChanged:
            // Handled by the debounced insights-reload pipeline in setupWatcher().
            break

        case .mustRescan:
            rescanAllSessions()
        }
    }

    @ObservationIgnored private let refreshThrottle = TranscriptRefreshThrottle()

    /// Re-parses one changed transcript and applies what follows from it.
    /// Returns the parse time, which sets how long the throttle rests.
    private func refreshSession(url: URL, sessionId: String, projectId: String) async -> Duration {
        do {
            let isNew = sessionsByProject[projectId]?.contains { $0.id == sessionId } != true
            let (summary, identity, parseTime) = try await parseAndApply(url: url, sessionId: sessionId, projectId: projectId)

            // Give the notification service the session title (subagents
            // skipped inside) so "your turn" and block banners can show it.
            self.sessionNotificationService?.noteActivity(
                sessionId: summary.id,
                isSubagent: summary.isSubagent,
                title: summary.title
            )

            // Transcript activity after a hook event means the user
            // answered; drop the event so the card leaves the queue.
            if let event = fleetHookEvents[summary.id],
               FleetStateEngine.hookEventIsStale(
                   event, lastTimestamp: summary.lastTimestamp,
                   registry: registryEntries.first { $0.sessionId == summary.id }) {
                fleetHookEvents[summary.id] = nil
            }
            if let start = openWaitStarts[summary.id],
               let last = ISO8601.parse(summary.lastTimestamp), last > start {
                closeWait(sessionId: summary.id)
            }
            if let exit = registryExits[summary.id],
               let last = ISO8601.parse(summary.lastTimestamp), last > exit.at {
                registryExits[summary.id] = nil
            }
            self.scheduleDerivedRefresh()
            // A brand-new transcript can close a coverage gap (a previously
            // missing history session now has a file); recompute for
            // new ids only — plain updates don't change the known-id set.
            if isNew {
                await self.recomputeDataCoverage()
            }

            await writeThrough(summary, url: url, projectId: projectId, identity: identity)
            return parseTime
        } catch {
            NSLog("[Claudoscope] Watcher: failed to parse session %@ in project %@: %@",
                  sessionId, projectId, error.localizedDescription)
            return .zero
        }
    }

    @ObservationIgnored private var derivedRefreshTask: Task<Void, Never>?
    static let derivedRefreshDelay: Duration = .seconds(1)

    /// A streaming session appends several times a second, and the fleet and
    /// analytics rebuilds are each linear in the whole corpus. The summary is
    /// applied immediately; these derived views follow at most once per
    /// second, shared across every session that is writing.
    private func scheduleDerivedRefresh() {
        guard derivedRefreshTask == nil else { return }
        derivedRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.derivedRefreshDelay)
            guard let self, !Task.isCancelled else { return }
            self.derivedRefreshTask = nil
            self.rebuildFleet()
            self.recomputeAnalytics()
        }
    }

    /// Project directory id for a session file: the path component right
    /// after "projects" (subagent files live two levels deeper).
    nonisolated private static func projectId(for url: URL) -> String {
        let components = url.pathComponents
        if let idx = components.lastIndex(of: "projects"), idx + 1 < components.count {
            return components[idx + 1]
        }
        return url.deletingLastPathComponent().lastPathComponent
    }

    /// Parses one transcript, against its parent when it is a continued
    /// session, and applies the summary. Returns the pre-parse fingerprint for
    /// `writeThrough` and how long the parse ran.
    private func parseAndApply(
        url: URL, sessionId: String, projectId: String
    ) async throws -> (summary: SessionSummary, identity: SessionSummaryStore.FileIdentity?, parseTime: Duration) {
        await cache.invalidate(sessionId)
        let parent = continuationParents[sessionId]
        // Fingerprint BEFORE parsing: bytes appended mid-parse would
        // otherwise be recorded as already cached. A pre-parse identity is
        // at worst stale, which self-heals on the next reconcile.
        let identity = SessionSummaryStore.statIdentity(for: url, continuationParent: parent)
        let (summary, parseTime) = try await parser.timedParseMetadata(
            url: url, sessionId: sessionId, pricingTable: pricingTable, continuationParent: parent
        )
        // applySummary re-reads state after the await so concurrent
        // handlers (or a rescan) that completed during the suspension
        // don't get clobbered.
        applySummary(summary, projectId: projectId)
        return (summary, identity, parseTime)
    }

    /// Write-through to the summary cache. Failures are non-fatal: memory
    /// stays authoritative and the next reconcile heals.
    private func writeThrough(
        _ summary: SessionSummary, url: URL, projectId: String, identity: SessionSummaryStore.FileIdentity?
    ) async {
        guard let store = summaryStore, let identity else { return }
        do {
            let record = try SessionSummaryRecord.make(
                summary: summary,
                filePath: url.path,
                projectDir: projectId,
                identity: identity
            )
            try await store.upsert([record])
        } catch {
            NSLog("[Claudoscope] SummaryCache: upsert failed for %@: %@",
                  summary.id, error.localizedDescription)
        }
    }

    /// A session's main transcript: `~/.claude/projects/<projectId>/<sessionId>.jsonl`.
    private func transcriptURL(projectId: String, sessionId: String) -> URL {
        claudeDir.appendingPathComponent("projects")
            .appendingPathComponent(projectId)
            .appendingPathComponent("\(sessionId).jsonl")
    }

    /// Keeps `continuationParents` in step with a summary that was applied
    /// (`current`) or removed (`current == nil`), then re-reads any continued
    /// session whose parent link changed or that was parsed against the wrong
    /// parent (a reconcile can parse a job before it has seen the parent).
    private func noteContinuation(previous: SessionSummary?, current: SessionSummary?, projectId: String) {
        let oldJob = previous?.continuedInSessionId
        let newJob = current?.continuedInSessionId
        if let oldJob, oldJob != newJob {
            continuationParents[oldJob] = nil
            // The memo guards one link; once that link is gone, a parent that
            // comes back gets a fresh try.
            continuationRereads[oldJob] = nil
            rereadIfContinuationStale(jobId: oldJob)
        }
        if let current, let newJob {
            continuationParents[newJob] = transcriptURL(projectId: projectId, sessionId: current.id)
            rereadIfContinuationStale(jobId: newJob)
        }
        if let current {
            rereadIfContinuationStale(current, projectId: projectId)
        }
    }

    /// Looks the job up by id (it can live in any project) and re-reads it if
    /// it is stale. A job not loaded yet is checked when it is applied.
    private func rereadIfContinuationStale(jobId: String) {
        for (projectId, sessions) in sessionsByProject {
            if let job = sessions.first(where: { $0.id == jobId }) {
                rereadIfContinuationStale(job, projectId: projectId)
                return
            }
        }
    }

    /// Re-reads `job` against its current parent link when
    /// `ContinuationEngine.needsReread` says it is stale, recording the attempt.
    private func rereadIfContinuationStale(_ job: SessionSummary, projectId: String) {
        let linked = continuationParents[job.id]?.deletingPathExtension().lastPathComponent
        guard ContinuationEngine.needsReread(
            job, linkedParentId: linked, lastAttempt: continuationRereads[job.id]
        ) else { return }
        continuationRereads[job.id] = ContinuationEngine.attemptKey(linked)
        let url = transcriptURL(projectId: projectId, sessionId: job.id)
        Task {
            do {
                let (summary, identity, _) = try await self.parseAndApply(
                    url: url, sessionId: job.id, projectId: projectId
                )
                await self.writeThrough(summary, url: url, projectId: projectId, identity: identity)
                self.scheduleDerivedRefresh()
            } catch {
                NSLog("[Claudoscope] Continuation: failed to re-read %@: %@",
                      job.id, error.localizedDescription)
            }
        }
    }

    /// Insert-or-replace one summary in the in-memory index, creating its
    /// Project entry when needed. Shared by the watcher handler and the
    /// reconcile delta application; reads current state at call time, so it
    /// is safe after suspensions.
    private func applySummary(_ summary: SessionSummary, projectId: String) {
        var sessions = sessionsByProject[projectId] ?? []
        var previous: SessionSummary?
        if let idx = sessions.firstIndex(where: { $0.id == summary.id }) {
            previous = sessions[idx]
            sessions[idx] = summary
        } else {
            sessions.insert(summary, at: 0)
        }
        sessionsByProject[projectId] = sessions
        noteContinuation(previous: previous, current: summary, projectId: projectId)

        if !projects.contains(where: { $0.id == projectId }) {
            let project = Project(
                id: projectId,
                name: decodeProjectName(projectId),
                path: claudeDir.appendingPathComponent("projects").appendingPathComponent(projectId).path,
                sessionCount: sessions.count
            )
            projects.append(project)
            projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// Remove one summary from the in-memory index, dropping the Project
    /// entry when its last session goes.
    private func removeSummary(projectId: String, sessionId: String) {
        guard var sessions = sessionsByProject[projectId] else { return }
        let removed = sessions.first { $0.id == sessionId }
        sessions.removeAll { $0.id == sessionId }
        if sessions.isEmpty {
            sessionsByProject.removeValue(forKey: projectId)
            projects.removeAll { $0.id == projectId }
        } else {
            sessionsByProject[projectId] = sessions
        }
        noteContinuation(previous: removed, current: nil, projectId: projectId)
    }

    private let deltaTracker = DeltaTracker()

    private func scanForRealtimeSecrets(url: URL, sessionId: String, projectId: String) async {
        guard realtimeSecretScanEnabled else { return }
        guard let lines = deltaTracker.readDelta(of: url) else { return }

        let findings = await linterService.scanLinesForSecrets(lines)
        guard !findings.isEmpty else { return }

        let title = sessionsByProject[projectId]?
            .first(where: { $0.id == sessionId })?.title ?? sessionId
        let isSubagent = url.pathComponents.contains("subagents")

        for finding in findings {
            let masked = ConfigLinterService.maskSecret(finding.matchedText)
            guard !alertedSecrets.contains(masked) else { continue }
            alertedSecrets.append(masked)
            if alertedSecrets.count > Self.alertedSecretsCap {
                alertedSecrets.removeFirst(alertedSecrets.count - Self.alertedSecretsCap)
            }

            let alert = SecretAlert(
                checkId: finding.checkId,
                patternName: finding.patternName,
                maskedValue: masked,
                sessionTitle: title,
                projectId: projectId,
                sessionId: sessionId,
                isSubagent: isSubagent
            )
            activeSecretAlert = alert
            onSecretAlert?(alert)
        }
    }

    private func checkActiveSession() {
        hasActiveSession = !activeSessions.isEmpty
    }

    // MARK: - Fleet

    /// Sessions considered active right now: any with a live registry entry,
    /// plus any whose transcript moved within `activeThreshold`. Non-subagent,
    /// CLI and Cowork. Shared by the popover card, the menu bar and the board.
    private(set) var activeSessions: [SessionSummary] = []

    /// The checkout path encoded in a `~/.claude/projects/<id>` directory name.
    func resolveProjectPath(_ projectId: String) async -> String? {
        await configService.decodeProjectPath(projectId)
    }

    /// Re-reads the whole registry (a handful of files) and rebuilds the board.
    func reloadRegistry() async {
        let entries = await registryService.loadEntries()
        noteRegistryChange(to: entries)
        registryEntries = entries
        rebuildFleet()
    }

    private func rebuildFleet() {
        let now = Date()
        refreshSessionLists(now: now)
        let sessions = allSessionsWithProjects.map(\.session) + coworkSummaries
        fleetAgents = FleetStateEngine.buildAgents(
            sessions: sessions,
            registry: registryEntries,
            hookEvents: fleetHookEvents,
            exits: registryExits,
            now: now,
            activeThreshold: Self.activeThreshold,
            recentWindow: Self.fleetRecentWindow
        )
        attentionQueue = FleetStateEngine.attentionQueue(fleetAgents)
        let escalated = attentionQueue.contains { $0.isEscalated(now: now) }
        if escalated != fleetAttentionEscalated { fleetAttentionEscalated = escalated }
        checkActiveSession()
        syncLivenessSweep()
        scheduleWaitStatsRefresh()
    }

    /// Registry files are not reliably removed on exit, so while anything is
    /// live we re-probe pids every few seconds. The same sweep re-derives
    /// agents whose state moves with the clock alone (a non-live agent aging
    /// out of Working). It only refreshes the board; it never posts a
    /// notification.
    private func syncLivenessSweep() {
        let wanted = !registryEntries.isEmpty || FleetStateEngine.needsPeriodicRefresh(fleetAgents)
        guard wanted else {
            livenessTimer?.invalidate()
            livenessTimer = nil
            return
        }
        guard livenessTimer == nil else { return }
        livenessTimer = Timer.scheduledTimer(withTimeInterval: Self.livenessSweepInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let alive = self.registryEntries.filter { SessionRegistryService.isAlive(pid: $0.pid) }
                if alive.count != self.registryEntries.count {
                    self.noteRegistryChange(to: alive)
                    self.registryEntries = alive
                }
                self.rebuildFleet()
            }
        }
    }

    /// Remembers busy processes that disappeared (a crash or kill candidate)
    /// and forgets exits for sessions that came back.
    private func noteRegistryChange(to entries: [RegistryEntry]) {
        let current = FleetStateEngine.registryBySession(entries)
        let now = Date()
        for (sessionId, entry) in lastRegistryBySession where current[sessionId] == nil {
            if FleetStateEngine.isMidTurnExit(entry, hookEvent: fleetHookEvents[sessionId], registry: entries) {
                registryExits[sessionId] = RegistryExit(entry: entry, at: now)
            }
            // The process is gone or parked, so nobody is left to answer a pending
            // hook event; keeping it pinned the card in the queue for a day.
            fleetHookEvents[sessionId] = nil
            closeWait(sessionId: sessionId)
        }
        for (sessionId, entry) in current {
            registryExits[sessionId] = nil
            let wasWaiting = Self.registryWaitingStatuses.contains(lastRegistryBySession[sessionId]?.status ?? "")
            let isWaiting = Self.registryWaitingStatuses.contains(entry.status ?? "")
            if isWaiting && !wasWaiting {
                openWait(sessionId: sessionId, kind: "registry_waiting")
            } else if wasWaiting && !isWaiting {
                closeWait(sessionId: sessionId)
            }
        }
        lastRegistryBySession = current
    }

    private static let registryWaitingStatuses: Set<String> = ["waiting", "blocked", "needs_input"]

    /// Records the start of a wait, snapshotting the prompt cache so a late
    /// answer can be priced as a cold restart. Fire-and-forget.
    private func openWait(sessionId: String, kind: String) {
        guard let store = summaryStore, openWaitStarts[sessionId] == nil else { return }
        guard let summary = fleetAgents.first(where: { $0.id == sessionId })?.summary
            ?? sessionsByProject.values.lazy.flatMap({ $0 }).first(where: { $0.id == sessionId })
            ?? coworkSummaries.first(where: { $0.id == sessionId }) else { return }
        let now = Date()
        openWaitStarts[sessionId] = now
        let turn = summary.latestTurn
        let record = FleetWaitRecord(
            id: nil, sessionId: sessionId, projectId: summary.projectId, kind: kind,
            startedAt: now.timeIntervalSince1970, endedAt: nil,
            contextTokens: turn?.contextTokens, cacheTtlSeconds: turn?.cacheTTLSeconds,
            turnTimestamp: turn?.turnTimestamp.flatMap(ISO8601.parse)?.timeIntervalSince1970,
            model: summary.primaryModel
        )
        Task { try? await store.openWait(record) }
    }

    private func closeWait(sessionId: String) {
        guard let store = summaryStore, openWaitStarts.removeValue(forKey: sessionId) != nil else { return }
        let now = Date()
        Task {
            try? await store.closeWait(sessionId: sessionId, at: now)
            self.scheduleWaitStatsRefresh()
        }
    }

    /// Debounced read of today's waits into `fleetWaitStats`.
    private func scheduleWaitStatsRefresh() {
        guard let store = summaryStore else { return }
        waitStatsTask?.cancel()
        waitStatsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            let startOfDay = Calendar.current.startOfDay(for: now)
            guard let waits = try? await store.fetchWaits(startedAfter: startOfDay), !Task.isCancelled else { return }
            let stats = FleetWaitStats.summarize(waits, dayKey: ISO8601.localDayKey(for: now),
                                                 pricingTable: self.pricingTable)
            if stats != self.fleetWaitStats { self.fleetWaitStats = stats }
        }
    }

    /// Reads a hook spool payload (before the notification service deletes
    /// it) and records the session's latest state-changing event.
    private func recordHookEvent(from url: URL) {
        guard let data = try? Data(contentsOf: url),
              let event = SessionNotificationEngine.parseSpoolPayload(data) else { return }
        guard let kind = FleetStateEngine.classifyHookEvent(
            notificationType: event.notificationType,
            hookEventName: event.hookEventName,
            message: event.message
        ) else { return }
        fleetHookEvents[event.sessionId] = FleetHookEvent(
            kind: kind, message: event.message, receivedAt: Date(), cwd: event.cwd
        )
        rebuildFleet()
        let waitKind: String
        switch kind {
        case .permissionPrompt: waitKind = "permission"
        case .elicitation: waitKind = "elicitation"
        case .genericBlock: waitKind = "block"
        case .yourTurn: waitKind = "your_turn"
        }
        openWait(sessionId: event.sessionId, kind: waitKind)
    }

    /// Re-scan all sessions with the current pricing table (e.g. after pricing
    /// provider change) or after an FSEvents overflow. A pricing change
    /// mismatches the cache's pricing key, so the pipeline wipes and reparses
    /// everything (with progress); an overflow reconciles against matching
    /// keys, which is a cheap stat-everything diff.
    func rescanAllSessions() {
        Task {
            // Cancel-and-AWAIT before the pipeline recomputes global keys:
            // a straggler batch upsert landing after the wipe would resurrect
            // stale-priced rows.
            self.scanTask?.cancel()
            await self.scanTask?.value

            let pipeline = Task { await self.runScanPipeline(hydrateFirst: false) }
            self.scanTask = pipeline
            await pipeline.value
            await self.loadCowork(rebaselineCostLedger: true)
        }
    }

    /// Recomputes the local data-coverage summary shown in the Analytics header.
    /// Kept separate from `recomputeAnalytics()` (which fires on every time-range
    /// change) because coverage only shifts when the session set or settings.json
    /// retention change.
    func recomputeDataCoverage() async {
        let history = await timelineService.loadEntries(since: nil, limit: nil)
        let ext = await configService.loadExtendedConfig()
        let knownIds = Set(sessionsByProject.values.flatMap { $0.map(\.id) })
        let oldest = sessionsByProject.values.flatMap { $0 }
            .map(\.firstTimestamp).filter { !$0.isEmpty }.min()
        var coverage = DataCoverage.compute(
            historyEntries: history,
            knownSessionIds: knownIds,
            cleanupPeriodDays: ext.cleanupPeriodDays,
            oldestFirstTimestamp: oldest
        )
        coverage.cleanupMayBeOverridden = await configService.loadPlugins().contains {
            $0.enabled && ($0.modHookEvents ?? []).contains("settings.read")
        }
        dataCoverage = coverage
    }

    func recomputeAnalytics(rebaselineCostLedger: Bool = false) {
        let sessions: [(session: SessionSummary, project: Project)]
        if let projectId = selectedAnalyticsProjectId {
            sessions = allSessionsWithProjects.filter { $0.project.id == projectId }
        } else {
            sessions = allSessionsWithProjects
        }

        let (from, to) = analyticsTimeRange.dateRange(
            customFrom: analyticsCustomFrom,
            customTo: analyticsCustomTo
        )

        let baseData = AnalyticsEngine.compute(
            sessions: sessions,
            pricingTable: pricingTable,
            from: from,
            to: to
        )

        // Cowork cost is only attached when no project filter is active —
        // Cowork's project namespace doesn't overlap with CLI projects, so
        // mixing them under a filtered view would imply a relationship that
        // doesn't exist.
        if selectedAnalyticsProjectId == nil {
            let (coworkCost, hasUnknown) = AnalyticsEngine.computeCoworkCost(
                sessions: coworkSessions,
                parsedByID: coworkParsedSessionsByID,
                pricingTable: pricingTable,
                from: from,
                to: to
            )
            analyticsData = baseData.merging(coworkCost: coworkCost, hasUnknownModel: hasUnknown)
        } else {
            analyticsData = baseData
        }

        analyticsAttribution = AttributionEngine.aggregate(
            sessions: sessions.map(\.session),
            skills: skills,
            from: from,
            to: to
        )

        // Also recompute sidebar analytics (all projects, 30d)
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date())
        sidebarAnalyticsData = AnalyticsEngine.compute(
            sessions: allSessionsWithProjects,
            pricingTable: pricingTable,
            from: thirtyDaysAgo,
            to: nil
        )

        hookRuntimeAggregates = HookRuntimeEngine.aggregate(
            sessions: allSessionsWithProjects.map(\.session),
            hookGroups: hookGroups
        )

        // Un-windowed: the config rails show lifetime spend per skill/tool/agent,
        // matching how the Hooks rail reports lifetime fire counts.
        attributionRollup = AttributionEngine.aggregate(
            sessions: allSessionsWithProjects.map(\.session),
            skills: skills
        )

        evaluateCostAlerts(rebaselineLedger: rebaselineCostLedger)
    }

    /// Cached analytics for the sidebar (always all projects, 30d, for cost ranking).
    /// Recomputed only when recomputeAnalytics() is called, not on every view access.
    var sidebarAnalyticsData: AnalyticsData = .empty

    private func evaluateCostAlerts(rebaselineLedger: Bool) {
        guard !isLoading, !isReconciling, let costAlertService else { return }

        let all = allSessionsWithProjects.map(\.session) + coworkSummaries
        var cumulativeCost = 0.0
        var cumulativeTokens = 0
        for session in all {
            cumulativeCost += session.estimatedCost
            cumulativeTokens += session.totalInputTokens + session.totalOutputTokens
        }

        let now = Date()
        let dayKey = Self.localDayFormatter.string(from: now)
        let monthKey = String(dayKey.prefix(7))
        let today = Self.dayTotals(sessions: all, dayKey: dayKey)
        let month = Self.monthTotals(sessions: all, monthKey: monthKey)

        costAlertService.evaluate(
            snapshot: CostSnapshot(
                cumulativeCost: cumulativeCost,
                cumulativeTokens: cumulativeTokens,
                recentSessions: Self.recentSessionFigures(
                    sessions: all, now: now,
                    alwaysInclude: Set(registryEntries.map(\.sessionId))
                        .filter { costAlertService.config.sessionBudgets[$0] != nil },
                    registry: FleetStateEngine.registryBySession(registryEntries)
                ),
                todayCost: today.cost,
                todayTokens: today.tokens,
                monthCost: month.cost,
                monthTokens: month.tokens,
                dayKey: dayKey,
                monthKey: monthKey
            ),
            rebaselineLedger: rebaselineLedger
        )
    }

    func loadSession(id: String, projectId: String, subagentFileName: String? = nil) async {
        let cacheKey = if let subagentFileName {
            "\(id)/subagents/\(subagentFileName)"
        } else {
            id
        }

        // Check cache first
        if let cached = await cache.get(cacheKey) {
            self.selectedSession = cached
            return
        }

        let fileURL: URL
        if let subagentFileName {
            fileURL = claudeDir
                .appendingPathComponent("projects")
                .appendingPathComponent(projectId)
                .appendingPathComponent(id)
                .appendingPathComponent("subagents")
                .appendingPathComponent(subagentFileName)
        } else {
            fileURL = claudeDir
                .appendingPathComponent("projects")
                .appendingPathComponent(projectId)
                .appendingPathComponent("\(id).jsonl")
        }

        let parseSessionId = if let subagentFileName {
            String(subagentFileName.dropLast(6)) // drop ".jsonl"
        } else {
            id
        }

        do {
            let parsed = try await parser.parse(
                url: fileURL, sessionId: parseSessionId,
                continuationParent: subagentFileName == nil ? continuationParents[id] : nil
            )
            let session = if subagentFileName != nil {
                ParsedSession(
                    id: parsed.id,
                    projectId: parsed.projectId,
                    slug: parsed.slug,
                    records: parsed.records,
                    toolResultMap: parsed.toolResultMap,
                    metadata: parsed.metadata,
                    parentSessionId: parsed.parentSessionId,
                    isSubagent: true
                )
            } else {
                parsed
            }
            await cache.set(cacheKey, value: session)
            self.selectedSession = session
        } catch {
            // Handle error
        }
    }

    // MARK: - Plans

    func loadPlans() async {
        plansLoading = true
        let loaded = await plansService.loadPlans()
        self.plans = loaded
        self.plansLoading = false
    }

    func loadPlanDetail(filename: String) async {
        let detail = await plansService.loadPlanDetail(filename: filename)
        self.selectedPlanDetail = detail
    }

    // MARK: - Timeline

    func loadTimeline() async {
        timelineLoading = true
        let sevenDaysAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date())
        let loaded = await timelineService.loadEntries(since: sevenDaysAgo)
        self.timelineEntries = loaded
        self.timelineLoading = false
    }

    // MARK: - Insights

    func loadInsights() async {
        insightsLoading = true
        let facets = await insightsService.loadFacets()
        let meta = await insightsService.loadMeta(sessionIds: Set(facets.map(\.facet.sessionId)))
        let summariesById = Dictionary(
            allSessionsWithProjects.map { ($0.session.id, $0.session) },
            uniquingKeysWith: { first, _ in first }
        )
        insightsData = InsightsEngine.build(
            facets: facets,
            meta: meta,
            summariesById: summariesById,
            storeSessionCount: allSessionsWithProjects.count
        )
        insightsLoading = false
    }

    // MARK: - Tasks & Jobs

    func loadTasksJobs() async {
        tasksJobsLoading = true
        async let lists = tasksJobsService.loadTaskLists()
        async let loadedJobs = tasksJobsService.loadJobs()
        async let status = tasksJobsService.loadDaemonStatus()
        self.taskLists = await lists
        self.jobs = await loadedJobs
        self.daemonStatus = await status
        self.tasksJobsLoading = false
    }

    func loadJobTimeline(jobId: String) async {
        self.selectedJobTimeline = await tasksJobsService.loadJobTimeline(jobId: jobId)
    }

    // MARK: - Config (hooks, commands, MCPs, memory)

    func loadMemoryFiles(projectId: String?) async {
        let memory = await configService.loadMemoryFiles(projectId: projectId)
        self.memoryFiles = memory
    }

    // MARK: - Canon

    /// Load the selected project's canon records + install status off disk.
    /// Records `canonLoadedProjectId` so the session-event piggyback knows which
    /// project to refresh live.
    func loadCanon(projectId: String?) async {
        let data = await configService.loadCanon(projectId: projectId)
        self.canonData = data
        self.canonLoadedProjectId = projectId
    }

    /// Recompute canon install eligibility + which known projects have canon
    /// artifacts on disk. Drives the Canon sidebar (eligible rows + "detected on
    /// disk" indicator) and self-heals opt-in state predating the eligibility
    /// guard: a container or repo-subdir project can never be canon-enabled, so
    /// drop any stale opt-in for it. `.directoryMissing` opt-ins are kept — an
    /// unmounted repo must not be silently forgotten.
    func refreshCanonDetection() async {
        let ids = projects.map(\.id)
        let classification = await configService.canonClassifications(ids)
        let detected = await configService.detectCanonProjects(projectIds: ids)
        self.canonClassification = classification
        self.canonDetectedProjectIds = detected

        if let canonService {
            for (id, kind) in classification {
                switch kind {
                case .container, .foldedInto:
                    if canonService.isOptedIn(id) { canonService.forgetOptIn(id) }
                case .installable, .directoryMissing:
                    break
                }
            }
        }
    }

    /// Install canon into one project and record the opt-in. Resolves the real
    /// repo path (Project.path is the session dir, not the working tree).
    @discardableResult
    func enableCanon(projectId: String) async throws -> CanonInstallResult {
        guard let canonService else { throw CanonInstallError.io("Canon service unavailable") }
        let kind = await configService.classifyCanonTarget(projectId, allProjectIds: projects.map(\.id))
        let installRoot: String
        switch kind {
        case .installable(let root):
            installRoot = root
        case .container(let nested):
            let n = nested.count
            throw CanonInstallError.io("This folder contains \(n) other project\(n == 1 ? "" : "s"); canon here would apply to all of them. Enable canon on the specific project instead.")
        case .foldedInto:
            throw CanonInstallError.io("This folder is inside a repository; enable canon on the repository root instead.")
        case .directoryMissing:
            throw CanonInstallError.io("Project directory not found on disk")
        }
        let result = try await canonService.enable(projectId: projectId, projectPath: installRoot)
        if canonLoadedProjectId == projectId { await loadCanon(projectId: projectId) }
        await refreshCanonDetection()
        return result
    }

    /// Remove the protocol rule for one project (records kept) and clear opt-in.
    /// If the repo path is gone, just drops the stale opt-in.
    func disableCanon(projectId: String) async throws {
        guard let canonService else { throw CanonInstallError.io("Canon service unavailable") }
        if let realPath = await configService.realProjectPath(projectId) {
            try await canonService.disable(projectId: projectId, projectPath: realPath)
        } else {
            canonService.forgetOptIn(projectId)
        }
        if canonLoadedProjectId == projectId { await loadCanon(projectId: projectId) }
        await refreshCanonDetection()
    }

    /// Bulk-enable canon across every eligible project. Installs only at canonical
    /// roots (git repo roots + standalone non-git folders); containers and repo
    /// subdirs are counted as `skippedIneligible`, and projects whose repo path is
    /// gone as `skipped`. Refreshes viewer + detection once at the end.
    func enableCanonForAllProjects() async -> CanonBulkResult {
        guard let canonService else { return CanonBulkResult() }
        var result = CanonBulkResult()
        let classification = await configService.canonClassifications(projects.map(\.id))
        for project in projects {
            switch classification[project.id] ?? .directoryMissing {
            case .installable(let root):
                do {
                    _ = try await canonService.enable(projectId: project.id, projectPath: root)
                    result.succeeded += 1
                } catch {
                    result.failed += 1
                    result.failedNames.append(project.name)
                }
            case .container, .foldedInto:
                result.skippedIneligible += 1
            case .directoryMissing:
                result.skipped += 1
            }
        }
        if let pid = canonLoadedProjectId { await loadCanon(projectId: pid) }
        await refreshCanonDetection()
        return result
    }

    /// Bulk-disable canon across every currently opted-in project. Records are
    /// kept on disk; only the protocol rule + opt-in are removed.
    func disableCanonForAllProjects() async -> CanonBulkResult {
        guard let canonService else { return CanonBulkResult() }
        var result = CanonBulkResult()
        let optedIn = projects.filter { canonService.isOptedIn($0.id) }
        for project in optedIn {
            if let realPath = await configService.realProjectPath(project.id) {
                do {
                    try await canonService.disable(projectId: project.id, projectPath: realPath)
                    result.succeeded += 1
                } catch {
                    result.failed += 1
                    result.failedNames.append(project.name)
                }
            } else {
                canonService.forgetOptIn(project.id)
                result.skipped += 1
            }
        }
        if let pid = canonLoadedProjectId { await loadCanon(projectId: pid) }
        await refreshCanonDetection()
        return result
    }

    // MARK: - Config Lint

    func runConfigLintIfNeeded(projectId: String?) async {
        guard !lintResultsValid else { return }
        await runConfigLint(projectId: projectId)
    }

    func runConfigLint(projectId: String?) async {
        lintLoading = true
        secretScanLoading = false

        let sessions: [SessionSummary]
        if let projectId {
            sessions = sessionsByProject[projectId] ?? []
        } else {
            sessions = sessionsByProject.values.flatMap { $0 }
        }

        // Resolve project root from projectId
        let projectRoot: String?
        if let projectId {
            projectRoot = await configService.decodeProjectPath(projectId)
        } else {
            projectRoot = nil
        }

        // Phase 1 (fast): rules, skills, session health checks
        var fastResults = await linterService.lint(projectRoot: projectRoot, globalClaudeDir: claudeDir)
        let sessionResults = await linterService.lintSessions(sessions)
        fastResults.append(contentsOf: sessionResults)

        // SKL016 needs both halves that only the store has: the installed skill
        // list and the cross-session attribution fold.
        let unusedSkillResults = await linterService.lintUnusedSkills(
            skills: skills, attribution: attributionRollup
        )
        fastResults.append(contentsOf: unusedSkillResults)

        // Canon (CAN family): only for the selected project when it is opted in.
        if let projectId, let projectRoot, let canonService, canonService.isOptedIn(projectId) {
            let canonResults = await linterService.lintCanon(
                projectRoot: projectRoot,
                bundledProtocolVersion: canonService.bundledProtocolVersion
            )
            fastResults.append(contentsOf: canonResults)
        }

        fastResults.sort { $0.severity < $1.severity }

        let phase1Results = fastResults
        let phase1Summary = LintSummary.from(results: phase1Results)

        self.lintResults = phase1Results
        self.lintSummary = phase1Summary
        self.lintLoading = false
        self.secretScanLoading = true

        // Phase 2 (slow): secret scanning in background
        let secretResults = await linterService.lintSessionSecrets(sessions, claudeDir: claudeDir)

        var allResults = phase1Results
        allResults.append(contentsOf: secretResults)

        // SEC008: correlate ENV_SCRUB not set with actual secret findings
        if allResults.contains(where: { $0.checkId == .CFG006 }) && !secretResults.isEmpty {
            allResults.append(LintResult(
                severity: .warning,
                checkId: .SEC008,
                filePath: "settings.json",
                message: "\(secretResults.count) credential pattern(s) found in session data while CLAUDE_CODE_SUBPROCESS_ENV_SCRUB is not set. Credentials may leak via Bash tool, hooks, or MCP servers.",
                fix: "Add CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1 to settings.json env section to prevent credential leakage into subprocess environments.",
                displayPath: "settings.json"
            ))
        }

        allResults.sort { $0.severity < $1.severity }
        self.lintResults = allResults
        self.lintSummary = LintSummary.from(results: allResults)
        self.secretScanLoading = false
        self.lintResultsValid = true
    }

    func loadConfig(projectId: String?) async {
        configLoading = true
        let projectPaths = projects.map { (name: $0.name, path: $0.path) }
        let hooks = await configService.loadHooks(projectPaths: projectPaths)
        let cmds = await configService.loadCommands()
        let skls = await configService.loadSkills()
        let agts = await configService.loadAgents(projectIds: projects.map { $0.id })
        let projectPath = projectId.flatMap { id in projects.first(where: { $0.id == id })?.path }
        let mcps = await configService.loadMcpServers(projectPath: projectPath)
        let memory = await configService.loadMemoryFiles(projectId: projectId)
        let extended = await configService.loadExtendedConfig()
        let loadedThemes = await configService.loadThemes()
        let loadedPlugins = await configService.loadPlugins()
        self.hookGroups = hooks
        self.commands = cmds
        self.skills = skls
        self.agents = agts
        self.mcpServers = mcps
        self.memoryFiles = memory
        self.extendedConfig = extended
        self.themes = loadedThemes
        self.plugins = loadedPlugins
        self.configLoading = false

        // The rails' attribution join marks a tag "removed" when it matches no
        // installed skill, so it has to be refolded once skills are loaded.
        // Without this every skill reads as removed until the next analytics
        // recompute. Cheap: a pure fold over summaries already in memory.
        attributionRollup = AttributionEngine.aggregate(
            sessions: allSessionsWithProjects.map(\.session),
            skills: skills
        )
    }

    /// Load the plugin inventory in isolation, for the Plugins rail's on-demand
    /// load. Cheaper than a full loadConfig() when only the plugin list is needed.
    func loadPlugins() async {
        self.plugins = await configService.loadPlugins()
    }

    // MARK: - Subagent Tree

    func loadSubagentTree(sessionId: String, projectId: String) async {
        let fm = FileManager.default
        let subagentsDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects")
            .appendingPathComponent(projectId)
            .appendingPathComponent(sessionId)
            .appendingPathComponent("subagents")

        guard fm.fileExists(atPath: subagentsDir.path) else {
            self.subagentTree = nil
            return
        }

        do {
            let subFiles = try fm.contentsOfDirectory(atPath: subagentsDir.path)
                .filter { $0.hasSuffix(".jsonl") }

            var subagentSummaries: [SessionSummary] = []
            for file in subFiles {
                let subId = String(file.dropLast(6))
                let url = subagentsDir.appendingPathComponent(file)
                do {
                    let summary = try await parser.parseMetadata(
                        url: url,
                        sessionId: subId,
                        pricingTable: pricingTable
                    )
                    subagentSummaries.append(summary)
                } catch {
                    NSLog("[Claudoscope] Subagent: failed to parse %@: %@",
                          url.path, error.localizedDescription)
                }
            }

            if let parentSessions = sessionsByProject[projectId],
               let parentSummary = parentSessions.first(where: { $0.id == sessionId }) {
                let tree = ObservabilityAnalyzer.buildSubagentTree(
                    parentSession: parentSummary,
                    subagentSummaries: subagentSummaries
                )
                self.subagentTree = tree
            } else {
                self.subagentTree = nil
            }
        } catch {
            self.subagentTree = nil
        }
    }

    // MARK: - File Changes (Files tab)

    /// Locator key for a session's Files-tab data. The view's .task(id:) and
    /// stale-guard use this exact key, so it can never diverge from what
    /// loadFileChanges stores (see FileChangesService.fileChangesLocator).
    func fileChangesKey(for session: ParsedSession) -> String {
        FileChangesService.fileChangesLocator(for: session, claudeDir: claudeDir).key
    }

    func loadFileChanges(for session: ParsedSession) async {
        let locator = FileChangesService.fileChangesLocator(for: session, claudeDir: claudeDir)
        fileChangesLoading = true
        defer { fileChangesLoading = false }
        do {
            let changeSet = try await fileChangesService.loadChangeSet(
                mainFileURL: locator.url,
                sessionKey: locator.key
            )
            // Disk states are re-checked on every activation, cache hit or not.
            let states = await fileChangesService.diskStates(for: changeSet)
            self.fileChangeSet = changeSet
            self.fileDiskStates = states
        } catch {
            if self.fileChangeSet?.sessionKey == locator.key {
                self.fileChangeSet = nil
                self.fileDiskStates = [:]
            }
        }
    }

    func loadRequestAnatomy(for session: ParsedSession) async {
        let locator = FileChangesService.fileChangesLocator(for: session, claudeDir: claudeDir)
        requestAnatomyLoading = true
        defer { requestAnatomyLoading = false }
        do {
            requestAnatomy = try await requestAnatomyService.load(url: locator.url, sessionKey: locator.key)
        } catch {
            if requestAnatomy?.sessionKey == locator.key { requestAnatomy = nil }
        }
    }

    func hasSubagentFiles(sessionId: String, projectId: String) -> Bool {
        let subagentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects")
            .appendingPathComponent(projectId)
            .appendingPathComponent(sessionId)
            .appendingPathComponent("subagents")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: subagentsDir.path) else {
            return false
        }
        return files.contains { $0.hasSuffix(".jsonl") }
    }
}

// MARK: - DeltaTracker

private extension SessionParser {
    /// Timed on the actor, so waiting behind another session's parse doesn't count.
    func timedParseMetadata(
        url: URL, sessionId: String, pricingTable: [String: ModelPricing], continuationParent: URL?
    ) throws -> (summary: SessionSummary, parseTime: Duration) {
        let start = SuspendingClock.now
        let summary = try parseMetadata(
            url: url, sessionId: sessionId, pricingTable: pricingTable, continuationParent: continuationParent
        )
        return (summary, SuspendingClock.now - start)
    }
}

/// Thread-safe tracker for incremental file reads.
/// Keeps per-URL offsets so each call returns only new lines since the last read.
private final class DeltaTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var offsets: [URL: UInt64] = [:]

    func readDelta(of url: URL) -> [String]? {
        lock.lock()
        defer { lock.unlock() }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize = handle.seekToEndOfFile()
        let previousOffset = offsets[url] ?? 0

        if previousOffset == 0 || previousOffset > fileSize {
            let tailBytes: UInt64 = min(fileSize, 131_072)
            let tailOffset = fileSize > tailBytes ? fileSize - tailBytes : 0
            handle.seek(toFileOffset: tailOffset)
            guard let data = try? handle.readToEnd(),
                  let text = String(data: data, encoding: .utf8) else {
                offsets[url] = tailOffset
                return nil
            }
            offsets[url] = tailOffset + UInt64(data.count)
            let lines = text.components(separatedBy: "\n")
            return tailOffset > 0 ? Array(lines.dropFirst().suffix(50)) : Array(lines.suffix(50))
        }

        guard fileSize > previousOffset else { return nil }

        handle.seek(toFileOffset: previousOffset)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return nil }

        // Resume from where this read actually ended, not from the pre-read
        // EOF snapshot, so any bytes appended during readToEnd() aren't skipped.
        offsets[url] = previousOffset + UInt64(data.count)

        if offsets.count > 200 {
            let fm = FileManager.default
            for key in offsets.keys where !fm.fileExists(atPath: key.path) {
                offsets.removeValue(forKey: key)
            }
        }

        let lines = text.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return lines.isEmpty ? nil : lines
    }
}
