import Foundation

extension ConfigService {
    // MARK: - Memory Files

    func loadMemoryFiles(projectId: String?) -> [MemoryFile] {
        var files: [MemoryFile] = []

        // 1. Global CLAUDE.md
        files.append(makeMemoryFile(
            id: "global",
            label: "CLAUDE.md",
            sublabel: "global",
            url: claudeDir.appendingPathComponent("CLAUDE.md")
        ))

        // 2. Project CLAUDE.md, or AGENTS.md when the repo has no CLAUDE.md
        // (CC 2.1.28x). The /config "Project instructions" toggle may change
        // this; it is not modelled here.
        if let projectId, let decodedPath = decodeProjectPath(projectId) {
            let root = URL(fileURLWithPath: decodedPath)
            let claudeMd = root.appendingPathComponent("CLAUDE.md")
            let agentsMd = root.appendingPathComponent("AGENTS.md")
            let useAgentsMd = !fm.fileExists(atPath: claudeMd.path)
                && !fm.fileExists(atPath: root.appendingPathComponent(".claude/CLAUDE.md").path)
                && fm.fileExists(atPath: agentsMd.path)
            files.append(makeMemoryFile(
                id: "project",
                label: useAgentsMd ? "AGENTS.md" : "CLAUDE.md",
                sublabel: "repo",
                url: useAgentsMd ? agentsMd : claudeMd
            ))
        }

        // 3. User's private per-project CLAUDE.md
        if let projectId {
            let projectDir = claudeDir
                .appendingPathComponent("projects")
                .appendingPathComponent(projectId)
            files.append(makeMemoryFile(
                id: "user-project",
                label: "CLAUDE.md",
                sublabel: "private",
                url: projectDir.appendingPathComponent("CLAUDE.md")
            ))
        }

        // 4. MEMORY.md
        if let projectId {
            let projectDir = claudeDir
                .appendingPathComponent("projects")
                .appendingPathComponent(projectId)
            let memorySubdir = projectDir.appendingPathComponent("memory").appendingPathComponent("MEMORY.md")
            let memoryDirect = projectDir.appendingPathComponent("MEMORY.md")

            let memoryURL = fm.fileExists(atPath: memorySubdir.path) ? memorySubdir : memoryDirect
            files.append(makeMemoryFile(
                id: "memory",
                label: "MEMORY.md",
                sublabel: "auto-memory",
                url: memoryURL
            ))
        }

        return files
    }

    // MARK: - Extended Config

