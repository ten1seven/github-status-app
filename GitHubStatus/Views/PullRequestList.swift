import SwiftUI

/// The Reviews or My PRs tab: one panel of rows, ones needing attention first on My PRs.
struct PullRequestList: View {
    enum Kind { case reviews, mine }

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let kind: Kind

    private var pullRequests: [PullRequest] {
        switch kind {
        case .reviews:
            return model.reviewRequests
        case .mine:
            // Stable sort: failing checks, conflicts and requested changes float up; otherwise most recently updated.
            return model.myPullRequests.enumerated().sorted { a, b in
                let pa = attention(a.element), pb = attention(b.element)
                return pa != pb ? pa < pb : a.offset < b.offset
            }.map(\.element)
        }
    }

    private func attention(_ pr: PullRequest) -> Int {
        if pr.checks?.isFailing == true || pr.hasConflicts { return 0 }
        if pr.changesRequested { return 1 }
        if pr.isDraft { return 3 }
        return 2
    }

    private var total: Int { kind == .reviews ? model.reviewRequestCount : model.myPullRequestCount }
    private var search: String {
        kind == .reviews ? "is:open is:pr review-requested:@me archived:false" : "is:open is:pr author:@me archived:false"
    }

    var body: some View {
        let prs = pullRequests
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.pullRequestError, prs.isEmpty {
                Text(error).font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if prs.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(CardTheme.positive)
                    Text(model.lastRefresh == nil ? "Loading pull requests…"
                         : kind == .reviews ? "No reviews waiting on you." : "You have no open pull requests.")
                        .font(.system(size: 12))
                        .foregroundStyle(CardTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardPanel(cornerRadius: 12, padding: 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(prs.enumerated()), id: \.element.id) { index, pr in
                        if index > 0 { CardHairline().padding(.leading, 42) }
                        PullRequestRow(pr: pr, showAuthor: kind == .reviews)
                    }
                }
                .cardPanel(cornerRadius: 14, padding: 4)

                HStack {
                    Text(total > prs.count ? "Showing \(prs.count) of \(total)" : "\(total) open")
                    Spacer()
                    Button("Open on GitHub") {
                        var components = URLComponents(string: "https://github.com/pulls")!
                        components.queryItems = [URLQueryItem(name: "q", value: search)]
                        if let url = components.url { openURL(url) }
                    }
                    .buttonStyle(.borderless)
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(CardTheme.tertiary)
                .padding(.horizontal, 4)
            }
        }
    }
}

struct PullRequestRow: View {
    @Environment(\.openURL) private var openURL
    let pr: PullRequest
    let showAuthor: Bool
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(login: pr.author?.login ?? "?", url: pr.author?.avatarUrl, size: 24)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(pr.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(pr.isDraft ? CardTheme.secondary : CardTheme.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let date = pr.updatedDate {
                        Text(Formatting.age(date))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(CardTheme.tertiary)
                            .help("Updated \(Formatting.relativeString(date))")
                    }
                }
                metaLine
                statusLine
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(hovering ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if let url = pr.link { openURL(url) } }
        .help("\(pr.repository.nameWithOwner) #\(pr.number)\n\(pr.title)")
    }

