import SwiftUI

// MARK: - Incident banner

/// GitHub incidents, nearby maintenance, and degraded services. Hidden while everything is operational,
/// since the header already says so.
struct IncidentBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let incidents = model.platformStatus?.openIncidents ?? []
        let maintenance = model.activeMaintenance
        let affected = model.affectedServices
        if !incidents.isEmpty || !maintenance.isEmpty || !affected.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(incidents) { incident in
                    // "Monitoring" incidents stay open after the fix, so say which stage it's at.
                    let stage = incident.status == "investigating" ? nil : incident.status.capitalized
                    row(symbol: incident.status == "monitoring" ? "eye.fill" : "exclamationmark.triangle.fill",
                        tint: incident.status == "monitoring" ? CardTheme.warning : .orange, title: incident.name,
                        detail: [stage, incident.latestUpdate?.body].compactMap { $0 }.joined(separator: ": "),
                        date: Formatting.parseISO(incident.updatedAt), url: incident.link)
                }
                ForEach(maintenance) { item in
                    let start = Formatting.parseISO(item.scheduledFor)
                    row(symbol: "wrench.and.screwdriver.fill", tint: .blue, title: item.name,
                        detail: item.status == "scheduled" ? start.map { "Starts \(Formatting.relativeString($0))" } : "In progress",
                        date: nil, url: item.link)
                }
                if !affected.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(affected) { component in
                            HStack(spacing: 5) {
                                StatusDot(state: component.status, size: 6)
                                Text(component.name)
                            }
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(CardTheme.emphasis)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(CardTheme.chip, in: Capsule())
                            .help("\(component.name): \(component.humanStatus)")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.25)))
        }
    }

    private func row(symbol: String, tint: Color, title: String, detail: String?, date: Date?, url: URL?) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(tint).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if let date {
                        Text(Formatting.age(date)).font(.system(size: 10)).foregroundStyle(CardTheme.tertiary)
                    }
                }
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(CardTheme.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let url { openURL(url) } }
        .help(detail ?? title)
    }
}

// MARK: - Needs you

/// What's waiting on you, as chips that jump to the tab that lists it.
struct NeedsYouStrip: View {
    @Environment(AppModel.self) private var model

    private struct Item: Identifiable {
        let id: String
        let symbol: String
        let text: String
        let tint: Color
        let tab: MenuTab
        var help: String = ""
    }

    private var items: [Item] {
        var list: [Item] = []
        if model.reviewRequestCount > 0 {
            list.append(Item(id: "reviews", symbol: "eye.fill", text: "\(model.reviewRequestCount) to review", tint: GaugeStyle.brand, tab: .reviews,
                             help: "Pull requests waiting on your review"))
        }
        let failing = model.failingPullRequests.count
        if failing > 0 {
            list.append(Item(id: "checks", symbol: "xmark.circle.fill", text: "\(failing) failing check\(failing == 1 ? "" : "s")", tint: CardTheme.danger, tab: .mine,
                             help: "Your pull requests with failing checks"))
        }
        let changes = model.changesRequestedPullRequests.count
        if changes > 0 {
            list.append(Item(id: "changes", symbol: "text.bubble.fill", text: "\(changes) need\(changes == 1 ? "s" : "") changes", tint: CardTheme.warning, tab: .mine))
        }
        let conflicts = model.myPullRequests.filter(\.hasConflicts).count
        if conflicts > 0 {
            list.append(Item(id: "conflicts", symbol: "arrow.triangle.merge", text: "\(conflicts) conflict\(conflicts == 1 ? "" : "s")", tint: CardTheme.danger, tab: .mine))
        }
        let red = model.failingRepos
        if !red.isEmpty {
            let text = red.count == 1 ? "CI red: \(red[0].split(separator: "/").last ?? "")" : "CI red on \(red.count) repos"
            list.append(Item(id: "ci", symbol: "xmark.octagon.fill", text: text, tint: CardTheme.danger, tab: .actions,
                             help: "Failing workflows on the default branch: \(red.joined(separator: ", "))"))
        }
        return list
    }

