import Foundation
import SwiftUI
import ServiceManagement

enum RunNotifyMode: String, CaseIterable, Identifiable {
    case off, failures, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Never"
        case .failures: return "When a run fails"
        case .all: return "When any run finishes"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    // MARK: Settings

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let usesKeychain: Bool

    var hasToken = false
    /// "owner/repo" names whose default-branch Actions health is shown, in the order added.
    private(set) var watchedRepos: [String] {
        didSet { defaults.set(watchedRepos, forKey: "watchedRepos") }
    }
    var selectedTab: MenuTab {
        didSet { defaults.set(selectedTab.rawValue, forKey: "selectedTab") }
    }
    /// The watchlist row opened to show its workflows and recent runs on any branch.
    var expandedRepo: String? {
        didSet { if expandedRepo != oldValue, expandedRepo != nil { Task { await refreshExpandedRepo() } } }
    }
    var gaugeKind: GaugeKind {
        didSet {
            defaults.set(gaugeKind.rawValue, forKey: "gaugeKind")
            if gaugeKind != oldValue { billingCheckedAt = nil }
        }
    }
    /// Included Actions compute in USD; 0 follows the plan ($12 Free, $18 Pro).
    var actionsIncluded: Double {
        didSet { defaults.set(actionsIncluded, forKey: "actionsIncluded") }
    }
    var copilotAllowance: Double {
        didSet { defaults.set(copilotAllowance, forKey: "copilotAllowance") }
    }
    var showPercentInMenuBar: Bool {
        didSet { defaults.set(showPercentInMenuBar, forKey: "showPercentInMenuBar") }
    }
    var showReviewCountInMenuBar: Bool {
        didSet { defaults.set(showReviewCountInMenuBar, forKey: "showReviewCountInMenuBar") }
    }
    var refreshInterval: Int {
        didSet { defaults.set(refreshInterval, forKey: "refreshInterval") }
    }
    var runNotifications: RunNotifyMode {
        didSet {
            defaults.set(runNotifications.rawValue, forKey: "runNotifications")
            if runNotifications != .off { Task { await setUpNotifications() } }
        }
    }
    var notifyOnReviewRequests: Bool {
        didSet {
            defaults.set(notifyOnReviewRequests, forKey: "notifyOnReviewRequests")
            if notifyOnReviewRequests { Task { await setUpNotifications() } }
        }
    }
    var notifyOnIncidents: Bool {
        didSet {
            defaults.set(notifyOnIncidents, forKey: "notifyOnIncidents")
            if notifyOnIncidents { Task { await setUpNotifications() } }
        }
    }
    var launchAtLogin: Bool {
        didSet { applyLaunchAtLogin() }
    }
    var launchAtLoginError: String?
    var notificationsDenied = false

    static let defaultCopilotAllowance = 300.0
    /// Each watched repo costs a request per refresh, so keep the list short.
    static let maxWatchedRepos = 12

    // MARK: Live data

    var user: GitHubUser?
    var repos: [Repo] = []
    var repoStatuses: [String: RepoStatus] = [:]
    var reviewRequests: [PullRequest] = []
    var reviewRequestCount = 0
    var myPullRequests: [PullRequest] = []
    var myPullRequestCount = 0
    var pullRequestError: String?
    var rateLimit: RateLimit?
    var billing: BillingSnapshot?
    var billingError: String?
    var platformStatus: StatusPageSummary?

    var isRefreshing = false
    var lastRefresh: Date?
    var lastError: String?

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var reposCheckedAt: Date?
    @ObservationIgnored private var billingCheckedAt: Date?
    /// Seen state per run id, so a run finishing can be noticed. Runs first seen are never announced.
    @ObservationIgnored private var knownRuns: [Int: RunState] = [:]
    @ObservationIgnored private var knownReviewIds: Set<String>?
    @ObservationIgnored private var knownIncidentIds: Set<String>?

    /// Billing updates a few times a day at most, so it's fetched far less often than everything else.
    static let billingInterval: TimeInterval = 15 * 60
    static let reposInterval: TimeInterval = 10 * 60
    /// Poll interval while a run on a watched repo is queued or running.
    static let activeRunInterval = 15

