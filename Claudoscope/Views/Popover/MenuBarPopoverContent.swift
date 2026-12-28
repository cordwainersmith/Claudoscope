import SwiftUI

/// The popover content that can open the full window via NSWindow
struct MenuBarPopoverContent: View {
    @Environment(SessionStore.self) private var store
    @Environment(UpdateService.self) private var updateService
    @Environment(CostAlertService.self) private var costAlertService
    @Environment(\.openWindow) private var openWindow
    @State private var showUpToDate = false
    @AppStorage("hasSeenRepositionTip") private var hasSeenTip = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("CLAUDOSCOPE")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.5)
                Spacer()
                if let url = Bundle.main.url(forResource: "logo-c-t", withExtension: "png"),
                   let image = NSImage(contentsOf: url) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            if let latest = costAlertService.recentAlerts.first {
                CostAlertStrip(
                    latest: latest,
                    extraCount: costAlertService.recentAlerts.count - 1,
                    onDismiss: { costAlertService.dismissAlerts() }
                )
                Divider()
            }

            if store.isLoading {
                // Loading state with animated logo
                LoadingLogoView()

                Divider()
            } else {
                // Today's stats. sessionCount excludes subagents to match the
                // dashboard's session counter; token/cost include them. Cowork
                // sessions count under Sessions/Tokens/Cost, but Projects stays
                // CLI-only: a Cowork projectId is an opaque workspace UUID, not
                // a project directory.
                StatsStrip(
                    sessionCount: store.todaySessions.filter { !$0.isSubagent }.count,
                    tokenCount: store.todayTokens,
                    cost: store.todayCost,
                    projectCount: Set(store.todaySessions.filter { !$0.isCowork }.map(\.projectId)).count
                )

                // Sparkline
                SparklineChart(dailyUsage: store.analyticsData.dailyUsage)
                    .padding(.bottom, 12)

                Divider()

                // Active sessions with their Fleet state (if any)
                if !activeAgents.isEmpty {
                    ActiveSessionsCard(
                        agents: activeAgents,
                        escalated: store.fleetAttentionEscalated,
                        onFocus: { agent in TerminalFocuser.focus(matchingTitle: agent.focusNeedle) },
                        onOpen: { agent in
                            // Cowork ids are not in the sessions rail.
                            if agent.summary.isCowork {
                                store.requestedRail = .fleet
                            } else {
                                store.requestedSelection = RequestedSelection(
                                    projectId: agent.summary.projectId, sessionId: agent.summary.id)
                            }
                            MainWindowController.shared.open(store: store, updateService: updateService)
                        }
                    ) {
                        store.requestedRail = .fleet
                        MainWindowController.shared.open(store: store, updateService: updateService)
                    }
                    .padding(.vertical, 8)
                    Divider()
                }

                // Recent sessions
                if !store.recentSessions.isEmpty {
                    RecentSessionsList(sessions: store.recentSessions) { _ in
                        MainWindowController.shared.open(store: store, updateService: updateService)
                    }
                    .padding(.vertical, 8)
                    Divider()
                }
            }

            // Reposition tip (shown once)
            if !hasSeenTip {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "hand.draw")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("Hold **Cmd** and drag the menu bar icon to reposition it.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        hasSeenTip = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(Typography.micro)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Divider()
            }

            // Actions
            VStack(spacing: 0) {
                PopoverMenuButton(label: "Dashboard", systemImage: "macwindow", shortcut: "\u{2318}O") {
                    MainWindowController.shared.open(store: store, updateService: updateService)
                }

                Divider()

                UpdateMenuButton(showUpToDate: $showUpToDate)

                Divider()

                PopoverMenuButton(label: "Settings", systemImage: "gear") {
                    store.requestedRail = .settings
                    MainWindowController.shared.open(store: store, updateService: updateService)
                }

                PopoverMenuButton(label: "About Claudoscope", systemImage: "info.circle") {
                    openWindow(id: "about")
                }

                PopoverMenuButton(label: "Quit Claudoscope", systemImage: "power", shortcut: "\u{2318}Q") {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .frame(width: 280)
        .trackWindowVisibility()
        .onAppear { costAlertService.acknowledgeSeen() }
    }

    /// Live processes plus agents the last fleet rebuild derived as working,
    /// sorted attention-first. The 15s liveness sweep re-derives this, so a
    /// non-live agent leaves once it ages past the active threshold. Not the
    /// same as `store.activeSessions`, which re-reads `Date()` on every access.
    private var activeAgents: [FleetAgent] {
        store.fleetAgents.filter { $0.isLive || $0.state == .working }
    }
}