    func loadExtendedConfig() -> ExtendedConfig {
        let settings = readJSON(at: claudeDir.appendingPathComponent("settings.json")) ?? [:]

        // Sandbox
        let sandbox: SandboxConfig?
        if let sandboxDict = settings["sandbox"] as? [String: Any] {
            let cmds = sandboxDict["unsandboxedCommands"] as? [String] ?? []
            let weaker = sandboxDict["enableWeakerNestedSandbox"] as? Bool ?? false
            let network = sandboxDict["network"] as? [String: Any]
            let denied = network?["deniedDomains"] as? [String] ?? []
            // credentials (CC 2.1.187): { files: [{path, mode}], envVars: [{name, mode}] }.
            // Tolerate both the object form and a plain string-array form.
            var credentials: SandboxCredentials? = nil
            if let credDict = sandboxDict["credentials"] as? [String: Any] {
                var modes: [String: String] = [:]
                let files: [String]
                if let arr = credDict["files"] as? [[String: Any]] {
                    files = arr.compactMap { $0["path"] as? String }
                    for entry in arr {
                        if let path = entry["path"] as? String, let mode = entry["mode"] as? String {
                            modes[path] = mode
                        }
                    }
                } else {
                    files = credDict["files"] as? [String] ?? []
                }
                let envVars: [String]
                if let arr = credDict["envVars"] as? [[String: Any]] {
                    envVars = arr.compactMap { $0["name"] as? String }
                    for entry in arr {
                        if let name = entry["name"] as? String, let mode = entry["mode"] as? String {
                            modes[name] = mode
                        }
                    }
                } else {
                    envVars = credDict["envVars"] as? [String] ?? []
                }
                credentials = SandboxCredentials(files: files, envVars: envVars, modes: modes)
            }
            let allowAppleEvents = sandboxDict["allowAppleEvents"] as? Bool ?? false
            let filesystemDisabled = (sandboxDict["filesystem"] as? [String: Any])?["disabled"] as? Bool ?? false
            // Entries are paths, or objects with a path and optional access.
            let askEntries = (sandboxDict["filesystem"] as? [String: Any])?["ask"] as? [Any] ?? []
            let askPaths = askEntries.compactMap { entry -> String? in
                if let path = entry as? String { return path }
                guard let dict = entry as? [String: Any], let path = dict["path"] as? String else { return nil }
                return dict["access"] as? String == "write" ? "\(path) (write)" : path
            }
            let localPorts = (network?["allowLocalPorts"] as? [Any] ?? []).map { "\($0)" }
            var binaryOverrides: [String: String] = [:]
            for key in ["bwrapPath", "socatPath", "ripgrep"] {
                if let value = sandboxDict[key] as? String { binaryOverrides[key] = value }
            }
            sandbox = SandboxConfig(
                unsandboxedCommands: cmds,
                enableWeakerNestedSandbox: weaker,
                deniedDomains: denied,
                credentials: credentials,
                allowAppleEvents: allowAppleEvents,
                allowNestedUserNamespaces: sandboxDict["allowNestedUserNamespaces"] as? Bool ?? false,
                autoAllowBashIfSandboxed: sandboxDict["autoAllowBashIfSandboxed"] as? Bool,
                credentialsPreset: (sandboxDict["credentials"] as? [String: Any])?["preset"] as? String,
                allowNewRepositories: sandboxDict["allowNewRepositories"] as? Bool ?? false,
                filesystemDisabled: filesystemDisabled,
                strictAllowlist: network?["strictAllowlist"] as? Bool ?? false,
                tlsTerminate: network?["tlsTerminate"] as? Bool ?? false,
                askPaths: askPaths,
                allowLocalPorts: localPorts,
                binaryOverrides: binaryOverrides
            )
        } else {
            sandbox = nil
        }

        let yolo = settings["skipDangerousModePermissionPrompt"] as? Bool ?? false
        let disableSkillShell = settings["disableSkillShellExecution"] as? Bool ?? false

        // Attribution
        let attribution: AttributionConfig?
        if settings["attribution"] as? Bool == false {
            // CC 2.1.281: the boolean form hides all commit and PR attribution.
            attribution = AttributionConfig(commitTemplate: nil, prTemplate: nil, hasDeprecatedCoAuthoredBy: false, omitSessionUrl: false, disabled: true)
        } else if let attrDict = settings["attribution"] as? [String: Any] {
            let commit = attrDict["commitMessage"] as? String
            let pr = attrDict["pullRequestDescription"] as? String
            let deprecated = settings["includeCoAuthoredBy"] != nil
            let omitSessionUrl = (attrDict["sessionUrl"] as? Bool) == false
            attribution = AttributionConfig(commitTemplate: commit, prTemplate: pr, hasDeprecatedCoAuthoredBy: deprecated, omitSessionUrl: omitSessionUrl)
        } else if settings["includeCoAuthoredBy"] != nil {
            attribution = AttributionConfig(commitTemplate: nil, prTemplate: nil, hasDeprecatedCoAuthoredBy: true)
        } else {
            attribution = nil
        }

        let prUrlTemplate = settings["prUrlTemplate"] as? String

        // AutoMode
        let autoMode: AutoModeConfig?
        if let autoModeDict = settings["autoMode"] as? [String: Any] {
            let hardDeny = autoModeDict["hard_deny"] as? [String] ?? []
            let environment = autoModeDict["environment"] as? [String] ?? []
            let classifyAllShell = autoModeDict["classifyAllShell"] as? Bool ?? false
            autoMode = AutoModeConfig(hardDeny: hardDeny, environment: environment, classifyAllShell: classifyAllShell)
        } else {
            autoMode = nil
        }

        let allowAllClaudeAiMcps = settings["allowAllClaudeAiMcps"] as? Bool
        let cleanupPeriodDays = settings["cleanupPeriodDays"] as? Int
        let respondToBashCommands = settings["respondToBashCommands"] as? Bool
        let availableModels = settings["availableModels"] as? [String] ?? []
        let enforceAvailableModels = settings["enforceAvailableModels"] as? Bool ?? false
        let requiredMinimumVersion = settings["requiredMinimumVersion"] as? String
        let requiredMaximumVersion = settings["requiredMaximumVersion"] as? String
        let crossSessionInbound = settings["crossSessionInbound"] as? String
        let dialogExpiry = settings["dialogExpiry"] as? Int
        let workflowSizeGuideline = settings["workflowSizeGuideline"] as? String
        let spellcheck = settings["spellcheck"] as? Bool
        let emojiCompletionEnabled = settings["emojiCompletionEnabled"] as? Bool
        let defaultModel = (settings["env"] as? [String: Any])?["ANTHROPIC_DEFAULT_MODEL"] as? String
        let disable1MContext = ContextWindow.isTruthyEnvValue((settings["env"] as? [String: Any])?["CLAUDE_CODE_DISABLE_1M_CONTEXT"])
        // Managed settings win; user settings are shown too so CFG026 has context.
        let managed = readJSON(at: managedSettingsURL) ?? [:]
        let deniedModels = (managed["deniedModels"] ?? settings["deniedModels"]) as? [String]
        let availableModelsMatch = (managed["availableModelsMatch"] ?? settings["availableModelsMatch"]) as? String
        let maxEffortLevel = settings["maxEffortLevel"] as? String
        let bashOutputMaxChars = settings["bashOutputMaxChars"] as? Int
        let taskOutputMaxChars = settings["taskOutputMaxChars"] as? Int
        let promptCacheTtl = settings["promptCacheTtl"] as? String
        let subagentPromptCacheTtl = settings["subagentPromptCacheTtl"] as? String
        let blockReadsOutsideWorkingDirectories = (settings["permissions"] as? [String: Any])?["blockReadsOutsideWorkingDirectories"] as? Bool

        // Plugins
        var plugins: [PluginInfo] = []
        if let enabledDict = settings["enabledPlugins"] as? [String: Any] {
            for (key, value) in enabledDict.sorted(by: { $0.key < $1.key }) {
                let enabled = (value as? NSNumber)?.boolValue ?? true
                let parts = key.split(separator: "@", maxSplits: 1)
                let name = String(parts.first ?? Substring(key))
                let marketplace = parts.count > 1 ? String(parts[1]) : nil
                plugins.append(PluginInfo(fullName: key, name: name, marketplace: marketplace, enabled: enabled))
            }
        }
        // Also include skipped plugins as disabled
        if let skipped = settings["skippedPlugins"] as? [String] {
            for key in skipped where !plugins.contains(where: { $0.fullName == key }) {
                let parts = key.split(separator: "@", maxSplits: 1)
                let name = String(parts.first ?? Substring(key))
                let marketplace = parts.count > 1 ? String(parts[1]) : nil
                plugins.append(PluginInfo(fullName: key, name: name, marketplace: marketplace, enabled: false))
            }
        }

        // Marketplaces
        var marketplaces: [MarketplaceSource] = []
        // CC 2.1.232 accepts `additionalMarketplaces` as an alias; a config using the
        // newer spelling looked like it had no extra marketplaces at all.
        let extraMarketplaces = (settings["extraKnownMarketplaces"] as? [String: Any])
            ?? (settings["additionalMarketplaces"] as? [String: Any])
        if let extraDict = extraMarketplaces {
            for (name, value) in extraDict.sorted(by: { $0.key < $1.key }) {
                if let info = value as? [String: Any] {
                    let sourceType = info["type"] as? String ?? "unknown"
                    // `url` covers the archive source (CC 2.1.224), `command` the
                    // locally-resolved one (CC 2.1.229); both showed a blank detail.
                    let detail = (info["repo"] as? String)
                        ?? (info["package"] as? String)
                        ?? (info["directory"] as? String)
                        ?? (info["url"] as? String)
                        ?? (info["command"] as? String)
                        ?? ""
                    marketplaces.append(MarketplaceSource(name: name, sourceType: sourceType, detail: detail))
                } else if let str = value as? String {
                    marketplaces.append(MarketplaceSource(name: name, sourceType: "url", detail: str))
                }
            }
        }

        // Profile from ~/.claude.json
        let homeDir = FileManager.default.homeDirectoryForCurrentUser
        let profile: ClaudeProfile?
        if let profileJson = readJSON(at: homeDir.appendingPathComponent(".claude.json")) {
            let email: String?
            if let oauth = profileJson["oauthAccount"] as? [String: Any],
               let rawEmail = oauth["email"] as? String {
                email = maskEmail(rawEmail)
            } else {
                email = nil
            }
            let orgRole: String?
            if let oauth = profileJson["oauthAccount"] as? [String: Any] {
                orgRole = oauth["orgRole"] as? String
            } else {
                orgRole = nil
            }

            profile = ClaudeProfile(
                numStartups: profileJson["numStartups"] as? Int,
                theme: profileJson["theme"] as? String,
                autoUpdatesChannel: profileJson["autoUpdatesChannel"] as? String,
                hasCompletedOnboarding: profileJson["hasCompletedOnboarding"] as? Bool,
                lastOnboardingVersion: profileJson["lastOnboardingVersion"] as? String,
                lastReleaseNotesSeen: profileJson["lastReleaseNotesSeen"] as? String,
                shiftEnterKeyBindingInstalled: profileJson["shiftEnterKeyBindingInstalled"] as? Bool,
                maskedEmail: email,
                orgRole: orgRole
            )
        } else {
            profile = nil
        }

        return ExtendedConfig(
            sandbox: sandbox,
            skipDangerousModePermissionPrompt: yolo,
            disableSkillShellExecution: disableSkillShell,
            attribution: attribution,
            prUrlTemplate: prUrlTemplate,
            plugins: plugins,
            marketplaces: marketplaces,
            profile: profile,
            autoMode: autoMode,
            allowAllClaudeAiMcps: allowAllClaudeAiMcps,
            cleanupPeriodDays: cleanupPeriodDays,
            respondToBashCommands: respondToBashCommands,
            availableModels: availableModels,
            enforceAvailableModels: enforceAvailableModels,
            requiredMinimumVersion: requiredMinimumVersion,
            requiredMaximumVersion: requiredMaximumVersion,
            crossSessionInbound: crossSessionInbound,
            dialogExpiry: dialogExpiry,
            workflowSizeGuideline: workflowSizeGuideline,
            spellcheck: spellcheck,
            emojiCompletionEnabled: emojiCompletionEnabled,
            defaultModel: defaultModel,
            maxEffortLevel: maxEffortLevel,
            bashOutputMaxChars: bashOutputMaxChars,
            taskOutputMaxChars: taskOutputMaxChars,
            promptCacheTtl: promptCacheTtl,
            subagentPromptCacheTtl: subagentPromptCacheTtl,
            blockReadsOutsideWorkingDirectories: blockReadsOutsideWorkingDirectories,
            deniedModels: deniedModels,
            availableModelsMatch: availableModelsMatch,
            disable1MContext: disable1MContext
        )
    }

