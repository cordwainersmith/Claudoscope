import SwiftUI

// MARK: - Settings Sections

extension SettingsMainPanelView {

    // MARK: - Section Builder

    @ViewBuilder
    func settingsSection<Content: View>(
        id: String,
        icon: String,
        title: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let isExpanded = Binding<Bool>(
            get: { expandedSections.contains(id) },
            set: { newValue in
                if newValue {
                    expandedSections.insert(id)
                } else {
                    expandedSections.remove(id)
                }
            }
        )

        DisclosureGroup(isExpanded: isExpanded) {
            content()
                .padding(.top, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .padding(12)
        .background(.bar)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        )
    }

    // MARK: - Empty Hint

    @ViewBuilder
    func settingsEmptyHint(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "minus.circle")
                .font(.system(size: 12))
            Text(message)
                .font(.system(size: 12))
        }
        .foregroundStyle(.tertiary)
        .padding(12)
    }

    // MARK: - Appearance Section

    @ViewBuilder
    func appearanceSection() -> some View {
        settingsSection(id: "appearance", icon: "paintbrush", title: "Appearance") {
            HStack(spacing: 8) {
                ForEach(AppAppearance.allCases, id: \.rawValue) { option in
                    Button {
                        store.appearance = option
                        MainWindowController.shared.applyAppearance(option)
                    } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(previewFill(for: option))
                                .frame(width: 64, height: 40)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(
                                            store.appearance == option ? Color.accentColor : Color.secondary.opacity(0.3),
                                            lineWidth: store.appearance == option ? 2 : 1
                                        )
                                )

                            Text(option.label)
                                .font(.system(size: 12, weight: store.appearance == option ? .medium : .regular))
                                .foregroundStyle(store.appearance == option ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)

            Divider().padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 4) {
                @Bindable var store = store
                Toggle("Monochrome menu bar icon", isOn: $store.monochromeMenuBarIcon)
                    .toggleStyle(.checkbox)
                    .font(Typography.body)

                Text("Use a solid black/white icon that adapts to the menu bar, instead of full color.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)

            Divider().padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 4) {
                @Bindable var store = store
                Toggle("Show live session count in the menu bar", isOn: $store.showMenuBarSessionCount)
                    .toggleStyle(.checkbox)
                    .font(Typography.body)

                Text("A badge next to the icon with the number of running sessions. It turns amber when one is waiting on you and red when a wait has gone long.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    // MARK: - Model Section

    @ViewBuilder
    func modelSection(_ dict: [String: Any]) -> some View {
        let model = dict["model"] as? String
        let smallModel = dict["smallFastModel"] as? String
        // fallbackModel (CC 2.1.166) is a string or an ordered list of up to three fallbacks.
        let fallbackModel: String? = {
            if let s = dict["fallbackModel"] as? String { return s }
            if let arr = dict["fallbackModel"] as? [Any] {
                let strs = arr.compactMap { $0 as? String }
                return strs.isEmpty ? nil : strs.joined(separator: " → ")
            }
            return nil
        }()
        let availableModels = dict["availableModels"] as? [String] ?? []
        let enforceModels = dict["enforceAvailableModels"] as? Bool ?? false
        let deniedModels = store.extendedConfig?.deniedModels ?? []
        let availableModelsMatch = store.extendedConfig?.availableModelsMatch
        settingsSection(id: "model", icon: "cpu", title: "Model") {
            if model != nil || smallModel != nil || fallbackModel != nil || !availableModels.isEmpty
                || !deniedModels.isEmpty || availableModelsMatch != nil {
                VStack(spacing: 0) {
                    if let model = model {
                        SettingsKeyValueRow(key: "model", value: model, mono: true)
                    }
                    if let smallModel = smallModel {
                        if model != nil { Divider().padding(.horizontal, 12) }
                        SettingsKeyValueRow(key: "smallFastModel", value: smallModel, mono: true)
                    }
                    if let fallbackModel = fallbackModel {
                        if model != nil || smallModel != nil { Divider().padding(.horizontal, 12) }
                        SettingsKeyValueRow(key: "fallbackModel", value: fallbackModel, mono: true)
                    }
                    if !availableModels.isEmpty {
                        if model != nil || smallModel != nil || fallbackModel != nil { Divider().padding(.horizontal, 12) }
                        SettingsKeyValueRow(
                            key: enforceModels ? "availableModels (enforced)" : "availableModels",
                            value: availableModels.joined(separator: ", "),
                            mono: true
                        )
                    }
                    if let availableModelsMatch {
                        if model != nil || smallModel != nil || fallbackModel != nil || !availableModels.isEmpty { Divider().padding(.horizontal, 12) }
                        SettingsKeyValueRow(key: "availableModelsMatch", value: availableModelsMatch, mono: true)
                    }
                    if !deniedModels.isEmpty {
                        if model != nil || smallModel != nil || fallbackModel != nil || !availableModels.isEmpty || availableModelsMatch != nil { Divider().padding(.horizontal, 12) }
                        SettingsKeyValueRow(key: "deniedModels", value: deniedModels.joined(separator: ", "), mono: true)
                    }
                }
            } else {
                settingsEmptyHint("Using default model. Set \"model\" in settings.json to override.")
            }
        }
    }

    // MARK: - Permissions Section

    @ViewBuilder
    func permissionsSection(_ dict: [String: Any]) -> some View {
        let permissions = dict["permissions"] as? [String: Any]
        let allowList = permissions?["allow"] as? [String] ?? []
        let denyList = permissions?["deny"] as? [String] ?? []
        let blockOutsideReads = permissions?["blockReadsOutsideWorkingDirectories"] as? Bool
        let blockOutsideWrites = permissions?["blockWritesOutsideWorkingDirectories"] as? Bool
        let denyInsteadOfPrompting = permissions?["denyInsteadOfPrompting"] as? Bool ?? false

        settingsSection(id: "permissions", icon: "shield", title: "Permissions") {
            if !allowList.isEmpty || !denyList.isEmpty || blockOutsideReads != nil || blockOutsideWrites != nil
                || denyInsteadOfPrompting {
                VStack(alignment: .leading, spacing: 12) {
                    if denyInsteadOfPrompting {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.raised.fill")
                                .font(.system(size: 11))
                            Text("Calls that would prompt are denied instead (denyInsteadOfPrompting)")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                    }

                    if let blockOutsideWrites {
                        HStack(spacing: 6) {
                            Image(systemName: blockOutsideWrites ? "lock.fill" : "lock.open")
                                .font(.system(size: 11))
                            Text(blockOutsideWrites
                                 ? "Writes confined to the working directories"
                                 : "Writes not confined: blockWritesOutsideWorkingDirectories is off")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(blockOutsideWrites ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                        .padding(.horizontal, 12)
                    }

                    if let blockOutsideReads {
                        HStack(spacing: 6) {
                            Image(systemName: blockOutsideReads ? "lock.fill" : "lock.open")
                                .font(.system(size: 11))
                            Text(blockOutsideReads
                                 ? "Reads confined to the working directories"
                                 : "Reads not confined: blockReadsOutsideWorkingDirectories is off")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(blockOutsideReads ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                        .padding(.horizontal, 12)
                    }

                    if !allowList.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Allow")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)

                            FlowLayout(spacing: 6) {
                                ForEach(allowList, id: \.self) { item in
                                    Text(item)
                                        .font(Typography.code)
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.green.opacity(0.1))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }

                    if !denyList.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Deny")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)

                            FlowLayout(spacing: 6) {
                                ForEach(denyList, id: \.self) { item in
                                    Text(item)
                                        .font(Typography.code)
                                        .foregroundStyle(.red)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.red.opacity(0.1))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.vertical, 8)
            } else {
                settingsEmptyHint("No permission overrides configured. Claude Code will prompt for each tool.")
            }
        }
    }

    // MARK: - Security Section

    @ViewBuilder
    func securitySection() -> some View {
        let ext = store.extendedConfig
        let yolo = ext?.skipDangerousModePermissionPrompt ?? false
        let sandbox = ext?.sandbox
        let hasUnsandboxed = !(sandbox?.unsandboxedCommands ?? []).isEmpty
        let weakerSandbox = sandbox?.enableWeakerNestedSandbox ?? false
        let deniedDomains = sandbox?.deniedDomains ?? []
        let hasDeniedDomains = !deniedDomains.isEmpty
        let skillShellDisabled = ext?.disableSkillShellExecution ?? false
        let credentials = sandbox?.credentials
        let hasCredentialProtection = !((credentials?.files ?? []).isEmpty && (credentials?.envVars ?? []).isEmpty)
        let allowAppleEvents = sandbox?.allowAppleEvents ?? false
        let allowNestedNamespaces = sandbox?.allowNestedUserNamespaces ?? false
        let autoAllowSandboxedBash = sandbox?.autoAllowBashIfSandboxed == true
        let credentialsExposed = sandbox?.credentialsPreset == "none"
        let allowNewRepositories = sandbox?.allowNewRepositories ?? false
        let askPaths = sandbox?.askPaths ?? []
        let allowLocalPorts = sandbox?.allowLocalPorts ?? []
        let isDefault = !yolo && !hasUnsandboxed && !weakerSandbox && !hasDeniedDomains && !allowAppleEvents
            && !allowNestedNamespaces && !hasCredentialProtection && !autoAllowSandboxedBash
            && !credentialsExposed && !allowNewRepositories && askPaths.isEmpty && allowLocalPorts.isEmpty

        settingsSection(id: "security", icon: "lock.shield", title: "Security") {
            VStack(alignment: .leading, spacing: 8) {
                if yolo {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                        Text("Auto-approve mode active: permission prompts for destructive operations are skipped")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(.horizontal, 12)
                }

                if hasUnsandboxed {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Unsandboxed Commands")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        FlowLayout(spacing: 6) {
                            ForEach(sandbox!.unsandboxedCommands, id: \.self) { cmd in
                                Text(cmd)
                                    .font(Typography.code)
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }

                if weakerSandbox {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Weaker nested sandbox enabled")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if hasDeniedDomains {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Denied Network Domains")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        FlowLayout(spacing: 6) {
                            ForEach(deniedDomains, id: \.self) { domain in
                                Text(domain)
                                    .font(Typography.code)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.red.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }

                if allowAppleEvents {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Apple Events allowed from sandbox")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if allowNestedNamespaces {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Nested user namespaces allowed: sandboxed commands can get around file protections")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if credentialsExposed {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Credential hiding off: sandboxed commands can read SSH keys, cloud logins and Claude Code's sign-in tokens")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if allowNewRepositories {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Sandboxed commands can clone or create git repositories in the project")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if !allowLocalPorts.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Sandboxed commands can connect to local ports: \(allowLocalPorts.joined(separator: ", "))")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if !askPaths.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Paths Sandboxed Commands Ask For")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        FlowLayout(spacing: 6) {
                            ForEach(askPaths, id: \.self) { path in
                                Text(path)
                                    .font(Typography.code)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }

                if autoAllowSandboxedBash {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Sandboxed Bash runs without permission prompts")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if hasCredentialProtection {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                        Text("Credential protection configured")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                }

                let hasPlugins = !(ext?.plugins ?? []).isEmpty
                if hasPlugins && !skillShellDisabled {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Skill shell execution is enabled")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 12)
                }

                if isDefault {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                        Text("Default security posture")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                }

                Divider()
                    .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 4) {
                    @Bindable var store = store
                    Toggle("Real-time secret scanning", isOn: $store.realtimeSecretScanEnabled)
                        .toggleStyle(.checkbox)
                        .font(Typography.body)

                    Text("Scan active sessions for leaked secrets and show alerts.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Button("Reset dismissed alerts") {
                        store.clearAlertedSecrets()
                    }
                    .font(.system(size: 11))
                    .padding(.top, 2)
                }
                .padding(.horizontal, 12)
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: - General Section

    func generalEntries(from dict: [String: Any]) -> [(key: String, value: String)] {
        let generalKeys: Set<String> = [
            "cleanupPeriodDays", "autoMemoryEnabled"
        ]
        let knownTopLevel: Set<String> = [
            "model", "smallFastModel", "fallbackModel", "permissions",
            "env", "hooks",
            "sandbox", "skipDangerousModePermissionPrompt", "disableSkillShellExecution",
            "attribution", "includeCoAuthoredBy",
            "autoUpdatesChannel",
            "enabledPlugins", "extraKnownMarketplaces",
            "skippedPlugins", "skippedMarketplaces", "strictKnownMarketplaces",
            "respondToBashCommands", "availableModels", "enforceAvailableModels"
        ]
        var entries: [(key: String, value: String)] = []
        for key in dict.keys.sorted() {
            if generalKeys.contains(key) || !knownTopLevel.contains(key) {
                let val = dict[key]
                if val is [String: Any] || val is [Any] { continue }
                entries.append((key: key, value: stringValue(val)))
            }
        }
        return entries
    }

    @ViewBuilder
    func generalSection(_ dict: [String: Any]) -> some View {
        let entries = generalEntries(from: dict)
        let currentCleanup = dict["cleanupPeriodDays"] as? Int

        settingsSection(id: "general", icon: "gear", title: "General") {
            VStack(alignment: .leading, spacing: 0) {
                LaunchAtLoginRow()

                Divider().padding(.horizontal, 12)

                // Cleanup period highlight
                CleanupPeriodRow(
                    currentDays: currentCleanup,
                    settingsPath: settingsPath,
                    onUpdated: { loadSettings() }
                )

                if !entries.isEmpty {
                    // Filter out cleanupPeriodDays since we show it above
                    let otherEntries = entries.filter { $0.key != "cleanupPeriodDays" }
                    if !otherEntries.isEmpty {
                        Divider().padding(.horizontal, 12)
                        ForEach(Array(otherEntries.enumerated()), id: \.offset) { index, entry in
                            SettingsKeyValueRow(key: entry.key, value: entry.value)
                            if index < otherEntries.count - 1 {
                                Divider().padding(.horizontal, 12)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Environment Section

    @ViewBuilder
    func environmentSection(_ dict: [String: Any]) -> some View {
        let env = dict["env"] as? [String: Any] ?? [:]
        settingsSection(id: "environment", icon: "terminal", title: "Environment") {
            if !env.isEmpty {
                VStack(spacing: 0) {
                    let sortedKeys = env.keys.sorted()
                    ForEach(Array(sortedKeys.enumerated()), id: \.offset) { index, key in
                        SettingsKeyValueRow(
                            key: key,
                            value: stringValue(env[key]),
                            mono: true
                        )
                        if index < sortedKeys.count - 1 {
                            Divider().padding(.horizontal, 12)
                        }
                    }
                }
            } else {
                settingsEmptyHint("No environment variables configured. Add an \"env\" key to settings.json to inject variables into Claude Code's shell.")
            }
        }
    }

    // MARK: - Pricing Section

    /// Contracted rates come from the organization's managed settings, which
    /// Claude Code reads only from `/Library/Application Support/ClaudeCode/`.
    /// Read-only here on purpose: it is not the user's key to change, and the
    /// banner exists so "why doesn't this match list price" has a visible
    /// answer rather than looking like an estimator bug.
    @ViewBuilder
    private var managedPricingBanner: some View {
        let managed = store.managedPricing
        if !managed.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "building.2")
                        .font(.system(size: 11))
                    Text("Contracted rates from managed settings are in effect")
                        .font(.system(size: 12, weight: .medium))
                }
                Text(managedPricingDetail(managed))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.okabeBlue.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 12)
        }
    }

    private func managedPricingDetail(_ managed: ManagedPricingOverride) -> String {
        var parts: [String] = []
        if let m = managed.multiplier {
            parts.append(String(format: "all costs scaled by %.2f", m))
        }
        if !managed.overrides.isEmpty {
            let names = managed.overrides.keys.sorted().joined(separator: ", ")
            parts.append("custom rates for \(names)")
        }
        return "The rates below are overridden: " + parts.joined(separator: "; ")
            + ". Set by your organization in managed-settings.json, so it cannot be changed here."
    }

    @ViewBuilder
    func pricingSection() -> some View {
        settingsSection(id: "pricing", icon: "dollarsign.circle", title: "Pricing") {
            VStack(alignment: .leading, spacing: 12) {
                managedPricingBanner

                // Provider toggle
                VStack(alignment: .leading, spacing: 6) {
                    Text("Provider")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)

                    HStack(spacing: 0) {
                        ForEach(PricingProvider.allCases, id: \.self) { provider in
                            Button {
                                store.pricingProvider = provider
                                store.rescanAllSessions()
                            } label: {
                                Text(provider == .anthropic ? "Anthropic" : "Vertex AI")
                                    .font(Typography.bodyMedium)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(store.pricingProvider == provider ? Color.accentColor : Color.clear)
                                    .foregroundStyle(store.pricingProvider == provider ? .white : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
                    .frame(width: 200)
                    .padding(.horizontal, 12)
                }

                // Rates table
                VStack(alignment: .leading, spacing: 6) {
                    Text("Rates (per 1M tokens)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)

                    VStack(spacing: 0) {
                        // Header
                        HStack {
                            Text("Model")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Input")
                                .frame(width: 70, alignment: .trailing)
                            Text("Output")
                                .frame(width: 70, alignment: .trailing)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AnyShapeStyle(.quaternary))

                        ForEach(pricingRows(), id: \.model) { row in
                            Divider().padding(.horizontal, 12)
                            HStack {
                                Text(row.model)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(row.input)
                                    .frame(width: 70, alignment: .trailing)
                                Text(row.output)
                                    .frame(width: 70, alignment: .trailing)
                            }
                            .font(Typography.code)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                        }
                    }
                    .background(.bar)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
                    .padding(.horizontal, 12)
                }
            }
            .padding(.vertical, 8)
        }
    }

    struct PricingRow {
        let model: String
        let input: String
        let output: String
    }

    func pricingRows() -> [PricingRow] {
        let table = store.pricingTable
        let models = ["fable", "fable52", "opus4", "opus", "opus55", "opus56", "sonnet", "haiku", "haiku3"]
        let labels = ["Fable 5", "Fable 5.2", "Opus 4", "Opus", "Opus 5.5", "Opus 5.6", "Sonnet", "Haiku", "Haiku 3"]
        var rows: [PricingRow] = []
        for (model, label) in zip(models, labels) {
            if let p = table[model] {
                rows.append(PricingRow(
                    model: label,
                    input: String(format: "$%.2f", p.input),
                    output: String(format: "$%.2f", p.output)
                ))
            }
        }
        return rows
    }

    // MARK: - Attribution Section

    @ViewBuilder
    func attributionSection() -> some View {
        let attr = store.extendedConfig?.attribution
        let prUrlTemplate = store.extendedConfig?.prUrlTemplate
        let hasAnything = attr != nil || (prUrlTemplate?.isEmpty == false)

        settingsSection(id: "attribution", icon: "signature", title: "Attribution") {
            if hasAnything {
                VStack(alignment: .leading, spacing: 8) {
                    if attr?.disabled == true {
                        HStack(spacing: 6) {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 11))
                            Text("All commit and PR attribution hidden")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                    }

                    if let commit = attr?.commitTemplate {
                        attributionRow(label: "Commit Template", value: commit)
                    }

                    if let pr = attr?.prTemplate {
                        attributionRow(label: "PR Template", value: pr)
                    }

                    if let prUrl = prUrlTemplate, !prUrl.isEmpty {
                        attributionRow(label: "PR URL Template", value: prUrl)
                    }

                    if attr?.omitSessionUrl == true {
                        HStack(spacing: 6) {
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 11))
                            Text("Session URL omitted from commits and PRs")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                    }

                    if attr?.hasDeprecatedCoAuthoredBy == true {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 11))
                            Text("Deprecated: includeCoAuthoredBy is set. Use attribution.commitMessage instead.")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 8)
            } else {
                settingsEmptyHint("No attribution templates configured.")
            }
        }
    }

    @ViewBuilder
    private func attributionRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            Text(value)
                .font(Typography.code)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AnyShapeStyle(.quaternary))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(.horizontal, 12)
                .textSelection(.enabled)
        }
    }

    // MARK: - Themes Section (Claude Code 2.1.118+)

    @ViewBuilder
    func themesSection() -> some View {
        let themes = store.themes
        settingsSection(id: "themes", icon: "paintpalette", title: "Themes") {
            if themes.isEmpty {
                settingsEmptyHint("No custom themes. Create one with /theme in Claude Code, or add JSON files to ~/.claude/themes/.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(themes.enumerated()), id: \.element.id) { index, theme in
                        themeRow(theme)
                        if index < themes.count - 1 {
                            Divider().padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private func themeRow(_ theme: ThemeFile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(theme.name)
                        .font(Typography.bodyMedium)
                    if theme.isActive {
                        Text("active")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }
                if let mtime = theme.mtime {
                    Text("modified \(mtime.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Plugins Section

    @ViewBuilder
    func pluginsSection() -> some View {
        let ext = store.extendedConfig
        let plugins = ext?.plugins ?? []
        let marketplaces = ext?.marketplaces ?? []

        settingsSection(id: "plugins", icon: "puzzlepiece", title: "Plugins") {
            if !plugins.isEmpty || !marketplaces.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if !plugins.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Installed")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)

                            FlowLayout(spacing: 6) {
                                ForEach(plugins) { plugin in
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(plugin.enabled ? Color.green : Color.gray)
                                            .frame(width: 6, height: 6)
                                        Text(plugin.name)
                                            .font(Typography.code)
                                        if let mp = plugin.marketplace {
                                            Text("@\(mp)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .foregroundStyle(plugin.enabled ? .primary : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(plugin.enabled ? Color.green.opacity(0.08) : Color.gray.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }

                    if !marketplaces.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Extra Marketplaces")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)

                            VStack(spacing: 0) {
                                ForEach(Array(marketplaces.enumerated()), id: \.element.id) { index, mp in
                                    HStack {
                                        Image(systemName: marketplaceIcon(mp.sourceType))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 16)
                                        Text(mp.name)
                                            .font(Typography.bodyMedium)
                                        Spacer()
                                        Text(mp.detail)
                                            .font(Typography.code)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)

                                    if index < marketplaces.count - 1 {
                                        Divider().padding(.horizontal, 12)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.vertical, 8)
            } else {
                settingsEmptyHint("No plugins installed.")
            }
        }
    }

    func marketplaceIcon(_ sourceType: String) -> String {
        switch sourceType {
        case "github": return "chevron.left.forwardslash.chevron.right"
        case "npm": return "shippingbox"
        case "directory": return "folder"
        default: return "globe"
        }
    }

    // MARK: - Account Section

    @ViewBuilder
    func accountSection() -> some View {
        settingsSection(id: "account", icon: "person.crop.circle", title: "Account") {
            if let profile = store.extendedConfig?.profile {
                VStack(spacing: 0) {
                    let rows = accountRows(profile)
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if row.isBadge {
                            HStack {
                                Text(row.key)
                                    .font(Typography.body)
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Text(row.value)
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15))
                                    .foregroundStyle(Color.accentColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        } else {
                            SettingsKeyValueRow(key: row.key, value: row.value, mono: row.mono)
                        }
                        if index < rows.count - 1 {
                            Divider().padding(.horizontal, 12)
                        }
                    }
                }
            } else {
                settingsEmptyHint("No account data found. ~/.claude.json may not exist yet.")
            }
        }
    }

    struct AccountRow {
        let key: String
        let value: String
        var mono: Bool = false
        var isBadge: Bool = false
    }

    func accountRows(_ profile: ClaudeProfile) -> [AccountRow] {
        var rows: [AccountRow] = []
        if let email = profile.maskedEmail {
            rows.append(AccountRow(key: "Account", value: email))
        }
        if let role = profile.orgRole {
            rows.append(AccountRow(key: "Org Role", value: role))
        }
        if let n = profile.numStartups {
            rows.append(AccountRow(key: "App Launches", value: "\(n)"))
        }
        if let theme = profile.theme {
            rows.append(AccountRow(key: "Theme", value: theme))
        }
        if let channel = profile.autoUpdatesChannel {
            rows.append(AccountRow(key: "Updates Channel", value: channel, isBadge: true))
        }
        if let v = profile.lastReleaseNotesSeen {
            rows.append(AccountRow(key: "Last Release Notes", value: v, mono: true))
        }
        if let onboarded = profile.hasCompletedOnboarding {
            rows.append(AccountRow(key: "Onboarding Complete", value: onboarded ? "Yes" : "No"))
        }
        if let shift = profile.shiftEnterKeyBindingInstalled {
            rows.append(AccountRow(key: "Shift+Enter Binding", value: shift ? "Installed" : "Not installed"))
        }
        return rows
    }

    // MARK: - Cost Alerts Section

    @ViewBuilder
    func costAlertsSection() -> some View {
        settingsSection(id: "costAlerts", icon: "bell.badge", title: "Cost Alerts") {
            CostAlertsSectionContent()
        }
    }

    // MARK: - Notifications Section

    @ViewBuilder
    func notificationsSection() -> some View {
        settingsSection(id: "notifications", icon: "bell", title: "Notifications") {
            NotificationsSectionContent()
        }
    }

    // MARK: - Fleet Section

    @ViewBuilder
    func fleetSection() -> some View {
        settingsSection(id: "fleet", icon: "square.grid.2x2", title: "Fleet") {
            FleetSettingsSectionContent(selectedSection: $selectedSection)
        }
    }

    // MARK: - Canon Section

    @ViewBuilder
    func canonSection() -> some View {
        settingsSection(id: "canon", icon: "building.columns", title: "Canon") {
            CanonSettingsSectionContent()
        }
    }

    // MARK: - MCP Server Section

    @ViewBuilder
    func mcpServerSection() -> some View {
        settingsSection(id: "mcpServer", icon: "point.3.connected.trianglepath.dotted", title: "MCP Server") {
            McpServerSectionContent()
        }
    }

    // MARK: - Updates Section

    @ViewBuilder
    func updatesSection() -> some View {
        settingsSection(id: "updates", icon: "arrow.triangle.2.circlepath", title: "Updates") {
            UpdatesSectionContent()
        }
    }
}

// MARK: - Cleanup Period Row

struct CleanupPeriodRow: View {
    let currentDays: Int?
    let settingsPath: String
    let onUpdated: () -> Void

    private var displayDays: Int { currentDays ?? 30 }
    private var isDefault: Bool { currentDays == nil }

    private let presets: [(label: String, days: Int)] = [
        ("30 days", 30),
        ("90 days", 90),
        ("1 year", 365),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Transcript Retention")
                        .font(Typography.bodyMedium)
                    Text(isDefault ? "Default: 30 days" : "\(displayDays) days")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 0) {
                    ForEach(presets, id: \.days) { preset in
                        Button {
                            updateCleanupPeriod(days: preset.days)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(displayDays == preset.days ? Color.accentColor.opacity(0.15) : .clear)
                                .foregroundStyle(displayDays == preset.days ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)

                        if preset.days != presets.last?.days {
                            Divider().frame(height: 16)
                        }
                    }
                }
                .background(.bar)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
            }

            if isDefault {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    Text("Set to 1 year to keep session history longer. Claude Code defaults to 30 days.")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.orange)
            }
        }
        .padding(12)
    }

    private func updateCleanupPeriod(days: Int) {
        let url = URL(fileURLWithPath: settingsPath)
        var json: [String: Any] = [:]

        if let data = try? Data(contentsOf: url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json = existing
        }

        json["cleanupPeriodDays"] = days

        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
            onUpdated()
        }
    }
}

// MARK: - Updates Section Content

struct UpdatesSectionContent: View {
    @Environment(UpdateService.self) private var updateService

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Current version
            HStack(spacing: 8) {
                Text("Current version")
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(updateService.currentVersion)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
            }
            .padding(.horizontal, 12)

            Divider()

            // Auto-check toggle
            HStack {
                @Bindable var service = updateService
                Toggle("Check for updates automatically", isOn: $service.autoCheckEnabled)
                    .font(Typography.body)
                    .toggleStyle(.checkbox)
                    .disabled(updateService.isAutoCheckManaged)
            }
            .padding(.horizontal, 12)

            if updateService.isAutoCheckManaged {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                    Text("Managed by your organization")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
            }

            Divider()

            // Check now / update available
            VStack(alignment: .leading, spacing: 8) {
                if let update = updateService.updateAvailable {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(.orange)
                            .frame(width: 8, height: 8)
                        Text("Version \(update.version) available")
                            .font(Typography.bodyMedium)

                        Spacer()

                        if updateService.isDownloading {
                            ProgressView(value: updateService.downloadProgress)
                                .frame(width: 80)
                            Text("\(Int(updateService.downloadProgress * 100))%")
                                .font(Typography.codeSmall)
                                .foregroundStyle(.secondary)
                            Button("Cancel") {
                                updateService.cancelDownload()
                            }
                            .font(.system(size: 12))
                        } else {
                            Button("Download and Install") {
                                updateService.downloadAndInstall()
                            }
                            .font(Typography.body)
                        }
                    }

                    if let notes = update.releaseNotes, !notes.isEmpty {
                        ScrollView {
                            MarkdownNotesView(markdown: notes)
                                .padding(10)
                        }
                        .frame(maxHeight: 160)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(AnyShapeStyle(.quaternary))
                        )
                    }
                } else {
                    HStack {
                        Text(updateService.isChecking ? "" : "You're up to date")
                            .font(Typography.body)
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button("What's New") {
                            updateService.whatsNewInfo = .init(
                                version: updateService.currentVersion,
                                releaseNotes: nil
                            )
                            updateService.onOpenWhatsNew?()
                        }
                        .font(Typography.body)

                        Button {
                            Task {
                                updateService.clearSkippedVersion()
                                await updateService.checkForUpdates()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if updateService.isChecking {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text("Check Now")
                            }
                        }
                        .font(Typography.body)
                        .disabled(updateService.isChecking)
                    }
                }
            }
            .padding(.horizontal, 12)

            // Error display
            if let error = updateService.error {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 12))
                    Text(error)
                        .font(.system(size: 12))
                    Spacer()
                    Button("Retry") {
                        Task { await updateService.checkForUpdates() }
                    }
                    .font(.system(size: 12))
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Cost Alerts Section Content

struct CostAlertsSectionContent: View {
    @Environment(CostAlertService.self) private var costAlertService

    var body: some View {
        @Bindable var service = costAlertService
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Enable cost alerts", isOn: $service.config.masterEnabled)
                    .toggleStyle(.checkbox)
                    .font(Typography.body)

                Text("Get notified when estimated spend crosses a threshold, then again at each doubling. Figures are estimates based on your pricing settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)

            if costAlertService.config.masterEnabled {
                Divider().padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 10) {
                    CostAlertRuleRow(
                        title: "Single session",
                        subtitle: "Any one session passes the threshold.",
                        rule: $service.config.session
                    )
                    CostAlertRuleRow(
                        title: "Rolling window",
                        subtitle: "Spend across all sessions within the window. Catches runaway agents.",
                        rule: $service.config.rolling,
                        windowMinutes: $service.config.rollingWindowMinutes
                    )
                    CostAlertRuleRow(
                        title: "Daily total",
                        subtitle: "Today's combined spend.",
                        rule: $service.config.daily
                    )
                    CostAlertRuleRow(
                        title: "Monthly total",
                        subtitle: "This calendar month's combined spend.",
                        rule: $service.config.monthly
                    )
                }
                .padding(.horizontal, 12)

                if costAlertService.notificationsUnavailable {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                        Text("Notifications are available in the installed app. The menu bar badge still works.")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                } else if costAlertService.notificationsDenied {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                        Text("Notifications are off for Claudoscope in System Settings. The menu bar badge still works.")
                            .font(.system(size: 11))
                        Button("Open Notification Settings") {
                            costAlertService.openSystemNotificationSettings()
                        }
                        .font(.system(size: 11))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                }
            }
        }
        .padding(.vertical, 8)
        .onAppear { costAlertService.refreshAuthorizationStatus() }
    }
}

private struct CostAlertRuleRow: View {
    let title: String
    let subtitle: String
    @Binding var rule: CostAlertRule
    var windowMinutes: Binding<Int>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Toggle(title, isOn: $rule.enabled)
                    .toggleStyle(.checkbox)
                    .font(Typography.body)

                Spacer()

                if let windowMinutes {
                    Picker("", selection: windowMinutes) {
                        ForEach(CostAlertConfig.rollingWindowOptions, id: \.minutes) { option in
                            Text(option.label).tag(option.minutes)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!rule.enabled)
                }

                TextField("", value: $rule.threshold, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .disabled(!rule.enabled)

                Picker("", selection: $rule.unit) {
                    Text("est. $").tag(CostAlertUnit.dollars)
                    Text("tokens").tag(CostAlertUnit.tokens)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(!rule.enabled)
            }

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Notifications Section Content

struct NotificationsSectionContent: View {
    @Environment(SessionNotificationService.self) private var service
    @Environment(SessionStore.self) private var store
    @State private var showReplaceConfirm = false
    @State private var busy = false

    var body: some View {
        @Bindable var service = service
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Enable session notifications", isOn: Binding(
                    get: { service.config.masterEnabled },
                    set: { toggle(to: $0) }
                ))
                .toggleStyle(.checkbox)
                .font(Typography.body)
                .disabled(busy)

                Text("Get macOS notifications when Claude needs you or finishes a turn. Choose which events below. Installs Claude Code notification hooks.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)

            if service.config.masterEnabled {
                Divider().padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notify me about")
                            .font(Typography.bodyMedium)
                        Toggle("Claude needs you (permission, plan, or MCP prompt)", isOn: $service.config.notifyOnBlocks)
                            .toggleStyle(.checkbox)
                            .font(Typography.body)
                        Toggle("Your turn (Claude finished a turn)", isOn: $service.config.notifyOnYourTurn)
                            .toggleStyle(.checkbox)
                            .font(Typography.body)
                    }

                    Divider()

                    Toggle("Play a sound", isOn: $service.config.soundEnabled)
                        .toggleStyle(.checkbox)
                        .font(Typography.body)

                    Toggle("Quiet hours", isOn: $service.config.quietHoursEnabled)
                        .toggleStyle(.checkbox)
                        .font(Typography.body)

                    if service.config.quietHoursEnabled {
                        HStack(spacing: 8) {
                            Text("From").font(.system(size: 12)).foregroundStyle(.secondary)
                            DatePicker(
                                "",
                                selection: timeBinding($service.config.quietHoursStartMinutes),
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .fixedSize()
                            Text("to").font(.system(size: 12)).foregroundStyle(.secondary)
                            DatePicker(
                                "",
                                selection: timeBinding($service.config.quietHoursEndMinutes),
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .fixedSize()
                        }
                        .padding(.leading, 20)
                    }

                    if !store.projects.isEmpty {
                        Divider()
                        Text("Notify for these projects")
                            .font(Typography.bodyMedium)
                        Text("Uncheck a project to mute its notifications.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(store.projects, id: \.id) { project in
                                    Toggle(project.name, isOn: muteBinding(for: project.id))
                                        .toggleStyle(.checkbox)
                                        .font(Typography.body)
                                }
                            }
                        }
                        .frame(maxHeight: 180)
                    }
                }
                .padding(.horizontal, 12)

                if service.notificationsUnavailable {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle").font(.system(size: 11))
                        Text("Notifications are available in the installed app.")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                } else if service.notificationsDenied {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                        Text("Notifications are off for Claudoscope in System Settings.")
                            .font(.system(size: 11))
                        Button("Open Notification Settings") {
                            service.openSystemNotificationSettings()
                        }
                        .font(.system(size: 11))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                }
            }
        }
        .padding(.vertical, 8)
        .onAppear { service.refreshAuthorizationStatus() }
        .confirmationDialog(
            "Replace your existing notification hook?",
            isPresented: $showReplaceConfirm,
            titleVisibility: .visible
        ) {
            Button("Replace session-notify.sh") { Task { await doEnable() } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You already have a session-notify.sh hook that shows its own banners. Claudoscope will disable it to avoid duplicates. It is restored if you turn this off.")
        }
    }

    private func toggle(to newValue: Bool) {
        guard !busy else { return }
        if newValue {
            Task {
                if await service.hasConflictingHook() {
                    showReplaceConfirm = true
                } else {
                    await doEnable()
                }
            }
        } else {
            Task {
                busy = true
                await service.disable()
                busy = false
            }
        }
    }

    private func doEnable() async {
        busy = true
        await service.enable()
        busy = false
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding<Date>(
            get: {
                let cal = Calendar.current
                let start = cal.startOfDay(for: Date())
                return cal.date(byAdding: .minute, value: minutes.wrappedValue, to: start) ?? start
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                minutes.wrappedValue = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            }
        )
    }

    private func muteBinding(for projectId: String) -> Binding<Bool> {
        Binding<Bool>(
            get: { !service.config.mutedProjectIds.contains(projectId) },
            set: { isOn in
                if isOn {
                    service.config.mutedProjectIds.remove(projectId)
                } else {
                    service.config.mutedProjectIds.insert(projectId)
                }
            }
        )
    }
}

// MARK: - Launch at Login Row

struct FleetSettingsSectionContent: View {
    @Environment(GlobalHotKeyService.self) private var hotKeyService
    @Environment(SessionNotificationService.self) private var notificationService
    @Binding var selectedSection: String?

    var body: some View {
        @Bindable var hotKeys = hotKeyService
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Jump to the oldest waiting agent with \(GlobalHotKeyService.chordLabel)", isOn: $hotKeys.isEnabled)
                .toggleStyle(.checkbox)
                .font(Typography.body)

            Text("A system-wide shortcut. Brings forward the terminal tab of the agent that has waited longest for you; opens the Fleet view when nothing is waiting.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = hotKeyService.registrationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 11))
                }
                .foregroundStyle(.orange)
            }

            Divider().padding(.vertical, 4)

            Text("Permission waits")
                .font(Typography.detailTitle)
            Text(notificationService.config.masterEnabled
                 ? "Notification hooks are installed. Agents blocked on a permission, plan or MCP prompt show up in the attention queue with the reason."
                 : "Claudoscope learns that an agent is blocked on a permission from Claude Code's notification hooks. Enable Notifications to install them; without them the board still shows Claude Code's own waiting status, but not the reason.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !notificationService.config.masterEnabled {
                Button("Open Notifications") {
                    selectedSection = "notifications"
                }
                .font(.system(size: 11))
            }
        }
        .padding(12)
    }
}

struct LaunchAtLoginRow: View {
    @Environment(LoginItemService.self) private var loginItemService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Open Claudoscope at login", isOn: Binding(
                get: { loginItemService.isEnabled },
                set: { loginItemService.setEnabled($0) }
            ))
            .toggleStyle(.checkbox)
            .font(Typography.body)
            .disabled(loginItemService.isUnavailable)

            Text("Start Claudoscope automatically when you log in to your Mac.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            if loginItemService.requiresApproval {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                    Text("Disabled for Claudoscope in System Settings.")
                        .font(.system(size: 11))
                    Button("Open Login Items") {
                        loginItemService.openSystemLoginItems()
                    }
                    .font(.system(size: 11))
                }
                .foregroundStyle(.orange)
            }

            if loginItemService.isUnavailable {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    Text("Available in the installed app.")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .onAppear { loginItemService.refresh() }
    }
}
