import AppKit

/// Publishes the menu bar readout to Notchbar, a separate app that shows menu bar items hidden behind the
/// notch. Notchbar reads one small JSON file per app from a folder it creates itself.
@MainActor
enum NotchbarBridge {
    private static let fileName = "github-status.json"

    private static var lastWritten: Data?
    private static var lastWriteDate = Date.distantPast

    private struct Payload: Encodable {
        var bundleId: String?
        var title = "GitHub Status"
        var text: String
        var detail: String?
        /// Opened when the Notchbar row is clicked; handled by `MenuBarLabel`. The popup it opens needs macOS 15.
        var action: String? = if #available(macOS 15, *) { "githubstatus://open" } else { nil }
        var ttl: TimeInterval
        /// The menu bar glyph as a base64 PNG; Notchbar draws it as a template in place of the app icon.
        var icon: String?
        /// 0...1, drawn as a bar on the Notchbar card.
        var progress: Double?
        /// The bar's colour, as a system colour name.
        var tint: String?
        /// Asks for the spot beside the notch while Notchbar's panel is closed, and says what it
        /// should read there. Absent when nothing is under way.
        var live: Live?

        struct Live: Encodable {
            /// A short text, or empty for the glyph alone.
            var text: String?
            /// Unix seconds; Notchbar shows the time elapsed since, counting it itself.
            var startedAt: Double?
        }
        /// Something worth interrupting for. Notchbar opens by itself to show each `id` once.
        var alert: Alert?

        struct Alert: Encodable {
            var id: String
            var text: String
            var detail: String?
            var actions: [Button] = [.init(title: "Got it")]

            struct Button: Encodable {
                var title: String
                /// Absent on a button that only closes the moment.
                var url: String?
            }
        }
        /// What's going on, piece by piece, for Ohm, Notchbar's desktop pet. Not shown in the notch.
        var activity: [Activity]?

        struct Activity: Encodable {
            /// Stays the same from `working` to how it ended.
            var id: String
            /// working, waiting, succeeded, failed, blocked or news.
            var state: String
            /// What sort of work or news: build, deploy or message.
            var kind: String?
            var title: String?
            var url: String?
        }
    }

    private static var lastAlert: Payload.Alert?
    private static var lastLevel: (key: String, fraction: Double)?

    /// Raises an alert the first time a gauge is seen at or past 90% or 100%, having been seen below
    /// it. Nothing is raised on the first reading, or when the gauge switches to another limit.
    private static func noteLevel(_ fraction: Double, of key: String, detail: String?) {
        defer { lastLevel = (key, fraction) }
        guard let last = lastLevel, last.key == key,
              let crossed = [1.0, 0.9].first(where: { last.fraction < $0 && fraction >= $0 }) else { return }
        lastAlert = .init(id: "\(key)-\(Int(crossed * 100))-\(Int(Date().timeIntervalSince1970))",
                          text: crossed >= 1 ? "\(key) limit reached" : "\(key) at 90%", detail: detail)
    }
    private static var lastFailing: (checks: Int, repos: Int, names: [String])?

    /// The gauges' own thresholds, as a colour name Notchbar understands.
    private static func tint(for fraction: Double) -> String {
        fraction < 0.6 ? "green" : fraction < 0.9 ? "orange" : "red"
    }

