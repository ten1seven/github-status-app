import SwiftUI

/// The Actions tab: one row per watched repo with its default-branch health. Click a row to see each
/// workflow's latest run and recent runs on any branch.
struct WatchlistView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let list = model.watchlist
            if list.isEmpty {
                Text(model.repos.isEmpty ? "Loading repositories…" : "Add a repository to watch its workflow runs.")
                    .font(.system(size: 12))
                    .foregroundStyle(CardTheme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardPanel(cornerRadius: 12, padding: 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.name) { index, entry in
                        if index > 0 { CardHairline().padding(.leading, 34) }
                        RepoRow(name: entry.name, status: entry.status)
                    }
                }
                .cardPanel(cornerRadius: 14, padding: 4)
            }
            AddRepoMenu()
        }
    }
}

struct RepoRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let name: String
    let status: RepoStatus
    @State private var hovering = false

    private var expanded: Bool { model.expandedRepo == name }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { model.expandedRepo = expanded ? nil : name } } label: { header }
                .buttonStyle(.plain)
            if expanded { detail }
        }
        .background(hovering && !expanded ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open Actions on GitHub") { openURL(actionsURL) }
            Button("Stop Watching", role: .destructive) { model.unwatch(name) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            healthIcon
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(owner + "/").foregroundStyle(CardTheme.tertiary)
                    Text(repo)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                Text(summary)
                    .font(.system(size: 11))
                    .foregroundStyle(status.health == .failure ? CardTheme.danger.opacity(0.9) : CardTheme.label)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let date = status.latestActivity {
                Text(Formatting.age(date)).font(.system(size: 10)).monospacedDigit().foregroundStyle(CardTheme.tertiary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(CardTheme.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var healthIcon: some View {
        if let health = status.health {
            RunStatusIcon(state: health, size: 14)
        } else if status.error != nil {
            Image(systemName: "exclamationmark.circle").font(.system(size: 14)).foregroundStyle(CardTheme.warning).frame(width: 17)
        } else {
            Image(systemName: "circle.dashed").font(.system(size: 14)).foregroundStyle(CardTheme.tertiary).frame(width: 17)
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            let workflows = status.workflows
            if !workflows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    CardLabel("Latest on \(status.repo?.defaultBranch ?? "default branch")", size: 9)
                    ForEach(workflows) { run in WorkflowRow(run: run) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                CardLabel("Recent runs · any branch", size: 9)
                if let recent = status.recentRuns {
                    if recent.isEmpty {
                        Text("No runs yet.").font(.system(size: 11)).foregroundStyle(CardTheme.tertiary)
                    }
                    ForEach(recent.prefix(6)) { run in RunRow(run: run) }
                } else {
                    Text("Loading…").font(.system(size: 11)).foregroundStyle(CardTheme.tertiary)
                }
            }
            HStack(spacing: 14) {
                Button("Open Actions") { openURL(actionsURL) }
                Button("Stop Watching") { model.unwatch(name) }
                Spacer()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(CardTheme.secondary)
            .buttonStyle(.borderless)
        }
        .padding(.leading, 35)
        .padding(.trailing, 8)
        .padding(.bottom, 10)
    }

    private var owner: String { String(name.split(separator: "/").first ?? "") }
    private var repo: String { String(name.split(separator: "/").last ?? "") }
    private var actionsURL: URL { URL(string: "https://github.com/\(name)/actions")! }

    private var summary: String {
        if let error = status.error { return error }
        let branch = status.repo?.defaultBranch ?? "…"
        let workflows = status.workflows
        if status.repo == nil { return "Loading…" }
        if workflows.isEmpty { return "\(branch) · no workflow runs" }
        let failing = status.failingWorkflows
        if failing.count == 1 { return "\(branch) · \(failing[0].workflowName) failing" }
        if failing.count > 1 { return "\(branch) · \(failing.count) of \(workflows.count) workflows failing" }
        let running = workflows.filter { $0.state.isActive }.count
        if running > 0 { return "\(branch) · \(running) running" }
        return "\(branch) · \(workflows.count) workflow\(workflows.count == 1 ? "" : "s") passing"
    }
}

/// Watch another repository: recently pushed ones you aren't watching yet.
struct AddRepoMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let candidates = model.repos.filter { $0.archived != true && !model.isWatching($0.fullName) }.prefix(20)
        Menu {
            ForEach(Array(candidates)) { repo in
                Button(repo.fullName) { model.watch(repo.fullName) }
            }
            if candidates.isEmpty { Text(model.repos.isEmpty ? "Loading repositories…" : "No other recent repositories") }
            Divider()
            Button("Other Repository…") {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
        } label: {
            Label("Watch a repository", systemImage: "plus")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(CardTheme.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(model.watchedRepos.count >= AppModel.maxWatchedRepos)
        .padding(.horizontal, 4)
    }
}

struct RunStatusIcon: View {
    let state: RunState
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .symbolEffect(.pulse, isActive: state == .inProgress)
            .frame(width: size + 3)
            .help(state.title)
    }

    private var symbol: String {
        switch state {
        case .success: return "checkmark.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .inProgress: return "circle.dotted.circle"
        case .queued: return "clock"
        case .cancelled: return "slash.circle"
        case .skipped: return "forward.circle"
        case .neutral: return "circle"
        }
    }

    private var color: Color {
        switch state {
        case .success: return CardTheme.positive
        case .failure: return CardTheme.danger
        case .inProgress, .queued: return CardTheme.warning
        case .cancelled, .skipped, .neutral: return CardTheme.tertiary
        }
    }
}

/// One workflow's latest run on the default branch.
struct WorkflowRow: View {
    @Environment(\.openURL) private var openURL
    let run: WorkflowRun

    var body: some View {
        HStack(spacing: 8) {
            RunStatusIcon(state: run.state, size: 11)
            VStack(alignment: .leading, spacing: 1) {
                Text(run.workflowName).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text("\(run.title) · \(run.shortSha)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CardTheme.label)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            RunTiming(run: run)
        }
        .contentShape(Rectangle())
        .onTapGesture { if let url = run.url { openURL(url) } }
        .help("Open run #\(run.runNumber) on GitHub")
    }
}

/// A run on any branch: commit title, then workflow, branch and who started it.
struct RunRow: View {
    @Environment(\.openURL) private var openURL
    let run: WorkflowRun

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RunStatusIcon(state: run.state, size: 11).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(run.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(run.workflowName)
                    if let branch = run.headBranch {
                        Text("·")
                        Text(branch).font(.system(size: 10, design: .monospaced)).truncationMode(.middle)
                    }
                    if let actor = run.actor?.login {
                        Text("·")
                        Text(actor)
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(CardTheme.label)
                .lineLimit(1)
            }
            Spacer(minLength: 6)
            RunTiming(run: run)
        }
        .contentShape(Rectangle())
        .onTapGesture { if let url = run.url { openURL(url) } }
        .help("Open run #\(run.runNumber) on GitHub")
    }
}

struct RunTiming: View {
    let run: WorkflowRun

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let date = run.state.isActive ? run.startedDate : run.updatedDate {
                Text(Formatting.age(date))
            }
            if let duration = run.duration() {
                Text(Formatting.duration(duration))
                    .foregroundStyle(run.state.isActive ? CardTheme.warning : CardTheme.tertiary)
            }
        }
        .font(.system(size: 10))
        .monospacedDigit()
        .foregroundStyle(CardTheme.tertiary)
    }
}
