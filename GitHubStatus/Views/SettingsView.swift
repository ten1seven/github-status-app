import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updater.self) private var updater
    @Environment(\.openURL) private var openURL
    @State private var tokenField = ""
    @State private var repoField = ""
    @State private var savedNote: String?

    /// Classic token pre-filled with the scopes the app reads with. `user` is only for the usage gauge.
    static let newTokenURL = URL(string: "https://github.com/settings/tokens/new?scopes=repo,read:org,user&description=GitHub%20Status")!

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Token") {
                SecureField("Personal access token", text: $tokenField,
                            prompt: Text(model.hasToken ? "Saved in Keychain. Paste to replace" : "ghp_… or github_pat_…"))
                    .onSubmit(saveToken)
                HStack {
                    Button("Save Token", action: saveToken)
                        .disabled(tokenField.trimmingCharacters(in: .whitespaces).isEmpty)
                    if model.hasToken {
                        Button("Remove", role: .destructive) { tokenField = ""; model.removeToken() }
                    }
                    Button("Create Token…") { openURL(Self.newTokenURL) }
                    Spacer()
                    if let note = savedNote {
                        Label(note, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.caption).lineLimit(1)
                    } else if let user = model.user {
                        Text("Signed in as @\(user.login)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("A classic token with repo and read:org covers runs and pull requests across your orgs; add the user scope for the usage gauge. Fine-grained tokens work too (Actions, Pull requests and Metadata read, plus the Plan account permission for the gauge) but only see one owner's repositories. The app only reads.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section("Watched repositories") {
                ForEach(model.watchedRepos, id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button("Remove", role: .destructive) { model.unwatch(name) }
                            .buttonStyle(.borderless)
                    }
                }
                .onMove { model.moveWatched(fromOffsets: $0, toOffset: $1) }
                HStack {
                    TextField("owner/repo or URL", text: $repoField)
                        .onSubmit(saveRepo)
                    Menu("Recent") {
                        ForEach(model.repos.filter { $0.archived != true && !model.isWatching($0.fullName) }.prefix(30)) { repo in
                            Button(repo.fullName) { model.watch(repo.fullName) }
                        }
                    }
                    .fixedSize()
                    .disabled(model.repos.isEmpty)
                    Button("Watch", action: saveRepo).disabled(AppModel.normalizedRepoName(repoField) == nil)
                }
                .disabled(!model.hasToken || model.watchedRepos.count >= AppModel.maxWatchedRepos)
                Text("The Actions tab shows each repo's default-branch health; click one for its workflows and recent runs on any branch. Up to \(AppModel.maxWatchedRepos) repositories, each checked on every refresh. Drag to reorder.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section("Menu bar gauge") {
                Picker("Track", selection: $model.gaugeKind) {
                    ForEach(GaugeKind.allCases) { Text($0.title).tag($0) }
                }
                switch model.gaugeKind {
                case .actions:
                    TextField("Included compute", value: $model.actionsIncluded, format: .currency(code: "USD"))
                    Text("Gross Actions compute this month against your included amount. Leave at $0 to follow your plan: $12 on Free, $18 on Pro.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .copilot:
                    TextField("Monthly allowance", value: $model.copilotAllowance, format: .number)
                    Text("Premium requests this month against your plan's allowance: 300 on Copilot Pro, 1,500 on Pro+.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .none:
                    EmptyView()
                }
                if let error = model.billingError, model.gaugeKind != .none {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Show percentage next to the gauge", isOn: $model.showPercentInMenuBar)
                    .disabled(model.gaugeKind == .none)
                Toggle("Show review request count", isOn: $model.showReviewCountInMenuBar)
            }

            Section("Behavior") {
                Picker("Refresh every", selection: $model.refreshInterval) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                }
                .onChange(of: model.refreshInterval) { _, _ in model.startPolling() }
                Text("Every 15 seconds while a run on the watched repository is queued or running.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Notify about runs on watched repos", selection: $model.runNotifications) {
                    ForEach(RunNotifyMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Notify on new review requests", isOn: $model.notifyOnReviewRequests)
                Toggle("Notify on new GitHub incidents", isOn: $model.notifyOnIncidents)
                HStack {
                    Button("Send Test Notification") { model.sendTestNotification() }
                    if model.notificationsDenied {
                        Button("Open Notification Settings…") {
                            openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
                if model.notificationsDenied {
                    Text("Notifications are turned off for GitHub Status in System Settings.")
                        .font(.caption).foregroundStyle(.red)
                }
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                if let error = model.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Updates") {
                if updater.isAvailable {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.automaticallyChecks },
                        set: { updater.automaticallyChecks = $0 }))
                }
                HStack {
                    Text("Version \(Updater.currentVersion)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
                if !updater.isAvailable {
                    Text("Updates are off in development builds.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        // Fit the content, but never taller than the screen above the Dock; the Form scrolls the rest.
        .frame(maxHeight: Self.maxWindowHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The visible screen height (excludes the menu bar and Dock), less room for the window's title bar.
    private static var maxWindowHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        return max(300, visible - 40)
    }

    private func saveToken() {
        let token = tokenField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        model.saveToken(token)
        tokenField = ""
        flash("Token saved to Keychain")
    }

    private func saveRepo() {
        guard AppModel.normalizedRepoName(repoField) != nil else { return }
        model.watch(repoField)
        repoField = ""
    }

    private func flash(_ note: String) {
        savedNote = note
        Task {
            try? await Task.sleep(for: .seconds(3))
            savedNote = nil
        }
    }
}
