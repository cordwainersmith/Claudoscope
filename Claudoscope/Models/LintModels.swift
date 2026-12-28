import Foundation

enum LintSeverity: String, Sendable, CaseIterable, Comparable {
    case error
    case warning
    case info

    static func < (lhs: LintSeverity, rhs: LintSeverity) -> Bool {
        let order: [LintSeverity] = [.error, .warning, .info]
        return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
    }
}

enum LintCheckId: String, Sendable, CaseIterable {
    // CLAUDE.md checks
    case CMD001  // >200 lines
    case CMD002  // >100 lines without rules splitting
    case CMD003  // file-type patterns inline
    case CMD006  // invalid markdown (unclosed code blocks)
    case CMD007  // command frontmatter tool-restriction malformed
    case CMD008  // auto-memory MEMORY.md over the 200-line / 25KB load limit (CC 2.1.354)
    case CMD_IMPORT  // @import chain >5 hops
    case CMD_DEPRECATE  // .claude/commands/ exists

    // Rules checks
    case RUL001  // malformed YAML frontmatter
    case RUL002  // invalid glob syntax in paths
    case RUL003  // glob matches no files
    case RUL005  // rule >100 lines

    // Skills checks
    case SKL001  // SKILL.md wrong casing
    case SKL002  // missing name (warning)
    case SKL003  // missing description (error)
    case SKL004  // name doesn't match directory
    case SKL005  // name not kebab-case (includes consecutive hyphens, start/end hyphen)
    case SKL006  // name >64 chars
    case SKL007  // description >1024 chars
    case SKL008  // XML angle brackets in frontmatter
    case SKL009  // reserved words in name
    case SKL010  // relative link in SKILL.md points at a missing file
    case SKL011  // tool restriction names an MCP server that is not configured
    case SKL012  // body >500 lines
    case SKL013  // allowed-tools/disallowed-tools malformed or contradictory
    case SKL014  // allowed-tools restricted to todo tools, unavailable on current models (CC 2.1.233)
    case SKL015  // the same skill name defined in two scopes
    case SKL016  // installed skill with no attributed turns
    case SKL017  // skill/command name with hidden, bidi or blank-like characters (CC 2.1.299)
    case SKL018  // skill with allowed-tools or hooks asks before running unattended (CC 2.1.325)
    case AGT001  // agent tools: entry relies on MCP prefix matching (CC 2.1.299)
    case AGT002  // agent name longer than 256 characters (CC 2.1.292)
    case AGT003  // agent skills: preloads more than 32 skills (CC 2.1.295)
    case SKL_AGG  // aggregate descriptions >16000 chars

    // Hook matcher checks
    case HOOK001  // mcp__ matcher with no tool segment matches no tool (CC 2.1.195 exact-match)
    case HOOK002  // comma-separated matcher silently never fires (<CC 2.1.191)
    case HOOK003  // matcher references unknown/removed MCP server
    case HOOK004  // matcher set on an event that ignores matchers
    case HOOK005  // agent-type hook on PermissionRequest, not supported (CC 2.1.280)
    case HOOK006  // guard hook fails open without onFailure: "block" (CC 2.1.295)
    case HOOK007  // Interrupt/PreSkillShellCommand matcher value the event never reports (CC 2.1.332/2.1.335)

    // Cross-cutting
    case XCT001  // total token estimate
    case XCT002  // tokens >5000
    case XCT003  // no .claude/ directory

    // Session checks
    case SES001  // high cost session (>$25)
    case SES002  // very long conversation (>200 messages)
    case SES003  // runaway token consumption (>2M tokens)
    case SES004  // stale session with significant history

    // Session observability checks
    case SES005  // error pattern detection (StopFailure, rate limits)
    case SES006  // idle/zombie session (>75 min gap without /clear)

