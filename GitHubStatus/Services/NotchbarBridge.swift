import Foundation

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
        var ttl: TimeInterval
    }

    /// Notchbar's folder, or nil when Notchbar isn't installed. We never create it: without Notchbar this
    /// app should leave nothing behind. Checked on every publish, so installing Notchbar later just works.
    private static var folder: URL? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Notchbar/items", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? url : nil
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

        let payload = Payload(bundleId: Bundle.main.bundleIdentifier, text: text,
                              detail: detail.isEmpty ? nil : detail.joined(separator: " · "), ttl: ttl)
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

    /// On quit, so Notchbar falls back to reading the menu bar item straight away.
    static func remove() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: fileName))
    }
}
