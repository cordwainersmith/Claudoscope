import XCTest
@testable import Claudoscope

final class ExtendedConfigTests: XCTestCase {
    private var tempRoot: URL!
    private var claudeDir: URL!
    private var service: ConfigService!

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("claudoscope-extconfig-tests-\(UUID().uuidString)")
        claudeDir = tempRoot.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        service = ConfigService(claudeDir: claudeDir)
    }

    override func tearDown() async throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try await super.tearDown()
    }

    private func writeSettings(_ obj: [String: Any]) throws {
        let url = claudeDir.appendingPathComponent("settings.json")
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted])
        try data.write(to: url)
    }

    // MARK: - prUrlTemplate (Claude Code 2.1.119)

    func testPrUrlTemplateRoundTrips() async throws {
        try writeSettings([
            "prUrlTemplate": "https://review.example.com/pr/{branch}"
        ])

        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.prUrlTemplate, "https://review.example.com/pr/{branch}")
    }

    func testPrUrlTemplateAbsentWhenUnset() async throws {
        try writeSettings([:])

        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.prUrlTemplate)
    }

    func testPrUrlTemplateIsIndependentOfAttribution() async throws {
        // prUrlTemplate is a top-level key, not nested under attribution.
        // It should populate even when attribution is absent.
        try writeSettings([
            "prUrlTemplate": "https://gitlab.example.com/{pr}"
        ])

        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.attribution)
        XCTAssertEqual(ext.prUrlTemplate, "https://gitlab.example.com/{pr}")
    }

    func testPrUrlTemplateCoexistsWithAttribution() async throws {
        try writeSettings([
            "attribution": [
                "commitMessage": "ci: {summary}",
                "pullRequestDescription": "## Summary\n{body}"
            ],
            "prUrlTemplate": "https://review.example.com/{pr}"
        ])

        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.attribution?.commitTemplate, "ci: {summary}")
        XCTAssertEqual(ext.attribution?.prTemplate, "## Summary\n{body}")
        XCTAssertEqual(ext.prUrlTemplate, "https://review.example.com/{pr}")
    }

    // MARK: - autoMode (CC 2.1.136)

    func testAutoModeAbsentWhenUnset() async throws {
        try writeSettings([:])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.autoMode)
    }

    func testAutoModeHardDenyParsed() async throws {
        try writeSettings([
            "autoMode": [
                "hard_deny": ["Bash(rm *)", "WebFetch(*)"],
                "environment": []
            ]
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertNotNil(ext.autoMode)
        XCTAssertEqual(ext.autoMode?.hardDeny, ["Bash(rm *)", "WebFetch(*)"])
        XCTAssertEqual(ext.autoMode?.environment, [])
    }

    func testAutoModeEnvironmentParsed() async throws {
        try writeSettings([
            "autoMode": [
                "environment": ["$defaults", "github.com"],
                "hard_deny": []
            ]
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertNotNil(ext.autoMode)
        XCTAssertEqual(ext.autoMode?.environment, ["$defaults", "github.com"])
        XCTAssertEqual(ext.autoMode?.hardDeny, [])
    }

    func testAutoModeEmptyBlockYieldsEmptyArrays() async throws {
        try writeSettings([
            "autoMode": [String: Any]()
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertNotNil(ext.autoMode)
        XCTAssertEqual(ext.autoMode?.hardDeny, [])
        XCTAssertEqual(ext.autoMode?.environment, [])
    }

    // MARK: - allowAllClaudeAiMcps (CC 2.1.149)

    func testAllowAllClaudeAiMcpsAbsentWhenUnset() async throws {
        try writeSettings([:])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.allowAllClaudeAiMcps)
    }

    func testAllowAllClaudeAiMcpsTrueWhenSet() async throws {
        try writeSettings(["allowAllClaudeAiMcps": true])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.allowAllClaudeAiMcps, true)
    }

    func testAllowAllClaudeAiMcpsFalseWhenSetFalse() async throws {
        try writeSettings(["allowAllClaudeAiMcps": false])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.allowAllClaudeAiMcps, false)
    }

    // MARK: - cleanupPeriodDays (transcript retention)

    func testCleanupPeriodDaysParsed() async throws {
        try writeSettings(["cleanupPeriodDays": 90])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.cleanupPeriodDays, 90)
    }

    func testCleanupPeriodDaysNilWhenUnset() async throws {
        try writeSettings([:])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.cleanupPeriodDays)
    }

    // MARK: - sandbox.filesystem.ask / network.allowLocalPorts (CC 2.1.354 / 2.1.352)

    func testSandboxAskPathsAndLocalPorts() async throws {
        try writeSettings(["sandbox": [
            "filesystem": ["ask": ["~/Notes", ["path": "~/Reports", "access": "write"], ["access": "write"]]],
            "network": ["allowLocalPorts": [53, 8080]],
        ]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.sandbox?.askPaths, ["~/Notes", "~/Reports (write)"])
        XCTAssertEqual(ext.sandbox?.allowLocalPorts, ["53", "8080"])
    }

    // MARK: - sandbox.credentials / allowAppleEvents (CC 2.1.187 / 2.1.181)

    func testSandboxCredentialsObjectFormParsed() async throws {
        try writeSettings([
            "sandbox": [
                "credentials": [
                    "files": [["path": "~/.aws/credentials", "mode": "deny"]],
                    "envVars": [["name": "AWS_SECRET_ACCESS_KEY", "mode": "deny"]]
                ]
            ]
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.sandbox?.credentials?.files, ["~/.aws/credentials"])
        XCTAssertEqual(ext.sandbox?.credentials?.envVars, ["AWS_SECRET_ACCESS_KEY"])
    }

    func testSandboxCredentialsStringArrayFormParsed() async throws {
        try writeSettings([
            "sandbox": ["credentials": ["files": ["~/.netrc"], "envVars": ["TOKEN"]]]
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.sandbox?.credentials?.files, ["~/.netrc"])
        XCTAssertEqual(ext.sandbox?.credentials?.envVars, ["TOKEN"])
    }

    func testSandboxAllowAppleEventsParsed() async throws {
        try writeSettings(["sandbox": ["allowAppleEvents": true]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.sandbox?.allowAppleEvents, true)
    }

    func testSandboxCredentialsAbsentByDefault() async throws {
        try writeSettings(["sandbox": ["enabled": true]])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.sandbox?.credentials)
        XCTAssertEqual(ext.sandbox?.allowAppleEvents, false)
    }

    func testSandboxAutoAllowBashDecodes() async throws {
        try writeSettings(["sandbox": ["enabled": true, "autoAllowBashIfSandboxed": false]])
        do { let ext = await service.loadExtendedConfig(); XCTAssertEqual(ext.sandbox?.autoAllowBashIfSandboxed, false) }

        try writeSettings(["sandbox": ["autoAllowBashIfSandboxed": true]])
        do { let ext = await service.loadExtendedConfig(); XCTAssertEqual(ext.sandbox?.autoAllowBashIfSandboxed, true) }

        try writeSettings(["sandbox": ["enabled": true]])
        do { let ext = await service.loadExtendedConfig(); XCTAssertNil(ext.sandbox?.autoAllowBashIfSandboxed) }
    }

    // MARK: - attribution.sessionUrl (CC 2.1.183)

    func testAttributionSessionUrlOmittedWhenFalse() async throws {
        try writeSettings(["attribution": ["sessionUrl": false]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.attribution?.omitSessionUrl, true)
    }

    func testAttributionSessionUrlNotOmittedByDefault() async throws {
        try writeSettings(["attribution": ["commitMessage": "x"]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.attribution?.omitSessionUrl, false)
    }

    // MARK: - autoMode.classifyAllShell (CC 2.1.193)

    func testAutoModeClassifyAllShellParsed() async throws {
        try writeSettings(["autoMode": ["classifyAllShell": true]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.autoMode?.classifyAllShell, true)
    }

    // MARK: - availableModels / enforce / version pins / respondToBashCommands

    func testAvailableModelsAndEnforceParsed() async throws {
        try writeSettings([
            "availableModels": ["claude-opus-4-8", "claude-sonnet-4-6"],
            "enforceAvailableModels": true
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.availableModels, ["claude-opus-4-8", "claude-sonnet-4-6"])
        XCTAssertTrue(ext.enforceAvailableModels)
    }

    func testRequiredVersionsParsed() async throws {
        try writeSettings([
            "requiredMinimumVersion": "2.1.180",
            "requiredMaximumVersion": "2.2.0"
        ])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.requiredMinimumVersion, "2.1.180")
        XCTAssertEqual(ext.requiredMaximumVersion, "2.2.0")
    }

    func testRespondToBashCommandsParsed() async throws {
        try writeSettings(["respondToBashCommands": false])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.respondToBashCommands, false)
    }

    func testNewKeysDefaultWhenUnset() async throws {
        try writeSettings([:])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.respondToBashCommands)
        XCTAssertEqual(ext.availableModels, [])
        XCTAssertFalse(ext.enforceAvailableModels)
        XCTAssertNil(ext.requiredMinimumVersion)
        XCTAssertNil(ext.requiredMaximumVersion)
    }

    // MARK: - CC 2.1.250-2.1.253 scalar keys

    func testOutputAndEffortAndCacheTtlKeysRoundTrip() async throws {
        try writeSettings([
            "maxEffortLevel": "medium",
            "bashOutputMaxChars": 64_000,
            "taskOutputMaxChars": 32_000,
            "promptCacheTtl": "1h",
            "subagentPromptCacheTtl": "5m"
        ])

        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.maxEffortLevel, "medium")
        XCTAssertEqual(ext.bashOutputMaxChars, 64_000)
        XCTAssertEqual(ext.taskOutputMaxChars, 32_000)
        XCTAssertEqual(ext.promptCacheTtl, "1h")
        XCTAssertEqual(ext.subagentPromptCacheTtl, "5m")
    }

    func testNewScalarKeysAreNilWhenAbsent() async throws {
        try writeSettings([:])
        let ext = await service.loadExtendedConfig()
        XCTAssertNil(ext.maxEffortLevel)
        XCTAssertNil(ext.bashOutputMaxChars)
        XCTAssertNil(ext.taskOutputMaxChars)
        XCTAssertNil(ext.promptCacheTtl)
        XCTAssertNil(ext.subagentPromptCacheTtl)
        XCTAssertNil(ext.blockReadsOutsideWorkingDirectories)
    }

    /// blockReadsOutsideWorkingDirectories lives under `permissions`, not at the
    /// top level, so a top-level copy must not be picked up.
    func testBlockReadsOutsideWorkingDirectoriesReadsFromPermissions() async throws {
        try writeSettings(["permissions": ["blockReadsOutsideWorkingDirectories": true]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.blockReadsOutsideWorkingDirectories, true)

        try writeSettings(["blockReadsOutsideWorkingDirectories": true])
        let topLevel = await service.loadExtendedConfig()
        XCTAssertNil(topLevel.blockReadsOutsideWorkingDirectories)
    }

    func testDisable1MContextDecodesFromEnv() async throws {
        try writeSettings(["env": ["CLAUDE_CODE_DISABLE_1M_CONTEXT": "1"]])
        let ext = await service.loadExtendedConfig()
        XCTAssertTrue(ext.disable1MContext)

        try writeSettings(["env": ["CLAUDE_CODE_DISABLE_1M_CONTEXT": "0"]])
        let off = await service.loadExtendedConfig()
        XCTAssertFalse(off.disable1MContext)

        try writeSettings(["CLAUDE_CODE_DISABLE_1M_CONTEXT": "1"])
        let topLevel = await service.loadExtendedConfig()
        XCTAssertFalse(topLevel.disable1MContext)
    }


    // MARK: - installed_plugins.json per-scope records (PLG004 input)

    func testPluginInstallationsParsePerScope() async throws {
        let pluginsDir = claudeDir.appendingPathComponent("plugins")
        try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
        let obj: [String: Any] = [
            "version": 2,
            "plugins": [
                "frontend-design@official": [
                    [
                        "scope": "user",
                        "version": "76c85b73",
                        "installedAt": "2026-03-05T16:53:46.994Z",
                        "lastUpdated": "2026-09-16T05:46:39.165Z",
                        "gitCommitSha": "76c85b7366c8be78ce3ac67dd21945b3960d1a8c"
                    ],
                    [
                        "scope": "project",
                        "projectPath": "/Users/x/projects/agent-hive",
                        "version": "unknown",
                        "gitCommitSha": "ff2a7b576c20b2f1a777c497455e5d1e443f23e9"
                    ]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: obj)
        try data.write(to: pluginsDir.appendingPathComponent("installed_plugins.json"))

        let installs = await service.loadPluginInstallations()["frontend-design@official"]
        XCTAssertEqual(installs?.count, 2)
        XCTAssertEqual(installs?.map(\.scope), ["project", "user"], "sorted by scope")
        XCTAssertEqual(installs?.first(where: { $0.scope == "project" })?.projectPath,
                       "/Users/x/projects/agent-hive")
        XCTAssertEqual(installs?.first(where: { $0.scope == "user" })?.shortSha, "76c85b73")
        XCTAssertNil(installs?.first(where: { $0.scope == "project" })?.installedAt)
    }

    func testPluginInstallationsEmptyWhenFileMissing() async {
        let installs = await service.loadPluginInstallations()
        XCTAssertTrue(installs.isEmpty)
    }

    // MARK: - attribution: false (CC 2.1.281)

    func testBooleanAttributionFalseMarksDisabled() async throws {
        try writeSettings(["attribution": false])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.attribution?.disabled, true)
        XCTAssertNil(ext.attribution?.commitTemplate)
    }

    func testObjectAttributionIsNotDisabled() async throws {
        try writeSettings(["attribution": ["commitMessage": "x"]])
        let ext = await service.loadExtendedConfig()
        XCTAssertEqual(ext.attribution?.disabled, false)
    }

    // MARK: - deniedModels / availableModelsMatch (CC 2.1.283)

    private func serviceWithManaged(_ managed: [String: Any]?) throws -> ConfigService {
        let url = tempRoot.appendingPathComponent("managed-settings.json")
        if let managed {
            try JSONSerialization.data(withJSONObject: managed).write(to: url)
        }
        return ConfigService(claudeDir: claudeDir, managedSettingsURL: url)
    }

    func testModelPolicyReadFromManagedSettings() async throws {
        try writeSettings([:])
        let svc = try serviceWithManaged(["deniedModels": ["claude-opus-4-1"], "availableModelsMatch": "^claude-"])
        let ext = await svc.loadExtendedConfig()
        XCTAssertEqual(ext.deniedModels, ["claude-opus-4-1"])
        XCTAssertEqual(ext.availableModelsMatch, "^claude-")
    }

    func testManagedModelPolicyWinsOverUserSettings() async throws {
        try writeSettings(["deniedModels": ["user-model"]])
        let svc = try serviceWithManaged(["deniedModels": ["managed-model"]])
        let ext = await svc.loadExtendedConfig()
        XCTAssertEqual(ext.deniedModels, ["managed-model"])
    }

    func testModelPolicyNilWhenUnset() async throws {
        try writeSettings([:])
        let svc = try serviceWithManaged(nil)
        let ext = await svc.loadExtendedConfig()
        XCTAssertNil(ext.deniedModels)
        XCTAssertNil(ext.availableModelsMatch)
    }
}
