import Foundation
import Darwin

actor ConfigLinterService {
    let fm = FileManager.default

    /// Injectable so tests can point the managed-scope rules (CFG019) at a
    /// temp file instead of the real /Library path.
    let managedSettingsURL: URL

    init(managedSettingsURL: URL = ConfigService.managedSettingsURL) {
        self.managedSettingsURL = managedSettingsURL
    }

    // Session health check thresholds
    static let sesHighCostThreshold: Double = 25.0
    static let sesHighMessageThreshold = 200
    static let sesHighCompactionThreshold = 3
    static let sesHighTokenThreshold = 5_000_000
    static let sesStaleDaysThreshold = 7
    static let sesStaleMinMessages = 50
    static let sesMaxResults = 10
    static let sesLookbackDays = 30

    // Directories to skip when walking file trees
    let skipDirs: Set<String> = [
        ".git", "node_modules", ".build", ".swiftpm", ".Trash",
        "Pods", "DerivedData", "vendor", "__pycache__", ".tox"
    ]

    // MARK: - Public API

    func lint(projectRoot: String?, globalClaudeDir: URL) async -> [LintResult] {
        var results: [LintResult] = []
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path

        // Discover and lint CLAUDE.md files
        let claudeMdFiles = discoverClaudeMdFiles(projectRoot: projectRoot, globalDir: globalClaudeDir)
        for file in claudeMdFiles {
            results.append(contentsOf: lintClaudeMd(file, projectRoot: projectRoot, homeDir: homeDir))
        }

        // Check for .claude/commands/ deprecation
        if let root = projectRoot {
            results.append(contentsOf: checkCommandsDeprecation(projectRoot: root))
        }

        // Auto-memory index size (CMD008)
        if let root = projectRoot {
            results.append(contentsOf: lintMemoryIndex(projectRoot: root, globalClaudeDir: globalClaudeDir))
        }

        // Check @import depth
        if let root = projectRoot {
            results.append(contentsOf: checkImportDepth(projectRoot: root, claudeMdFiles: claudeMdFiles, homeDir: homeDir))
        }

        // Discover and lint rules
        if let root = projectRoot {
            let rulesDir = URL(fileURLWithPath: root).appendingPathComponent(".claude/rules")
            results.append(contentsOf: lintRules(rulesDir: rulesDir, projectRoot: root))
        }

        // MCP server inventory. Resolved before the skill pass because SKL011
        // and HOOK003 both join against it.
        let configService = ConfigService(claudeDir: globalClaudeDir, managedSettingsURL: managedSettingsURL)
        let mcpServers = await configService.loadMcpServers(projectPath: projectRoot)
        let mcpServerNames = Set(mcpServers.map { $0.name })
        results.append(contentsOf: lintMcpServerEntries(mcpServers))

        // Discover and lint skills
        var allSkillDescriptions: [String] = []
        var allSkillIdentities: [SkillIdentity] = []

        // Project skills
        if let root = projectRoot {
            let skillsDir = URL(fileURLWithPath: root).appendingPathComponent(".claude/skills")
            let (skillResults, descs, ids) = lintSkills(
                skillsDir: skillsDir, scope: "project", mcpServerNames: mcpServerNames
            )
            results.append(contentsOf: skillResults)
            allSkillDescriptions.append(contentsOf: descs)
            allSkillIdentities.append(contentsOf: ids)
        }

        // Global skills
        let globalSkillsDir = globalClaudeDir.appendingPathComponent("skills")
        let (globalSkillResults, globalDescs, globalIds) = lintSkills(
            skillsDir: globalSkillsDir, scope: "user", mcpServerNames: mcpServerNames
        )
        results.append(contentsOf: globalSkillResults)
        allSkillDescriptions.append(contentsOf: globalDescs)
        allSkillIdentities.append(contentsOf: globalIds)

        let skillProjectRoot = projectRoot.map { URL(fileURLWithPath: $0) }
        results.append(contentsOf: lintUnattendedSkillApprovals(
            skillsDirs: [globalSkillsDir] + (skillProjectRoot.map { [$0.appendingPathComponent(".claude/skills")] } ?? []),
            globalClaudeDir: globalClaudeDir,
            projectRoot: skillProjectRoot
        ))

        // Subagent definitions (AGT001-AGT003)
        results.append(contentsOf: lintAgents(projectRoot: projectRoot, globalDir: globalClaudeDir, mcpServerNames: mcpServerNames))

        // SKL015: the same skill name in two scopes. Claude Code loads one of
        // them and never says which, so an edit can land in the copy that is
        // not running.
        results.append(contentsOf: lintDuplicateSkillNames(allSkillIdentities))

        // SKL_AGG: aggregate description budget
        let totalDescChars = allSkillDescriptions.reduce(0) { $0 + $1.count }
        if totalDescChars > 16000 {
            results.append(LintResult(
                severity: .warning,
                checkId: .SKL_AGG,
                filePath: ".claude/skills/",
                message: "Aggregate skill descriptions total \(totalDescChars) chars, exceeding the 16,000-char context budget.",
                fix: "Shorten skill descriptions or disable unused skills.",
                displayPath: "All skills"
            ))
        }

        // Cross-cutting token estimation
        results.append(contentsOf: crossCuttingChecks(projectRoot: projectRoot, globalDir: globalClaudeDir, claudeMdFiles: claudeMdFiles))

        // Command tool-restriction checks (CMD007)
        results.append(contentsOf: lintCommandToolRestrictions(globalClaudeDir: globalClaudeDir, projectRoot: projectRoot))

        // Config health checks (CFG001-CFG006)
        let projectRootURL = projectRoot.map { URL(fileURLWithPath: $0) }
        results.append(contentsOf: lintConfig(globalClaudeDir: globalClaudeDir, projectRoot: projectRootURL))
        results.append(contentsOf: lintMcpPermissionRules(
            globalClaudeDir: globalClaudeDir, projectRoot: projectRootURL, mcpServerNames: mcpServerNames
        ))

        // Hardening baseline checks (HRD001-HRD011)
        results.append(contentsOf: lintHardening(globalClaudeDir: globalClaudeDir, projectRoot: projectRootURL))

        // Agent routing stack checks (RTG001-RTG007)
        let routingPayload = try? RoutingStackPayloadLoader.loadFromBundle()
        results.append(contentsOf: lintRouting(globalClaudeDir: globalClaudeDir, payload: routingPayload))

        // Plugin inventory checks (PLG001-PLG003)
        let plugins = await configService.loadPlugins()
        results.append(contentsOf: lintPlugins(plugins: plugins))

        // Channel plugin checks (CHN001-CHN003)
        results.append(contentsOf: lintChannels(plugins: plugins, globalClaudeDir: globalClaudeDir))

        // Hook matcher checks (HOOK001-HOOK004)
        var hookProjectPaths: [(name: String, path: String)] = []
        if let root = projectRoot {
            hookProjectPaths.append((name: (root as NSString).lastPathComponent, path: root))
        }
        let hookGroups = await configService.loadHooks(projectPaths: hookProjectPaths)
        results.append(contentsOf: lintHooks(hookGroups: hookGroups, mcpServerNames: mcpServerNames))

        // Sort by severity (errors first)
        results.sort { $0.severity < $1.severity }
        return results
    }

    // MARK: - Shared Helpers

    func makeDisplayPath(for filePath: String, projectRoot: String?, homeDir: String) -> String {
        if let root = projectRoot, filePath.hasPrefix(root) {
            let relative = String(filePath.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return relative.isEmpty ? (filePath as NSString).lastPathComponent : relative
        }
        if filePath.hasPrefix(homeDir) {
            return "~" + String(filePath.dropFirst(homeDir.count))
        }
        return (filePath as NSString).lastPathComponent
    }

    func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        } else if count >= 1_000 {
            return String(format: "%.0fK", Double(count) / 1_000)
        }
        return "\(count)"
    }
}