    // Config health checks
    case CFG001  // sandbox.enabled without dependency lock files
    case CFG002  // allowRead/denyRead contradictory paths
    case CFG003  // ENABLE_CLAUDEAI_MCP_SERVERS=false
    case CFG004  // allowedChannelPlugins for enterprise
    case CFG005  // bare mode with hooks/MCP configured
    case CFG006  // CLAUDE_CODE_SUBPROCESS_ENV_SCRUB not set
    case CFG007  // disableSkillShellExecution not set
    case CFG008  // allowAllClaudeAiMcps enabled (governance risk)
    case CFG009  // sandbox.enabled without sandbox.credentials
    case CFG010  // sandbox.allowAppleEvents enabled (weakens isolation)
    case CFG011  // respondToBashCommands disabled with hooks present
    case CFG013  // sandbox.filesystem.disabled (CC 2.1.216)
    case CFG014  // sandbox enabled without network.strictAllowlist (CC 2.1.219)
    case CFG015  // credential mode "mask" without network.tlsTerminate (CC 2.1.221/.224)
    case CFG016  // sandbox binary override in project scope, ignored (CC 2.1.232)
    case CFG017  // remoteControlAtStartup in project scope, ignored (CC 2.1.222)
    case CFG018  // crossSessionInbound "accept" under bypassPermissions (CC 2.1.224)
    case CFG019  // managedMcpServers entry defines a stdio command (CC 2.1.243)
    case CFG020  // permissions.allow Bash rule with a wildcard before its final segment
    case CFG021  // bashOutputMaxChars/taskOutputMaxChars outside the clamp range
    case CFG022  // boolean "attribution": false, skipped by older CLIs (CC 2.1.281)
    case CFG023  // OTEL export env in project scope, ignored (CC 2.1.282)
    case CFG024  // MCP server named anthropic-skills, reserved (CC 2.1.282)
    case CFG025  // MCP server of type "sdk", skipped (CC 2.1.274)
    case CFG026  // managed-only model setting in user settings (CC 2.1.283/2.1.285)
    case CFG027  // sandbox.allowNestedUserNamespaces weakens file protections (CC 2.1.305)
    case CFG028  // user-scope-only key set in project settings (CC 2.1.290/2.1.307)
    case CFG029  // DISABLE_COMPACT set to a falsy value (CC 2.1.311)
    case CFG030  // fast mode on Opus 4.8, deprecated and removed 2026-11-30 (CC 2.1.316)
    case CFG031  // MCP permission rule relies on prefix matching (CC 2.1.299)
    case CFG032  // sandbox on, autoAllowBashIfSandboxed unset: sandboxed Bash now prompts (CC 2.1.325)
    case CFG033  // Bash allow rule with a wildcard in a leading variable value (CC 2.1.323)
    case CFG034  // removed or ignored settings keys (CC 2.1.323/2.1.325)
    case CFG035  // non-Claude model without a context window cap (CC 2.1.323)
    case CFG036  // CLAUDE_CODE_EXPERIMENTAL_CODE_MODE in project settings, ignored
    case CFG037  // sandbox allowRead/allowWrite path ends in a space (CC 2.1.349)
    case CFG038  // MCP parameter rule Claude Code skips on load (CC 2.1.352)

    // Hardening baseline checks
    case HRD001  // sandbox.enabled missing or false
    case HRD002  // permissions.deny missing baseline entries
    case HRD003  // expected hardening hook not registered
    case HRD004  // registered hook command file missing on disk
    case HRD005  // hook command file not executable
    case HRD006  // hook script SHA mismatch vs sidecar
    case HRD007  // hook command file world-writable
    case HRD008  // autoMode key missing in settings.json
    case HRD009  // overly permissive host/network entry
    case HRD010  // governance block missing or drifted in CLAUDE.md
    case HRD011  // security awareness skill missing or drifted
    case HRD012  // autoMode present but missing hard_deny baseline
    case HRD013  // availableModels listed but not enforced
    case HRD014  // blockReadsOutsideWorkingDirectories not enabled (CC 2.1.252)
    case HRD015  // blockWritesOutsideWorkingDirectories not enabled (CC 2.1.314)
    case HRD016  // sandbox.credentials.preset "none" exposes saved logins (CC 2.1.341)
    case HRD017  // sandbox.allowNewRepositories weakens the sandbox (CC 2.1.346)
    case HRD018  // managed sandbox without allowManagedExcludedCommandsOnly (CC 2.1.345)
    case HRD019  // managed webFetchAllowRulesSkipAsk skips WebFetch ask rules (CC 2.1.345)

    // Agent routing stack checks
    case RTG001  // installed agent file missing
    case RTG002  // installed agent file drifted from payload
    case RTG003  // policy block missing or drifted from expected assembly
    case RTG004  // policy/agents inconsistency (security fragment vs installed groups)
    case RTG005  // fallbackModel we set was changed or removed
    case RTG006  // env ANTHROPIC_MODEL overrides per-agent model tiers
    case RTG007  // env CLAUDE_CODE_SUBAGENT_MODEL flattens subagent model tiers