    /// Debug modes can supply a token without touching the Keychain.
    @ObservationIgnored var tokenOverride: String? {
        didSet { hasToken = tokenOverride != nil || hasToken }
    }

    init(startPolling: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesKeychain = startPolling
        defaults.register(defaults: [
            "gaugeKind": GaugeKind.actions.rawValue,
            "copilotAllowance": Self.defaultCopilotAllowance,
            "showPercentInMenuBar": true,
            "showReviewCountInMenuBar": true,
            "refreshInterval": 60,
            "runNotifications": RunNotifyMode.failures.rawValue,
            "notifyOnReviewRequests": true,
            "notifyOnIncidents": false,
        ])
        // Earlier builds watched a single repo.
        if let list = defaults.stringArray(forKey: "watchedRepos") {
            watchedRepos = list
        } else if let single = defaults.string(forKey: "watchedRepo"), !single.isEmpty {
            watchedRepos = [single]
        } else {
            watchedRepos = []
        }
        selectedTab = MenuTab(rawValue: defaults.string(forKey: "selectedTab") ?? "") ?? .reviews
        gaugeKind = GaugeKind(rawValue: defaults.string(forKey: "gaugeKind") ?? "") ?? .actions
        actionsIncluded = defaults.double(forKey: "actionsIncluded")
        copilotAllowance = defaults.double(forKey: "copilotAllowance")
        showPercentInMenuBar = defaults.bool(forKey: "showPercentInMenuBar")
        showReviewCountInMenuBar = defaults.bool(forKey: "showReviewCountInMenuBar")
        refreshInterval = defaults.integer(forKey: "refreshInterval")
        runNotifications = RunNotifyMode(rawValue: defaults.string(forKey: "runNotifications") ?? "") ?? .failures
        notifyOnReviewRequests = defaults.bool(forKey: "notifyOnReviewRequests")
        notifyOnIncidents = defaults.bool(forKey: "notifyOnIncidents")
        launchAtLogin = SMAppService.mainApp.status == .enabled
        guard startPolling else { return }
        hasToken = Keychain.read() != nil
        if runNotifications != .off || notifyOnReviewRequests || notifyOnIncidents {
            Task { await setUpNotifications() }
        }
        self.startPolling()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchbarBridge.remove() }
        }
    }

    // MARK: Token

    private var token: String? { tokenOverride ?? (usesKeychain ? Keychain.read() : nil) }

    func saveToken(_ value: String) {
        Keychain.save(value)
        hasToken = Keychain.read() != nil
        clearAccountData()
        Task { await refresh() }
    }

    func removeToken() {
        Keychain.delete()
        hasToken = false
        clearAccountData()
    }

    private func clearAccountData() {
        user = nil
        repos = []
        reposCheckedAt = nil
        repoStatuses = [:]
        billing = nil
        billingError = nil
        billingCheckedAt = nil
        reviewRequests = []
        myPullRequests = []
        reviewRequestCount = 0
        myPullRequestCount = 0
        pullRequestError = nil
        rateLimit = nil
        knownReviewIds = nil
        knownRuns = [:]
        lastError = nil
    }

    // MARK: Watchlist

    /// Accepts "owner/repo" or a github.com URL.
    static func normalizedRepoName(_ input: String) -> String? {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: name), url.host?.contains("github.com") == true {
            name = url.pathComponents.dropFirst().prefix(2).joined(separator: "/")
        }
        let parts = name.split(separator: "/")
        guard parts.count == 2, !parts.contains(where: \.isEmpty) else { return nil }
        return name
    }

    func isWatching(_ name: String) -> Bool { watchedRepos.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }

    func watch(_ input: String) {
        guard let name = Self.normalizedRepoName(input), !isWatching(name), watchedRepos.count < Self.maxWatchedRepos else { return }
        watchedRepos.append(name)
        Task { await refresh() }
    }

    func unwatch(_ name: String) {
        watchedRepos.removeAll { $0 == name }
        repoStatuses[name] = nil
        if expandedRepo == name { expandedRepo = nil }
    }

    /// Sets the watchlist without refreshing; for debug snapshots.
    func replaceWatchlist(_ names: [String]) { watchedRepos = names }

    func moveWatched(fromOffsets: IndexSet, toOffset: Int) {
        watchedRepos.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    // MARK: Derived

    var month: (start: Date, end: Date) { Formatting.billingMonth() }

    var monthElapsedFraction: Double {
        let month = self.month
        return Date().timeIntervalSince(month.start) / month.end.timeIntervalSince(month.start)
    }

    /// Included Actions compute: the setting, or the plan's default.
    var effectiveActionsIncluded: Double {
        if actionsIncluded > 0 { return actionsIncluded }
        return user?.plan?.name?.lowercased() == "pro" ? 18 : 12
    }

    var primaryMetric: GaugeMetric? {
        guard hasToken, let billing else { return nil }
        let elapsed = monthElapsedFraction
        func metric(_ fraction: Double, _ caption: String, _ used: String, _ limit: String) -> GaugeMetric {
            GaugeMetric(kind: gaugeKind, fraction: fraction, caption: caption, usedLabel: used, limitLabel: limit,
                        projectedFraction: elapsed > 0.02 ? fraction / elapsed : nil)
        }
        switch gaugeKind {
        case .none:
            return nil
        case .actions:
            guard let gross = billing.actionsGross else { return nil }
            let limit = effectiveActionsIncluded
            return metric(gross / limit, "Actions compute", Formatting.currency(gross), "of \(Formatting.currency(limit))")
        case .copilot:
            guard let requests = billing.copilotRequests, copilotAllowance > 0 else { return nil }
            return metric(requests / copilotAllowance, "Copilot requests", Formatting.count(requests), "of \(Formatting.count(copilotAllowance))")
        }
    }

    /// Status colour for the menu bar mark: GitHub's state, or red once the gauge passes 100%. nil keeps it monochrome.
    var menuBarTone: MenuBarTone? {
        var tone = platformStatus.flatMap { MenuBarTone($0.health) }
        // Debug: GITHUB_STATUS_FORCE_TONE=maintenance|monitoring|degraded|major previews a tone in the real menu bar.
        if let forced = ProcessInfo.processInfo.environment["GITHUB_STATUS_FORCE_TONE"],
           let index = ["maintenance", "monitoring", "degraded", "major"].firstIndex(of: forced) {
            tone = MenuBarTone(rawValue: index)
        }
        if (primaryMetric?.fraction ?? 0) >= 1 { tone = max(tone ?? .major, .major) }
        return tone
    }

    var menuBarIsAlert: Bool {
        (menuBarTone ?? .maintenance) >= .monitoring || (platformStatus?.isAlert ?? false) || (primaryMetric?.fraction ?? 0) >= 1
    }

    /// Watched repos in watchlist order, with whatever has been fetched for each.
    var watchlist: [(name: String, status: RepoStatus)] {
        watchedRepos.map { ($0, repoStatuses[$0] ?? RepoStatus()) }
    }

    var failingRepos: [String] { watchlist.filter { $0.status.health == .failure }.map(\.name) }

    var hasActiveRuns: Bool { repoStatuses.values.contains { $0.isActive } }

    var failingPullRequests: [PullRequest] { myPullRequests.filter { $0.checks?.isFailing == true } }
    var changesRequestedPullRequests: [PullRequest] { myPullRequests.filter(\.changesRequested) }

    /// Incidents plus maintenance that's under way or starts within a day.
    var activeMaintenance: [StatusPageSummary.Incident] {
        (platformStatus?.scheduledMaintenances ?? []).filter { maintenance in
            if maintenance.status == "in_progress" || maintenance.status == "verifying" { return true }
            guard maintenance.status == "scheduled", let start = Formatting.parseISO(maintenance.scheduledFor) else { return false }
            return start.timeIntervalSinceNow < 86_400
        }
    }

    var affectedServices: [StatusPageSummary.Component] {
        (platformStatus?.services ?? []).filter { $0.status != "operational" }
    }

    // MARK: Polling

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let base = self?.refreshInterval ?? 60
                let interval = (self?.hasActiveRuns ?? false) ? min(base, Self.activeRunInterval) : base
                try? await Task.sleep(for: .seconds(max(10, interval)))
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        async let statusResult = Self.capture { try await StatusPageAPI().summary() }
        var errors: [String] = []

        if let token {
            let api = GitHubAPI(token: token)
            do {
                if user == nil { user = try await api.user() }
            } catch {
                errors.append(error.localizedDescription)
            }

            if let login = user?.login {
                async let reposResult = fetchReposIfDue(api)
                async let prResult = Self.capture { try await api.pullRequests() }
                async let billingResult = fetchBillingIfDue(api, login: login)

                if let fetched = await reposResult { repos = fetched; reposCheckedAt = Date() }
                // First run: watch the most recently pushed repo so Actions isn't empty.
                if watchedRepos.isEmpty, let first = repos.first(where: { $0.archived != true }) {
                    watchedRepos = [first.fullName]
                }
                await refreshWatchlist(api)
                switch await prResult {
                case .success(let search): applyPullRequests(search)
                case .failure(let error): pullRequestError = error.localizedDescription
                }
                if let outcome = await billingResult {
                    billingCheckedAt = Date()
                    switch outcome {
                    case .success(let snapshot): billing = snapshot; billingError = nil
                    case .failure(let error): billingError = Self.billingMessage(error); billing = nil
                    }
                }
            }
        }

        switch await statusResult {
        case .success(let summary):
            applyStatus(summary)
        case .failure:
            if platformStatus == nil { errors.append("Couldn't reach githubstatus.com.") }
        }

        lastError = errors.first
        lastRefresh = Date()
        // Debug modes refresh a scratch model, which shouldn't publish.
        if usesKeychain { NotchbarBridge.publish(self) }
    }

    private static func capture<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    private func fetchReposIfDue(_ api: GitHubAPI) async -> [Repo]? {
        if let checked = reposCheckedAt, Date().timeIntervalSince(checked) < Self.reposInterval { return nil }
        return try? await api.repos()
    }

    // MARK: Runs

    /// Fetches every watched repo's default-branch runs in parallel, plus recent runs for the expanded one.
    private func refreshWatchlist(_ api: GitHubAPI) async {
        let names = watchedRepos
        let expanded = expandedRepo
        let cached = repoStatuses.compactMapValues(\.repo)
        let results = await withTaskGroup(of: (String, RepoStatus).self) { group in
            for name in names {
                group.addTask {
                    await Self.fetchStatus(api, name: name, cachedRepo: cached[name], includeRecent: name == expanded)
                }
            }
            var all: [String: RepoStatus] = [:]
            for await (name, status) in group { all[name] = status }
            return all
        }
        for (name, var status) in results where isWatching(name) {
            // Keep the last good recent runs if this refresh didn't ask for them.
            if status.recentRuns == nil { status.recentRuns = repoStatuses[name]?.recentRuns }
            repoStatuses[name] = status
            notifyFinishedRuns(status.branchRuns + (status.recentRuns ?? []), repo: name)
        }
    }

    private func refreshExpandedRepo() async {
        guard let name = expandedRepo, let token else { return }
        let (_, status) = await Self.fetchStatus(GitHubAPI(token: token), name: name, cachedRepo: repoStatuses[name]?.repo, includeRecent: true)
        guard isWatching(name) else { return }
        repoStatuses[name] = status
        notifyFinishedRuns(status.branchRuns + (status.recentRuns ?? []), repo: name)
    }

    nonisolated private static func fetchStatus(_ api: GitHubAPI, name: String, cachedRepo: Repo?, includeRecent: Bool) async -> (String, RepoStatus) {
        var status = RepoStatus()
        do {
            let repo: Repo
            if let cachedRepo { repo = cachedRepo } else { repo = try await api.repo(name) }
            status.repo = repo
            async let branch = api.runs(name, branch: repo.defaultBranch ?? "main", perPage: 30)
            if includeRecent { status.recentRuns = try await api.runs(name, perPage: 8) }
            status.branchRuns = try await branch
        } catch {
            status.error = (error as? APIError)?.status == 404 ? "Not found, or the token can't read it." : error.localizedDescription
        }
        return (name, status)
    }

    // MARK: Pull requests, status, billing

    private func applyPullRequests(_ search: PullRequestSearch) {
        pullRequestError = nil
        reviewRequests = search.reviews.pullRequests
        reviewRequestCount = search.reviews.issueCount
        myPullRequests = search.mine.pullRequests
        myPullRequestCount = search.mine.issueCount
        rateLimit = search.rateLimit
        notifyNewReviewRequests(reviewRequests)
    }

    private func applyStatus(_ summary: StatusPageSummary) {
        platformStatus = summary
        let ids = Set(summary.incidents.map(\.id))
        if let known = knownIncidentIds, notifyOnIncidents {
            for incident in summary.incidents where !known.contains(incident.id) {
                Notifier.shared.post(id: "incident.\(incident.id)", title: "GitHub: \(incident.name)",
                                     body: incident.latestUpdate?.body ?? "A new incident was posted on githubstatus.com.",
                                     url: incident.link)
            }
        }
        knownIncidentIds = ids
    }

    private func fetchBillingIfDue(_ api: GitHubAPI, login: String) async -> Result<BillingSnapshot, Error>? {
        guard gaugeKind != .none else { return nil }
        if let checked = billingCheckedAt, Date().timeIntervalSince(checked) < Self.billingInterval { return nil }
        let now = Formatting.utc.dateComponents([.year, .month], from: Date())
        let year = now.year!, month = now.month!
        return await Self.capture {
            var snapshot = BillingSnapshot()
            switch gaugeKind {
            case .actions:
                let actions = BillingSnapshot.actions(from: try await api.actionsUsage(login: login, year: year, month: month))
                snapshot.actionsGross = actions.gross
                snapshot.actionsMinutes = actions.minutes
                snapshot.actionsNet = actions.net
            case .copilot:
                let copilot = BillingSnapshot.copilot(from: try await api.premiumRequestUsage(login: login, year: year, month: month))
                snapshot.copilotRequests = copilot.requests
                snapshot.copilotNet = copilot.net
            case .none:
                break
            }
            return snapshot
        }
    }

    private static func billingMessage(_ error: Error) -> String {
        switch (error as? APIError)?.status {
        case 403, 404:
            return "Token can't read billing: needs the user scope (classic) or Plan read (fine-grained)."
        default:
            return "Billing: \(error.localizedDescription)"
        }
    }

    // MARK: Notifications

    func setUpNotifications() async {
        guard usesKeychain else { return }
        notificationsDenied = !(await Notifier.shared.requestAuthorization())
    }

    func sendTestNotification() {
        Task {
            await setUpNotifications()
            Notifier.shared.post(id: "test", title: "GitHub Status", body: "Notifications are working.",
                                 url: URL(string: "https://www.githubstatus.com"))
        }
    }

    private func notifyFinishedRuns(_ runs: [WorkflowRun], repo: String) {
        for run in runs {
            let previous = knownRuns[run.id]
            knownRuns[run.id] = run.state
            guard runNotifications != .off, let previous, previous.isActive, !run.state.isActive else { continue }
            if runNotifications == .failures && run.state != .failure { continue }
            let repoName = repo.split(separator: "/").last.map(String.init) ?? repo
            let verb = run.state == .success ? "passed" : run.state == .failure ? "failed" : run.state.title.lowercased()
            Notifier.shared.post(id: "run.\(run.id)", title: "\(run.workflowName) \(verb) · \(repoName)",
                                 body: "\(run.title)\n\(run.headBranch ?? run.shortSha) · \(run.duration().map(Formatting.duration) ?? "")",
                                 url: run.url)
        }
    }

    private func notifyNewReviewRequests(_ prs: [PullRequest]) {
        let ids = Set(prs.map(\.id))
        if let known = knownReviewIds, notifyOnReviewRequests {
            for pr in prs where !known.contains(pr.id) {
                Notifier.shared.post(id: "review.\(pr.id)", title: "Review requested · \(pr.repository.nameWithOwner)",
                                     body: "#\(pr.number) \(pr.title)\(pr.author.map { " by \($0.login)" } ?? "")",
                                     url: pr.link)
            }
        }
        knownReviewIds = ids
    }

    // MARK: Launch at login

    private func applyLaunchAtLogin() {
        guard usesKeychain else { return }
        let service = SMAppService.mainApp
        do {
            if launchAtLogin {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
    }
}
