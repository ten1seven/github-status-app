import SwiftUI

struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updater.self) private var updater
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL
    @State private var contentHeight: CGFloat = 0

    static let width: CGFloat = 400
    /// Height cap for the tab's list. Snapshots raise it to render everything.
    static var maxContentHeight: CGFloat = 430

    private var accent: Color {
        switch model.platformStatus?.health {
        case .major?: return .red
        case .degraded?: return .orange
        case .monitoring?: return CardTheme.warning
        default: break
        }
        return GaugeStyle.brand
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CardHairline()
            if model.hasToken {
                VStack(alignment: .leading, spacing: 12) {
                    IncidentBanner()
                    NeedsYouStrip()
                    MenuTabBar()
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)
                CardHairline()
                // A ScrollView in a MenuBarExtra window gets no height proposal, so measure and cap it.
                ScrollView {
                    Group {
                        switch model.selectedTab {
                        case .reviews: PullRequestList(kind: .reviews)
                        case .mine: PullRequestList(kind: .mine)
                        case .actions: WatchlistView()
                        }
                    }
                    .padding(14)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: min(max(contentHeight, 1), Self.maxContentHeight))
                if model.gaugeKind != .none {
                    CardHairline()
                    GaugeRow()
                }
            } else {
                onboarding
            }
            if let version = updater.availableVersion {
                CardHairline()
                updateBanner(version)
            }
            CardHairline()
            footer
        }
        .frame(width: Self.width)
        .background(CardBackground(accent: accent, glowRadius: 420, glowOpacity: 0.2))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(CardTheme.primary)
        .tint(.white)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: nil, alert: false))
                .renderingMode(.template)
                .foregroundStyle(GaugeStyle.brand)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.user?.displayName ?? "GitHub Status")
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    if let login = model.user?.login, login != model.user?.displayName {
                        Text("@\(login)")
                            .font(.system(size: 12))
                            .foregroundStyle(CardTheme.tertiary)
                            .lineLimit(1)
                    }
                }
                Button { openURL(URL(string: "https://www.githubstatus.com")!) } label: {
                    HStack(spacing: 6) {
                        StatusDot(state: model.platformStatus?.dotState, size: 7)
                        Text(model.platformStatus?.headline ?? "Checking GitHub status…")
                            .font(.system(size: 12))
                            .foregroundStyle(CardTheme.secondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .help("Open githubstatus.com")
            }
            Spacer()
            if let error = model.lastError, !model.isRefreshing {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
                    .help("Last refresh failed: \(error)")
            }
            if model.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CardTheme.secondary)
                }
                .buttonStyle(.borderless)
                .help(model.lastRefresh.map { "Updated \(Formatting.relativeString($0))" } ?? "Refresh")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 14) {
            IncidentBanner()
            VStack(alignment: .leading, spacing: 8) {
                Text("Connect GitHub")
                    .font(.system(size: 15, weight: .semibold))
                Text("Create a personal access token and paste it in Settings to see pull requests waiting on you, your own PRs, and workflow runs.")
                    .font(.system(size: 12))
                    .foregroundStyle(CardTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Settings…") { showSettings() }
                    Button("Create Token") { openURL(SettingsView.newTokenURL) }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardPanel(cornerRadius: 16, padding: 16)
        }
        .padding(16)
    }

    private func updateBanner(_ version: String) -> some View {
        Button { updater.checkForUpdates() } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(GaugeStyle.brand)
                Text("Version \(version) is available")
                Spacer()
                Text("Update…").foregroundStyle(CardTheme.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { showSettings() } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
            }
            .keyboardShortcut(",")
            .help("Settings")
            .accessibilityLabel("Settings")
            Button("GitHub") { openURL(URL(string: "https://github.com")!) }
            Button("Inbox") { openURL(URL(string: "https://github.com/notifications")!) }
                .help("GitHub notifications")
            Spacer()
            Text(footerStatus)
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(CardTheme.tertiary)
                .help(model.rateLimit.map { "GraphQL API: \($0.remaining) of \($0.limit) points left this hour" } ?? "")
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(CardTheme.secondary)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var footerStatus: String {
        var parts: [String] = []
        if let limit = model.rateLimit { parts.append("API \(Formatting.count(Double(limit.remaining)))/\(Formatting.count(Double(limit.limit)))") }
        if let last = model.lastRefresh { parts.append(Formatting.relativeString(last)) }
        return parts.joined(separator: " · ")
    }

    private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }
}
