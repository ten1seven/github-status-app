import SwiftUI

@main
struct GitHubStatusApp: App {
    @State private var model: AppModel
    @State private var updater: Updater

    init() {
        DebugModes.runIfRequested()
        _model = State(initialValue: AppModel())
        _updater = State(initialValue: Updater())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environment(model)
                .environment(updater)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        if #available(macOS 15, *) {
            Window("GitHub Status", id: MenuPopup.windowID) {
                MenuPopup()
                    .environment(model)
                    .environment(updater)
            }
            .windowStyle(.plain)
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            // Top centre of the display, just under the menu bar: where the dropdown would hang beside a notch.
            .defaultWindowPlacement { content, context in
                let size = content.sizeThatFits(.unspecified)
                let visible = context.defaultDisplay.visibleRect
                return WindowPlacement(CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 6))
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    /// The menu bar's own appearance, which can differ from the app's (it follows the wallpaper behind it).
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    /// "42%", "3" (review requests), or "42% · 3".
    private var text: String? {
        var parts: [String] = []
        if let metric = model.primaryMetric, model.showPercentInMenuBar { parts.append(Formatting.percent(metric.fraction)) }
        if model.showReviewCountInMenuBar, model.reviewRequestCount > 0 { parts.append("\(model.reviewRequestCount)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let _ = Self.logAppearanceIfRequested(colorScheme)
        // The menu bar label only reliably renders one Image plus Text, so glyph and gauge are one template image.
        HStack(spacing: 5) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: model.primaryMetric?.fraction, alert: model.menuBarIsAlert,
                                                   tone: model.menuBarTone, darkBar: colorScheme == .dark))
            if let text {
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
        // githubstatus://open, which Notchbar opens when its row is clicked. See MenuPopup.
        .onOpenURL { _ in
            guard #available(macOS 15, *) else { return }
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: MenuPopup.windowID)
        }
    }

    /// `GITHUB_STATUS_LOG_APPEARANCE=1` prints the appearance the label sees, to check light/dark detection.
    private static func logAppearanceIfRequested(_ scheme: ColorScheme) {
        guard ProcessInfo.processInfo.environment["GITHUB_STATUS_LOG_APPEARANCE"] != nil else { return }
        FileHandle.standardError.write(Data("menu bar label colorScheme=\(scheme)\n".utf8))
    }
}