    private static func png(_ image: NSImage) -> String? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])?.base64EncodedString()
    }

    /// Whether Notchbar is still installed. Its folder outlives it, so the folder alone would keep
    /// this app writing files for nobody after Notchbar has been removed.
    private static var notchbarInstalled: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.jeremyfields.Notchbar") else { return false }
        return !app.path.contains("/.Trash/")
    }

    /// Notchbar's folder, or nil when Notchbar isn't installed. We never create it: without Notchbar this
    /// app should leave nothing behind. Checked on every publish, so installing Notchbar later just works.
    private static var folder: URL? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Notchbar/items", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue && notchbarInstalled ? url : nil
    }

    /// Called after every refresh. Writes when the data changed, and often enough otherwise to stay inside the ttl.
    static func publish(_ model: AppModel) {
        guard let folder else { return }
        // Notchbar ignores the file this long after its last write, so a crash doesn't leave old data on show.
        let ttl = TimeInterval(max(300, 3 * model.refreshInterval))

        // The menu bar's "42% · 3", with the count spelled out. Notchbar has the room, so the menu bar toggles don't apply.
        var parts: [String] = []
        if let metric = model.primaryMetric { parts.append(Formatting.percent(metric.fraction)) }
        if model.reviewRequestCount > 0 { parts.append("\(model.reviewRequestCount) to review") }
        let text = parts.isEmpty ? (model.hasToken ? "All caught up" : "No token") : parts.joined(separator: " · ")

        var detail: [String] = []
        if let headline = model.platformStatus?.headline { detail.append(headline) }
        let red = model.failingRepos
        if !red.isEmpty { detail.append(red.count == 1 ? "CI red: \(red[0].split(separator: "/").last ?? "")" : "CI red on \(red.count) repos") }
        let failing = model.failingPullRequests.count
        if failing > 0 { detail.append("\(failing) failing check\(failing == 1 ? "" : "s")") }
        if let metric = model.primaryMetric { detail.append("\(metric.caption) \(metric.usedLabel) \(metric.limitLabel)") }

        var payload = Payload(bundleId: Bundle.main.bundleIdentifier, text: text,
                              detail: detail.isEmpty ? nil : detail.joined(separator: " · "), ttl: ttl)
        // Without the gauge: Notchbar draws its own bar.
        payload.icon = png(GaugeStyle.menuBarImage(fraction: nil, alert: model.menuBarIsAlert))
        if let fraction = model.primaryMetric?.fraction {
            payload.progress = min(max(fraction, 0), 1)
            payload.tint = tint(for: fraction)
        }
        if let metric = model.primaryMetric {
            noteLevel(metric.fraction, of: metric.caption, detail: "\(metric.usedLabel) \(metric.limitLabel)")
        }
        // New failures: a watched repo going red, or one more of my pull requests failing its checks.
        if let last = lastFailing {
            let open: [Payload.Alert.Button]? = if #available(macOS 15, *) { [.init(title: "Open", url: "githubstatus://open")] } else { nil }
            if red.count > last.repos, let repo = red.first(where: { !last.names.contains($0) }) {
                lastAlert = .init(id: "red-\(repo)-\(Int(Date().timeIntervalSince1970))",
                                  text: "CI red on \(repo.split(separator: "/").last ?? "")", detail: nil,
                                  actions: open ?? [.init(title: "Got it")])
            } else if failing > last.checks {
                lastAlert = .init(id: "checks-\(failing)-\(Int(Date().timeIntervalSince1970))",
                                  text: "\(failing) failing check\(failing == 1 ? "" : "s")", detail: nil,
                                  actions: open ?? [.init(title: "Got it")])
            }
        }
        lastFailing = (failing, red.count, red)
        // Workflow runs queued or in progress on watched repos.
        let running = model.repoStatuses.values.filter(\.isActive).count
        if running > 0 { payload.live = .init(text: running == 1 ? "CI" : "CI \(running)") }
        payload.alert = lastAlert
        payload.activity = activity(for: model)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        guard data != lastWritten || lastWriteDate < .now.addingTimeInterval(-ttl / 3) else { return }
        do {
            try data.write(to: folder.appending(path: fileName), options: .atomic)
            lastWritten = data
            lastWriteDate = .now
        } catch {
            NSLog("GitHub Status: couldn't publish to Notchbar: \(error.localizedDescription)")
        }
    }

    /// A run that ended longer ago than this isn't worth mentioning.
    private static let recent: TimeInterval = 10 * 60
    /// My pull requests whose checks have been seen running, so checks that ended before then aren't announced.
    private static var checkedPullRequests: Set<String> = []
    private static var knownReviews: Set<String>?
    private static var newReviews: Set<String> = []

    /// Runs on watched repos, checks on my pull requests, and new requests for my review. Notchbar acts out
    /// each ending once per id, so one can stay listed until it's old.
    private static func activity(for model: AppModel) -> [Payload.Activity]? {
        var list: [Payload.Activity] = []

        for (repo, status) in model.repoStatuses.sorted(by: { $0.key < $1.key }) {
            var seen: Set<Int> = []
            for run in status.branchRuns + (status.recentRuns ?? []) where seen.insert(run.id).inserted {
                let state: String
                switch run.state {
                case .queued, .inProgress: state = "working"
                case .success: state = "succeeded"
                case .failure: state = "failed"
                case .cancelled, .skipped, .neutral: continue
                }
                if state != "working" {
                    guard let ended = run.updatedDate, Date().timeIntervalSince(ended) < recent else { continue }
                }
                let name = run.workflowName
                let deploys = ["deploy", "release", "publish", "pages"].contains { name.localizedCaseInsensitiveContains($0) }
                list.append(.init(id: "run-\(run.id)", state: state, kind: deploys ? "deploy" : "build",
                                  title: "\(name) · \(repo.split(separator: "/").last ?? "")", url: run.htmlUrl))
            }
        }

        for pr in model.myPullRequests {
            let state: String
            switch pr.checks {
            case .pending?, .expected?:
                checkedPullRequests.insert(pr.id)
                state = "working"
            case .success?: state = "succeeded"
            case .failure?, .error?: state = "failed"
            case nil: continue
            }
            guard checkedPullRequests.contains(pr.id) else { continue }
            list.append(.init(id: "checks-\(pr.id)", state: state, kind: "build", title: "#\(pr.number) \(pr.title)", url: pr.url))
        }

        let requested = Set(model.reviewRequests.map(\.id))
        if let knownReviews { newReviews.formUnion(requested.subtracting(knownReviews)) }
        knownReviews = requested
        newReviews.formIntersection(requested)
        for pr in model.reviewRequests where newReviews.contains(pr.id) {
            list.append(.init(id: "review-\(pr.id)", state: "news", kind: "message", title: "Review #\(pr.number) \(pr.title)", url: pr.url))
        }
        return list.isEmpty ? nil : Array(list.prefix(50))
    }

    /// On quit, so Notchbar falls back to reading the menu bar item straight away.
    static func remove() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: fileName))
    }
}