    // Plugin checks
    case PLG001  // unsatisfied or missing plugin dependency
    case PLG002  // plugin dependency cycle
    case PLG003  // plugin declares no components
    case PLG004  // plugin installed at two scopes running different code
    case PLG005  // plugin settings.json uses the deprecated agent key (CC 2.1.323)

    // Channel plugin checks
    case CHN001  // known channel plugin installed and enabled (prompt-injection surface, permission relay)
    case CHN002  // channel plugin enabled but third-party provider selected (channels silently ignored)
    case CHN003  // channelsEnabled policy key present in settings.json

    // Canon checks
    case CAN001  // opted-in but protocol rule .claude/rules/canon.md missing
    case CAN002  // canon records gitignored (won't be shared with the team)
    case CAN003  // malformed record (missing metadata line or invalid kind/status)
    case CAN004  // installed protocol older than the app's bundled version
    case CAN005  // dangling supersede pointer / non-canon record without a pointer

    // Secret detection checks
    case SEC001  // private key
    case SEC002  // AWS access key
    case SEC003  // authorization header
    case SEC004  // API key/token
    case SEC005  // password/secret literal
    case SEC006  // connection string with credentials
    case SEC007  // platform token (GitHub, Slack, npm, Stripe, Google, OpenAI, vendor expansion)
    case SEC008  // ENV_SCRUB not set with credential patterns in tool output
    case SEC009  // Slack incoming webhook URL
    case SEC010  // critical platform token (account-level credentials)
}

struct LintResult: Identifiable, Sendable {
    let id: String
    let severity: LintSeverity
    let checkId: LintCheckId
    let filePath: String
    let line: Int?
    let message: String
    let fix: String?
    let displayPath: String?
    let contextLines: [String]?
    let unmaskedSecret: String?
    let subagentFileName: String?
    let detectedAt: Date?

    init(severity: LintSeverity, checkId: LintCheckId, filePath: String, line: Int? = nil, message: String, fix: String? = nil, displayPath: String? = nil, contextLines: [String]? = nil, unmaskedSecret: String? = nil, subagentFileName: String? = nil, detectedAt: Date? = nil) {
        self.id = "\(checkId.rawValue)-\(filePath)-\(subagentFileName ?? "")-\(line ?? 0)-\(message.hash)"
        self.severity = severity
        self.checkId = checkId
        self.filePath = filePath
        self.line = line
        self.message = message
        self.fix = fix
        self.displayPath = displayPath
        self.contextLines = contextLines
        self.unmaskedSecret = unmaskedSecret
        self.subagentFileName = subagentFileName
        self.detectedAt = detectedAt
    }
}

struct LintSummary: Sendable {
    let errorCount: Int
    let warningCount: Int
    let infoCount: Int
    let healthScore: Double  // 0.0 to 1.0

    static let empty = LintSummary(errorCount: 0, warningCount: 0, infoCount: 0, healthScore: 1.0)

    static func from(results: [LintResult]) -> LintSummary {
        let errors = results.filter { $0.severity == .error }.count
        let warnings = results.filter { $0.severity == .warning }.count
        let infos = results.filter { $0.severity == .info }.count
        let total = results.count
        // Health score: errors count 3x, warnings 1x, infos 0x
        let demerits = Double(errors * 3 + warnings)
        let maxDemerits = Double(total * 3)
        let score = maxDemerits > 0 ? max(0, 1.0 - demerits / maxDemerits) : 1.0
        return LintSummary(errorCount: errors, warningCount: warnings, infoCount: infos, healthScore: score)
    }
}

struct SecretAlert: Sendable {
    let checkId: LintCheckId
    let patternName: String
    let maskedValue: String
    let sessionTitle: String
    let projectId: String
    let sessionId: String
    let isSubagent: Bool

    init(checkId: LintCheckId, patternName: String, maskedValue: String, sessionTitle: String, projectId: String, sessionId: String, isSubagent: Bool = false) {
        self.checkId = checkId
        self.patternName = patternName
        self.maskedValue = maskedValue
        self.sessionTitle = sessionTitle
        self.projectId = projectId
        self.sessionId = sessionId
        self.isSubagent = isSubagent
    }
}
