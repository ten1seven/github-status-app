import AppKit
import SwiftUI

/// Command-line debug aids, run before the UI starts:
/// - `--snapshot <dir>` renders each tab, the menu bar labels and Settings with sample data to PNGs, then exits.
/// - `--live-snapshot <dir> [owner/repo,owner/repo]` renders each tab from live data, then exits. It uses the
///   token in the `GITHUB_STATUS_TOKEN` environment variable if set (never stored), otherwise the Keychain token.
@MainActor
enum DebugModes {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count {
            snapshot(to: URL(fileURLWithPath: args[index + 1], isDirectory: true))
        }
        if let index = args.firstIndex(of: "--live-snapshot"), index + 1 < args.count {
            let repos = index + 2 < args.count ? args[index + 2].split(separator: ",").map(String.init) : []
            liveSnapshot(to: URL(fileURLWithPath: args[index + 1], isDirectory: true), repos: repos)
        }
    }

    private static let suite = "com.jeremyfields.GitHubStatus.snapshot"

    private static func scratchDefaults() -> UserDefaults {
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        return scratch
    }

    private static func renderTabs(_ model: AppModel, prefix: String, directory: URL) {
        for tab in MenuTab.allCases {
            model.selectedTab = tab
            render(MenuView().environment(model).environment(Updater(enabled: false)), name: "\(prefix)-\(tab.rawValue)", width: MenuView.width, directory: directory)
        }
    }

    // MARK: Live

    private static func liveSnapshot(to directory: URL, repos: [String]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        MenuView.maxContentHeight = 4000
        let model = AppModel(startPolling: false, defaults: scratchDefaults())
        if let token = ProcessInfo.processInfo.environment["GITHUB_STATUS_TOKEN"], !token.isEmpty {
            model.tokenOverride = token
        } else if let token = Keychain.read() {
            model.tokenOverride = token
        }
        if !repos.isEmpty { model.replaceWatchlist(repos) }

        func run(_ work: @escaping () async -> Void) {
            var done = false
            Task { await work(); done = true }
            let deadline = Date().addingTimeInterval(45)
            while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        }
        run { await model.refresh() }
        // Expand the first failing repo (or the first one) and wait for its recent runs.
        model.expandedRepo = model.failingRepos.first ?? model.watchedRepos.first
        run { try? await Task.sleep(for: .seconds(4)) }

        print("user=\(model.user?.login ?? "-") watching=\(model.watchedRepos) repos=\(model.repos.count)")
        for (name, status) in model.watchlist {
            print("  \(name): health=\(String(describing: status.health)) workflows=\(status.workflows.count) recent=\(status.recentRuns?.count ?? -1) error=\(status.error ?? "-")")
        }
        print("reviews=\(model.reviewRequestCount) mine=\(model.myPullRequestCount) failing=\(model.failingPullRequests.count) rate=\(String(describing: model.rateLimit))")
        print("status=\(model.platformStatus?.status.indicator ?? "-") errors: last=\(model.lastError ?? "-") prs=\(model.pullRequestError ?? "-") billing=\(model.billingError ?? "-")")
        renderTabs(model, prefix: "live", directory: directory)
        render(MenuBarLabel(model: model).padding(4), name: "live-menubar-label", width: nil, directory: directory)
        exit(0)
    }

    // MARK: Snapshot

    private static func snapshot(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scratch = scratchDefaults()
        MenuView.maxContentHeight = 4000

        let model = AppModel(startPolling: false, defaults: scratch)
        loadSample(into: model)
        renderTabs(model, prefix: "menu", directory: directory)
        render(MenuBarLabel(model: model).padding(4), name: "menubar-label", width: nil, directory: directory)
        render(SettingsView().environment(model).environment(Updater(enabled: false)), name: "settings", width: 460, directory: directory)
        render(ToneSheet(), name: "menubar-tones", width: nil, directory: directory)

        // A quiet day: no incident, nothing waiting.
        model.platformStatus = decode(#"{"status":{"indicator":"none","description":"All Systems Operational"},"components":[],"incidents":[],"scheduled_maintenances":[]}"#)
        model.reviewRequests = []
        model.reviewRequestCount = 0
        model.myPullRequests = model.myPullRequests.filter { $0.checks?.isFailing != true && !$0.changesRequested && !$0.hasConflicts }
        model.myPullRequestCount = model.myPullRequests.count
        model.repoStatuses = model.repoStatuses.mapValues { status in
            var status = status
            status.branchRuns = status.branchRuns.filter { $0.state != .failure }
            return status
        }
        model.selectedTab = .mine
        render(MenuView().environment(model).environment(Updater(enabled: false)), name: "menu-quiet", width: MenuView.width, directory: directory)

        model.gaugeKind = .copilot
        model.billing = BillingSnapshot(copilotRequests: 312, copilotNet: 0.48)
        render(MenuBarLabel(model: model).padding(4), name: "menubar-label-over", width: nil, directory: directory)

        let empty = AppModel(startPolling: false, defaults: scratch)
        render(MenuView().environment(empty).environment(Updater(enabled: false)), name: "menu-no-token", width: MenuView.width, directory: directory)

        scratch.removePersistentDomain(forName: suite)
        exit(0)
    }

    private static func decode<T: Decodable>(_ json: String, as type: T.Type = T.self, snake: Bool = true) -> T {
        try! (snake ? GitHubAPI.restDecoder : JSONDecoder()).decode(T.self, from: Data(json.utf8))
    }

    private static func ago(_ seconds: TimeInterval) -> String {
        Formatting.isoNoFraction.string(from: Date().addingTimeInterval(-seconds))
    }

    static func loadSample(into model: AppModel) {
        // hasToken without a token: the model never makes requests in snapshots.
        model.hasToken = true
        model.user = decode(#"{"login":"octo-dev","name":"Jeremy Fields","html_url":"https://github.com/octo-dev","plan":{"name":"pro"}}"#)
        model.repos = decode(#"""
        [{"id":1,"name":"marketing-site","full_name":"acme/marketing-site","private":true,"html_url":"https://github.com/acme/marketing-site","default_branch":"main","archived":false},
         {"id":2,"name":"design-system","full_name":"acme/design-system","private":false,"html_url":"https://github.com/acme/design-system","default_branch":"main","archived":false},
         {"id":3,"name":"api","full_name":"acme/api","private":true,"html_url":"https://github.com/acme/api","default_branch":"main","archived":false},
         {"id":4,"name":"platform","full_name":"initech/platform","private":true,"html_url":"https://github.com/initech/platform","default_branch":"develop","archived":false}]
        """#)

        func run(_ id: Int, _ repo: String, _ name: String, _ path: String, _ title: String, branch: String, status: String, conclusion: String?,
                 started: TimeInterval, length: TimeInterval, actor: String, number: Int) -> String {
            let conclusionJSON = conclusion.map { "\"\($0)\"" } ?? "null"
            return #"{"id":\#(id),"name":"\#(name)","display_title":"\#(title)","head_branch":"\#(branch)","head_sha":"\#(String(format: "%07x", id * 7919))abcdef","event":"push","status":"\#(status)","conclusion":\#(conclusionJSON),"html_url":"https://github.com/\#(repo)/actions/runs/\#(id)","path":".github/workflows/\#(path)","created_at":"\#(ago(started))","updated_at":"\#(ago(max(0, started - length)))","run_started_at":"\#(ago(started))","run_number":\#(number),"run_attempt":1,"actor":{"login":"\#(actor)"}}"#
        }
        func runs(_ list: [String]) -> [WorkflowRun] { decode("[\(list.joined(separator: ","))]") }

        let site = "acme/marketing-site"
        let siteBranch = [
            run(101, site, "CI", "ci.yml", "Add pricing page hero variants", branch: "main", status: "completed", conclusion: "success", started: 1_900, length: 274, actor: "octo-dev", number: 812),
            run(102, site, "Deploy", "deploy.yml", "Add pricing page hero variants", branch: "main", status: "in_progress", conclusion: nil, started: 95, length: 0, actor: "octo-dev", number: 433),
            run(103, site, "Lighthouse", "lighthouse.yml", "Bump next from 15.1 to 15.2", branch: "main", status: "completed", conclusion: "failure", started: 7_400, length: 512, actor: "dependabot[bot]", number: 210),
            run(104, site, "CodeQL", "codeql.yml", "Add pricing page hero variants", branch: "main", status: "completed", conclusion: "success", started: 1_900, length: 803, actor: "octo-dev", number: 97),
        ]
        let siteRecent = [
            siteBranch[1],
            run(105, site, "CI", "ci.yml", "Fix nav focus ring in Safari", branch: "fix/nav-focus", status: "queued", conclusion: nil, started: 20, length: 0, actor: "sam-k", number: 813),
            run(106, site, "CI", "ci.yml", "Contact form: validate phone numbers", branch: "feature/contact-validation", status: "completed", conclusion: "failure", started: 3_200, length: 188, actor: "octo-dev", number: 811),
            siteBranch[0],
            run(107, site, "CI", "ci.yml", "Swap hero video for poster on mobile", branch: "perf/hero-video", status: "completed", conclusion: "cancelled", started: 9_000, length: 40, actor: "riley", number: 809),
        ]
        let ds = "acme/design-system"
        let dsBranch = [
            run(201, ds, "Test", "test.yml", "Button: support icon-only variant", branch: "main", status: "completed", conclusion: "success", started: 20_000, length: 141, actor: "riley", number: 320),
            run(202, ds, "Chromatic", "chromatic.yml", "Button: support icon-only variant", branch: "main", status: "completed", conclusion: "success", started: 20_000, length: 233, actor: "riley", number: 188),
            run(203, ds, "Release", "release.yml", "v4.12.0", branch: "main", status: "completed", conclusion: "success", started: 86_000, length: 96, actor: "octo-dev", number: 61),
        ]
        let api = "acme/api"
        let apiBranch = [
            run(301, api, "CI", "ci.yml", "Paginate the orders endpoint", branch: "main", status: "completed", conclusion: "success", started: 4_000, length: 402, actor: "jordan", number: 1520),
        ]
        model.replaceWatchlist([site, ds, api, "initech/platform"])
        model.repoStatuses = [
            site: RepoStatus(repo: model.repos[0], branchRuns: runs(siteBranch), recentRuns: runs(siteRecent)),
            ds: RepoStatus(repo: model.repos[1], branchRuns: runs(dsBranch)),
            api: RepoStatus(repo: model.repos[2], branchRuns: runs(apiBranch)),
            "initech/platform": RepoStatus(error: "Not found, or the token can't read it."),
        ]
        model.expandedRepo = site

        func pr(_ id: String, _ number: Int, _ title: String, repo: String, author: String, draft: Bool = false, decision: String? = nil,
                mergeable: String = "MERGEABLE", head: String, adds: Int, dels: Int, comments: Int = 0, approvers: [String] = [],
                checks: [(String, String)], updated: TimeInterval) -> String {
            let decisionJSON = decision.map { "\"\($0)\"" } ?? "null"
            let reviews = approvers.map { #"{"state":"APPROVED","author":{"login":"\#($0)"}}"# }.joined(separator: ",")
            let contexts = checks.map { name, conclusion in
                conclusion == "RUNNING"
                    ? #"{"__typename":"CheckRun","name":"\#(name)","status":"IN_PROGRESS","conclusion":null}"#
                    : #"{"__typename":"CheckRun","name":"\#(name)","status":"COMPLETED","conclusion":"\#(conclusion)"}"#
            }.joined(separator: ",")
            let rollupState = checks.contains { $0.1 == "FAILURE" } ? "FAILURE" : checks.contains { $0.1 == "RUNNING" } ? "PENDING" : "SUCCESS"
            let rollup = checks.isEmpty ? "null" : #"{"state":"\#(rollupState)","contexts":{"totalCount":\#(checks.count),"nodes":[\#(contexts)]}}"#
            return #"{"id":"\#(id)","number":\#(number),"title":"\#(title)","url":"https://github.com/\#(repo)/pull/\#(number)","isDraft":\#(draft),"updatedAt":"\#(ago(updated))","reviewDecision":\#(decisionJSON),"mergeable":"\#(mergeable)","author":{"login":"\#(author)"},"repository":{"nameWithOwner":"\#(repo)"},"headRefName":"\#(head)","baseRefName":"main","additions":\#(adds),"deletions":\#(dels),"comments":{"totalCount":\#(comments)},"latestReviews":{"nodes":[\#(reviews)]},"commits":{"nodes":[{"commit":{"statusCheckRollup":\#(rollup)}}]}}"#
        }
        let green: [(String, String)] = [("build", "SUCCESS"), ("test", "SUCCESS"), ("lint", "SUCCESS"), ("CodeQL", "SUCCESS")]
        let reviews = [
            pr("r1", 431, "Add structured data for event pages", repo: site, author: "sam-k", decision: "REVIEW_REQUIRED", head: "seo/event-schema",
               adds: 214, dels: 18, comments: 3, checks: green, updated: 1_400),
            pr("r2", 88, "Tokens: add focus and disabled states", repo: ds, author: "riley", decision: "REVIEW_REQUIRED", head: "tokens/states",
               adds: 96, dels: 12, approvers: ["sam-k"], checks: [("test", "SUCCESS"), ("chromatic", "RUNNING")], updated: 7_000),
            pr("r3", 1204, "Migrate image pipeline to AVIF with a WebP fallback for older Safari", repo: "initech/platform", author: "pkim", decision: "REVIEW_REQUIRED",
               head: "images/avif", adds: 1_840, dels: 1_210, comments: 12, approvers: ["mlee", "tchen"], checks: green + [("e2e", "SUCCESS"), ("deploy-preview", "SUCCESS")], updated: 90_000),
        ]
        let mine = [
            pr("m1", 429, "Contact form: validate phone numbers", repo: site, author: "octo-dev", decision: "REVIEW_REQUIRED", head: "feature/contact-validation",
               adds: 58, dels: 7, comments: 1, checks: [("build", "SUCCESS"), ("test", "FAILURE"), ("lint", "SUCCESS"), ("CodeQL", "SUCCESS")], updated: 3_100),
            pr("m2", 85, "Button: support icon-only variant", repo: ds, author: "octo-dev", decision: "APPROVED", head: "button/icon-only",
               adds: 142, dels: 31, comments: 4, approvers: ["riley", "sam-k"], checks: [("test", "SUCCESS"), ("chromatic", "SUCCESS")], updated: 20_000),
            pr("m3", 1519, "Paginate the orders endpoint", repo: api, author: "octo-dev", decision: "CHANGES_REQUESTED", head: "orders/pagination",
               adds: 320, dels: 88, comments: 9, checks: green, updated: 26_000),
            pr("m4", 426, "Pricing page hero experiment", repo: site, author: "octo-dev", draft: true, head: "exp/pricing-hero",
               adds: 410, dels: 120, checks: [], updated: 200_000),
        ]
        let search = #"{"reviews":{"issueCount":3,"nodes":[\#(reviews.joined(separator: ","))]},"mine":{"issueCount":4,"nodes":[\#(mine.joined(separator: ",")),{}]},"rateLimit":{"remaining":4811,"limit":5000}}"#
        let parsed: PullRequestSearch = decode(search, snake: false)
        model.reviewRequests = parsed.reviews.pullRequests
        model.reviewRequestCount = parsed.reviews.issueCount
        model.myPullRequests = parsed.mine.pullRequests
        model.myPullRequestCount = parsed.mine.issueCount
        model.rateLimit = parsed.rateLimit

        model.gaugeKind = .actions
        model.billing = BillingSnapshot(actionsGross: 11.42, actionsMinutes: 1_903, actionsNet: 0)

        model.platformStatus = decode(#"""
        {"status":{"indicator":"minor","description":"Minor Service Outage"},
         "components":[
          {"id":"c1","name":"Git Operations","status":"operational","group":false,"position":1},
          {"id":"c6","name":"Actions","status":"degraded_performance","group":false,"position":7},
          {"id":"c8","name":"Pages","status":"partial_outage","group":false,"position":9}],
         "incidents":[{"id":"i1","name":"Delays in Actions job pickup","status":"investigating","impact":"minor","shortlink":"https://stspg.io/example","created_at":"\#(ago(2_400))","updated_at":"\#(ago(600))",
           "incident_updates":[{"status":"investigating","body":"We are investigating delays starting jobs on hosted runners. Queued jobs will run.","created_at":"\#(ago(600))"}],
           "components":[{"id":"c6","name":"Actions","status":"degraded_performance"}]}],
         "scheduled_maintenances":[]}
        """#)
        model.lastRefresh = Date().addingTimeInterval(-40)
    }

    private static func render<V: View>(_ view: V, name: String, width: CGFloat?, directory: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width ?? 10, height: 10),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            var size = host.fittingSize
            if let width { size.width = width }
            window.setContentSize(size)
            host.frame = NSRect(origin: .zero, size: size)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: directory.appendingPathComponent("\(name).png"))
        }
        print("\(name): \(Int(host.bounds.width))x\(Int(host.bounds.height))")
        window.orderOut(nil)
    }
}

/// Every menu bar tone, with and without a gauge, on a dark and a light menu bar, for checking contrast.
private struct ToneSheet: View {
    private let tones: [MenuBarTone?] = [nil, .maintenance, .monitoring, .degraded, .major]

    var body: some View {
        HStack(spacing: 0) {
            column(dark: true)
            column(dark: false)
        }
    }

    private func column(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(tones.enumerated()), id: \.offset) { _, tone in
                HStack(spacing: 5) {
                    let alert = tone.map { $0 >= .monitoring } ?? false
                    Image(nsImage: GaugeStyle.menuBarImage(fraction: 0.63, alert: alert, tone: tone, darkBar: dark))
                        .renderingMode(tone == nil ? .template : .original)
                        .foregroundStyle(dark ? Color.white : Color.black)
                    Text("63% · 5").font(.system(size: 12, weight: .medium)).foregroundStyle(dark ? Color.white : Color.black)
                    Text(verbatim: tone.map { "\($0)" } ?? "operational").font(.system(size: 9)).foregroundStyle(.gray)
                }
            }
        }
        .padding(12)
        .frame(width: 190, alignment: .leading)
        .background(dark ? Color(red: 0.17, green: 0.17, blue: 0.18) : Color(red: 0.89, green: 0.89, blue: 0.9))
    }
}