    var body: some View {
        let items = self.items
        FlowLayout(spacing: 6) {
            if items.isEmpty {
                chip(symbol: "checkmark.circle.fill", text: model.lastRefresh == nil ? "Checking…" : "All caught up", tint: CardTheme.positive)
            }
            ForEach(items) { item in
                Button { model.selectedTab = item.tab } label: {
                    chip(symbol: item.symbol, text: item.text, tint: item.tint)
                }
                .buttonStyle(.plain)
                .help(item.help.isEmpty ? item.text : item.help)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(symbol: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.28)))
        .fixedSize()
    }
}

// MARK: - Tabs

struct MenuTabBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MenuTab.allCases) { tab in
                let selected = model.selectedTab == tab
                Button { withAnimation(.easeOut(duration: 0.15)) { model.selectedTab = tab } } label: {
                    HStack(spacing: 6) {
                        Text(tab.title).font(.system(size: 12, weight: .semibold))
                        if let badge = badge(for: tab) {
                            Text(badge.text)
                                .font(.system(size: 10, weight: .bold))
                                .monospacedDigit()
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .foregroundStyle(badge.alert ? Color.white : CardTheme.emphasis)
                                .background(badge.alert ? CardTheme.danger.opacity(0.85) : Color.white.opacity(0.12), in: Capsule())
                        }
                    }
                    .foregroundStyle(selected ? CardTheme.primary : CardTheme.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CardTheme.panelStroke))
    }

    /// Count of items in the tab; red when something in it is failing.
    private func badge(for tab: MenuTab) -> (text: String, alert: Bool)? {
        switch tab {
        case .reviews:
            return model.reviewRequestCount > 0 ? ("\(model.reviewRequestCount)", false) : nil
        case .mine:
            let alert = !model.failingPullRequests.isEmpty || model.myPullRequests.contains(where: \.hasConflicts)
            return model.myPullRequestCount > 0 ? ("\(model.myPullRequestCount)", alert) : nil
        case .actions:
            return model.watchlist.isEmpty ? nil : ("\(model.watchlist.count)", !model.failingRepos.isEmpty)
        }
    }
}

// MARK: - Gauge row

/// The menu bar gauge's metric as one compact row above the footer.
struct GaugeRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            if let metric = model.primaryMetric {
                CardLabel(metric.caption, size: 9).fixedSize()
                CardBar(fraction: metric.fraction, color: CardTheme.accent(for: metric.fraction), height: 6, marker: model.monthElapsedFraction)
                Text(Formatting.percent(metric.fraction))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("\(metric.usedLabel) \(metric.limitLabel)")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(CardTheme.tertiary)
                    .fixedSize()
            } else {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 11)).foregroundStyle(CardTheme.tertiary)
                Text(model.billingError ?? (model.isRefreshing ? "Loading usage…" : "No usage reported yet this month."))
                    .font(.system(size: 10))
                    .foregroundStyle(CardTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { openURL(URL(string: "https://github.com/settings/billing/usage")!) }
        .help(help)
    }

    private var help: String {
        if let error = model.billingError { return error }
        guard let metric = model.primaryMetric else { return "" }
        var text = "\(metric.usedLabel) \(metric.limitLabel) this month. Resets in \(Formatting.countdown(to: model.month.end))."
        if let projected = metric.projectedFraction, model.monthElapsedFraction > 0.1 {
            text += " On pace for \(Formatting.percent(projected)) by month end."
        }
        let net = metric.kind == .actions ? model.billing?.actionsNet : model.billing?.copilotNet
        if let net, net > 0.005 { text += " \(Formatting.currency(net)) billed beyond the included amount." }
        return text + " The tick marks how far through the month we are."
    }
}

// MARK: - Flow layout

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