    func makeMemoryFile(id: String, label: String, sublabel: String, url: URL) -> MemoryFile {
        let path = url.path

        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path),
              let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else {
            return MemoryFile(id: id, label: label, sublabel: sublabel, path: path, content: nil, sizeBytes: nil)
        }

        return MemoryFile(
            id: id, label: label, sublabel: sublabel, path: path,
            content: content, sizeBytes: (attrs[.size] as? Int) ?? data.count
        )
    }

    func maskEmail(_ email: String) -> String {
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2 else { return "***" }
        let local = parts[0]
        let domain = parts[1]
        let prefix = local.prefix(2)
        return "\(prefix)***@\(domain)"
    }

    func decodeProjectPath(_ projectId: String) -> String? {
        guard projectId.hasPrefix("-") else { return nil }
        let segments = projectId.dropFirst().split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard !segments.isEmpty else { return nil }

        var resolved = ""
        var i = 0
        while i < segments.count {
            var candidate = resolved + "/" + segments[i]
            var j = i
            // If this single segment isn't a directory, try joining with next segments via hyphen
            while !fm.fileExists(atPath: candidate) && j + 1 < segments.count {
                j += 1
                candidate += "-" + segments[j]
            }
            resolved = candidate
            i = j + 1
        }

        guard fm.fileExists(atPath: resolved) else { return nil }
        return resolved
    }
}