// MARK: - Cost Alert Strip

private struct CostAlertStrip: View {
    let latest: CostAlertEvent
    let extraCount: Int
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(latest.headline)
                    .font(.system(size: 11, weight: .semibold))
                Text(latest.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if extraCount > 0 {
                    Text("+\(extraCount) more alert\(extraCount == 1 ? "" : "s")")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(Typography.micro)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Popover Menu Button

// MARK: - Loading Logo

struct LoadingLogoView: View {
    @Environment(\.windowIsVisible) private var isAnimating

    var body: some View {
        VStack(spacing: 14) {
            if let url = Bundle.main.url(forResource: "logo-c-t", withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
                    .scaleEffect(isAnimating ? 1.06 : 0.94)
                    .opacity(isAnimating ? 1.0 : 0.6)
                    .animation(
                        isAnimating ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default,
                        value: isAnimating
                    )
            }

            Text("Loading sessions...")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .opacity(isAnimating ? 1.0 : 0.5)
                .animation(
                    isAnimating ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default,
                    value: isAnimating
                )
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

struct PopoverMenuButton: View {
    let label: String
    var systemImage: String? = nil
    var shortcut: String? = nil
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(Typography.body)
                        .frame(width: 16)
                }
                Text(label)
                    .font(Typography.body)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct UpdateMenuButton: View {
    @Environment(UpdateService.self) private var updateService
    @Environment(\.openWindow) private var openWindow
    @Binding var showUpToDate: Bool
    @State private var isHovered = false
    @State private var checkTask: Task<Void, Never>?
    @State private var showCheckFailed = false

    var body: some View {
        Button {
            checkTask?.cancel()
            checkTask = Task {
                showUpToDate = false
                showCheckFailed = false
                updateService.clearSkippedVersion()
                await updateService.checkForUpdates()
                if Task.isCancelled { return }
                if updateService.updateAvailable != nil, updateService.error == nil {
                    openWindow(id: "update-available")
                } else if updateService.updateAvailable == nil, updateService.error == nil {
                    showUpToDate = true
                    do {
                        try await Task.sleep(nanoseconds: 3_000_000_000)
                        showUpToDate = false
                    } catch {
                        showUpToDate = false
                    }
                } else {
                    showCheckFailed = true
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if !Task.isCancelled { showCheckFailed = false }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(Typography.body)
                    .frame(width: 16)
                Text(showUpToDate ? "You're up to date!" : showCheckFailed ? "Couldn't check, try again later" : "Check for Updates...")
                    .font(Typography.body)
                    .foregroundStyle(showUpToDate ? .green : showCheckFailed ? .orange : .primary)
                Spacer()
                if updateService.isChecking {
                    ProgressView()
                        .controlSize(.small)
                } else if showUpToDate {
                    Image(systemName: "checkmark.circle.fill")
                        .font(Typography.body)
                        .foregroundStyle(.green)
                } else if updateService.updateAvailable != nil {
                    Text("New")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.orange))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onAppear {
            showUpToDate = false
            showCheckFailed = false
        }
        .onDisappear {
            checkTask?.cancel()
            checkTask = nil
        }
    }
}