    /// "repo #123 · author" for reviews, "repo #123 · head → base" for your own.
    private var metaLine: some View {
        HStack(spacing: 4) {
            Text(verbatim: "\(repoName) #\(pr.number)")
                .foregroundStyle(CardTheme.secondary)
                .layoutPriority(1)
            if showAuthor, let login = pr.author?.login {
                Text("·")
                Text(login)
            }
            if !showAuthor, let head = pr.headRefName {
                Text("·")
                Text("\(head) → \(pr.baseRefName ?? "")")
                    .font(.system(size: 10, design: .monospaced))
                    .truncationMode(.middle)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(CardTheme.label)
        .lineLimit(1)
    }

    /// CI dots, review state, approvals, comment count, and diff size.
    private var statusLine: some View {
        HStack(spacing: 8) {
            CheckDots(pr: pr)
            if let badge { Pill(text: badge.text, color: badge.color) }
            if !pr.approvers.isEmpty {
                Label("\(pr.approvers.count)", systemImage: "checkmark")
                    .foregroundStyle(CardTheme.positive)
                    .help("Approved by \(pr.approvers.joined(separator: ", "))")
            }
            if pr.commentCount > 0 {
                Label("\(pr.commentCount)", systemImage: "bubble.left")
                    .help("\(pr.commentCount) comment\(pr.commentCount == 1 ? "" : "s")")
            }
            Spacer(minLength: 0)
            if let additions = pr.additions, let deletions = pr.deletions {
                HStack(spacing: 3) {
                    Text("+\(Formatting.count(Double(additions)))").foregroundStyle(CardTheme.positive.opacity(0.85))
                    Text("−\(Formatting.count(Double(deletions)))").foregroundStyle(CardTheme.danger.opacity(0.85))
                }
                .help("\(additions) additions, \(deletions) deletions")
            }
        }
        .font(.system(size: 10, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(CardTheme.tertiary)
        .labelStyle(CompactLabelStyle())
    }

    /// Repo name without the owner, which is usually you or your org.
    private var repoName: String {
        pr.repository.nameWithOwner.split(separator: "/").last.map(String.init) ?? pr.repository.nameWithOwner
    }

    private var badge: (text: String, color: Color)? {
        if pr.isDraft { return ("Draft", CardTheme.secondary) }
        if pr.hasConflicts { return ("Conflicts", CardTheme.danger) }
        if pr.changesRequested { return ("Changes", CardTheme.warning) }
        if pr.isApproved { return ("Approved", CardTheme.positive) }
        return nil
    }
}

/// One dot per check (failing first), capped, with the full list on hover. Clicking opens the first failing check.
struct CheckDots: View {
    @Environment(\.openURL) private var openURL
    let pr: PullRequest
    static let maxDots = 8

    var body: some View {
        let contexts = pr.checkContexts
        if contexts.isEmpty {
            if let state = pr.checks {
                Circle().fill(color(for: state)).frame(width: 6, height: 6).help("Checks: \(state.rawValue.lowercased())")
            }
        } else {
            HStack(spacing: 2.5) {
                ForEach(Array(contexts.prefix(Self.maxDots).enumerated()), id: \.offset) { _, context in
                    Circle().fill(color(for: context.outcome)).frame(width: 6, height: 6)
                }
                if contexts.count > Self.maxDots {
                    Text("+\(contexts.count - Self.maxDots)").font(.system(size: 9)).foregroundStyle(CardTheme.tertiary)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: Capsule())
            .help(summary(contexts))
            .onTapGesture {
                if let url = contexts.first(where: { $0.outcome == .failure })?.url.flatMap(URL.init(string:)) ?? pr.link { openURL(url) }
            }
        }
    }

    private func summary(_ contexts: [CheckContext]) -> String {
        let failing = contexts.filter { $0.outcome == .failure }.count
        let pending = contexts.filter { $0.outcome == .pending }.count
        var head = "\(contexts.count) check\(contexts.count == 1 ? "" : "s")"
        if failing > 0 { head += ", \(failing) failing (click to open the first)" }
        if pending > 0 { head += ", \(pending) running" }
        let lines = contexts.prefix(15).map { context -> String in
            switch context.outcome {
            case .success: return "✓ \(context.name)"
            case .failure: return "✗ \(context.name)"
            case .pending: return "… \(context.name)"
            case .neutral: return "– \(context.name)"
            }
        }
        return ([head] + lines).joined(separator: "\n")
    }

    private func color(for outcome: CheckContext.Outcome) -> Color {
        switch outcome {
        case .success: return CardTheme.positive
        case .failure: return CardTheme.danger
        case .pending: return CardTheme.warning
        case .neutral: return CardTheme.tertiary
        }
    }

    private func color(for state: CheckState) -> Color {
        switch state {
        case .success: return CardTheme.positive
        case .failure, .error: return CardTheme.danger
        case .pending, .expected: return CardTheme.warning
        }
    }
}

struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 8, weight: .bold))
            .tracking(0.6)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: Capsule())
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.font(.system(size: 9, weight: .semibold))
            configuration.title
        }
    }
}

/// GitHub avatar, with a coloured initial while it loads, offline, and in snapshots.
struct Avatar: View {
    let login: String
    let url: String?
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            placeholder
            if let url = url.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().interpolation(.high) }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.12)))
    }

    private var placeholder: some View {
        let hash = login.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Circle()
            .fill(Color(hue: Double(hash % 360) / 360, saturation: 0.45, brightness: 0.55))
            .overlay(
                Text(login.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
            )
    }
}
