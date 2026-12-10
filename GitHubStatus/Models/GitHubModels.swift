import Foundation

// REST responses are decoded with `.convertFromSnakeCase`, so properties here are camelCase versions of
// GitHub's snake_case fields. GraphQL responses are already camelCase.

// MARK: - User and repositories

struct GitHubUser: Decodable, Hashable {
    let login: String
    let name: String?
    let htmlUrl: String?
    /// Only present when the token can read private profile data (classic `user` scope).
    let plan: Plan?

    struct Plan: Decodable, Hashable {
        let name: String?
    }

    var displayName: String { name?.isEmpty == false ? name! : login }
}

struct Repo: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let fullName: String
    let `private`: Bool?
    let htmlUrl: String
    let defaultBranch: String?
    let pushedAt: String?
    let archived: Bool?
    let description: String?

    var url: URL? { URL(string: htmlUrl) }
}

// MARK: - Actions

struct WorkflowRunsResponse: Decodable {
    let totalCount: Int?
    let workflowRuns: [WorkflowRun]
}

enum RunState: Hashable {
    case queued, inProgress, success, failure, cancelled, skipped, neutral

    var title: String {
        switch self {
        case .queued: return "Queued"
        case .inProgress: return "In progress"
        case .success: return "Succeeded"
        case .failure: return "Failed"
        case .cancelled: return "Cancelled"
        case .skipped: return "Skipped"
        case .neutral: return "Completed"
        }
    }

    var isActive: Bool { self == .queued || self == .inProgress }
}

struct WorkflowRun: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let displayTitle: String?
    let headBranch: String?
    let headSha: String
    let event: String?
    /// queued, in_progress, completed, waiting, requested, pending
    let status: String?
    /// success, failure, cancelled, skipped, timed_out, action_required, neutral, stale, startup_failure
    let conclusion: String?
    let htmlUrl: String
    let path: String?
    let createdAt: String
    let updatedAt: String
    let runStartedAt: String?
    let runNumber: Int
    let runAttempt: Int?
    let actor: Actor?
    let headCommit: HeadCommit?

    struct Actor: Decodable, Hashable { let login: String }
    struct HeadCommit: Decodable, Hashable {
        let message: String?
    }

    var state: RunState {
        switch status {
        case "completed":
            switch conclusion {
            case "success": return .success
            case "failure", "timed_out", "startup_failure", "action_required": return .failure
            case "cancelled": return .cancelled
            case "skipped": return .skipped
            default: return .neutral
            }
        case "in_progress": return .inProgress
        default: return .queued
        }
    }

    var workflowName: String { name ?? path.map { ($0 as NSString).lastPathComponent } ?? "Workflow" }
    /// Workflow identity for grouping: its file path, falling back to its name.
    var workflowKey: String { path ?? workflowName }
    var title: String {
        let text = displayTitle ?? headCommit?.message ?? workflowName
        return text.components(separatedBy: "\n").first ?? text
    }
    var shortSha: String { String(headSha.prefix(7)) }
    var url: URL? { URL(string: htmlUrl) }

    var startedDate: Date? { Formatting.parseISO(runStartedAt ?? createdAt) }
    var updatedDate: Date? { Formatting.parseISO(updatedAt) }

    /// Run time, or time so far while it's still going.
    func duration(now: Date = Date()) -> TimeInterval? {
        guard let start = startedDate else { return nil }
        if state.isActive { return now.timeIntervalSince(start) }
        return updatedDate.map { max(0, $0.timeIntervalSince(start)) }
    }
}

// MARK: - Pull requests (GraphQL)

struct GraphQLResponse<T: Decodable>: Decodable {
    let data: T?
    let errors: [GraphQLError]?

    struct GraphQLError: Decodable { let message: String }
}

struct PullRequestSearch: Decodable {
    let reviews: Results
    let mine: Results
    let rateLimit: RateLimit?

    struct Results: Decodable {
        let issueCount: Int
        let nodes: [Lossy]
        var pullRequests: [PullRequest] { nodes.compactMap(\.value) }
    }

    /// Search nodes can be issues (an empty object here), so decode each one on its own.
    struct Lossy: Decodable {
        let value: PullRequest?
        init(from decoder: Decoder) throws { value = try? PullRequest(from: decoder) }
    }
}

/// GraphQL points left this hour.
struct RateLimit: Decodable, Hashable {
    let remaining: Int
    let limit: Int
}

enum CheckState: String, Hashable {
    case success = "SUCCESS", failure = "FAILURE", error = "ERROR", pending = "PENDING", expected = "EXPECTED"

    var isFailing: Bool { self == .failure || self == .error }
}

/// One check run or commit status on a PR's head commit, flattened to a name and an outcome.
struct CheckContext: Decodable, Hashable {
    enum Outcome: Hashable { case success, failure, pending, neutral }

    let name: String
    let outcome: Outcome
    let url: String?

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename", name, status, conclusion, detailsUrl, context, state, targetUrl
    }

    init(name: String, outcome: Outcome, url: String? = nil) {
        self.name = name
        self.outcome = outcome
        self.url = url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if try c.decodeIfPresent(String.self, forKey: .typename) == "StatusContext" {
            name = try c.decodeIfPresent(String.self, forKey: .context) ?? "Status"
            url = try c.decodeIfPresent(String.self, forKey: .targetUrl)
            switch try c.decodeIfPresent(String.self, forKey: .state) {
            case "SUCCESS": outcome = .success
            case "FAILURE", "ERROR": outcome = .failure
            case "PENDING", "EXPECTED": outcome = .pending
            default: outcome = .neutral
            }
        } else {
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Check"
            url = try c.decodeIfPresent(String.self, forKey: .detailsUrl)
            let status = try c.decodeIfPresent(String.self, forKey: .status)
            switch try c.decodeIfPresent(String.self, forKey: .conclusion) {
            case "SUCCESS": outcome = .success
            case "FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED": outcome = .failure
            case nil where status != "COMPLETED": outcome = .pending
            default: outcome = .neutral
            }
        }
    }
}

struct PullRequest: Decodable, Identifiable, Hashable {
    let id: String
    let number: Int
    let title: String
    let url: String
    let isDraft: Bool
    let updatedAt: String
    /// APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED, or nil when no review is required.
    let reviewDecision: String?
    /// MERGEABLE, CONFLICTING, UNKNOWN
    let mergeable: String?
    let author: Author?
    let repository: Repository
    let headRefName: String?
    let baseRefName: String?
    let additions: Int?
    let deletions: Int?
    let comments: Count?
    let latestReviews: Reviews?
    let commits: Commits

    struct Author: Decodable, Hashable {
        let login: String
        let avatarUrl: String?
    }
    struct Repository: Decodable, Hashable { let nameWithOwner: String }
    struct Count: Decodable, Hashable { let totalCount: Int }
    struct Reviews: Decodable, Hashable {
        let nodes: [Review]
        struct Review: Decodable, Hashable {
            /// APPROVED, CHANGES_REQUESTED, COMMENTED, DISMISSED, PENDING
            let state: String
            let author: Author?
        }
    }
    struct Commits: Decodable, Hashable {
        let nodes: [Node]
        struct Node: Decodable, Hashable {
            let commit: Commit
            struct Commit: Decodable, Hashable {
                let statusCheckRollup: Rollup?
                struct Rollup: Decodable, Hashable {
                    let state: String
                    let contexts: Contexts?
                    struct Contexts: Decodable, Hashable {
                        let totalCount: Int?
                        let nodes: [CheckContext]
                    }
                }
            }
        }
    }

    private var rollup: Commits.Node.Commit.Rollup? { commits.nodes.last?.commit.statusCheckRollup }
    var checks: CheckState? { rollup.flatMap { CheckState(rawValue: $0.state) } }
    /// Individual checks, failing first so they survive truncation.
    var checkContexts: [CheckContext] {
        let order: [CheckContext.Outcome: Int] = [.failure: 0, .pending: 1, .success: 2, .neutral: 3]
        return (rollup?.contexts?.nodes ?? []).sorted { order[$0.outcome]! < order[$1.outcome]! }
    }
    var updatedDate: Date? { Formatting.parseISO(updatedAt) }
    var link: URL? { URL(string: url) }
    var isApproved: Bool { reviewDecision == "APPROVED" }
    var changesRequested: Bool { reviewDecision == "CHANGES_REQUESTED" }
    var hasConflicts: Bool { mergeable == "CONFLICTING" }
    var approvers: [String] { (latestReviews?.nodes ?? []).filter { $0.state == "APPROVED" }.compactMap(\.author?.login) }
    var commentCount: Int { comments?.totalCount ?? 0 }
}

// MARK: - Billing (enhanced billing platform)

/// Row of `GET /users/{username}/settings/billing/usage/summary` and `…/premium_request/usage`.
/// Every field but the product is optional so a schema change degrades to zeros instead of failing.
struct BillingUsageReport: Decodable {
    let usageItems: [Item]

    struct Item: Decodable {
        let product: String?
        let sku: String?
        let model: String?
        let unitType: String?
        let grossQuantity: Double?
        let grossAmount: Double?
        let discountAmount: Double?
        let netAmount: Double?
    }
}

/// This month's billing figures the gauge can track.
struct BillingSnapshot: Hashable {
    /// Gross value of Actions compute (minutes) before the included credit, in USD.
    var actionsGross: Double?
    var actionsMinutes: Double?
    /// Charged beyond the included amount, in USD.
    var actionsNet: Double?
    var copilotRequests: Double?
    var copilotNet: Double?
    var fetchedAt = Date()

    static func actions(from report: BillingUsageReport) -> (gross: Double, minutes: Double, net: Double) {
        let compute = report.usageItems.filter {
            ($0.product ?? "").lowercased().contains("actions") && ($0.unitType ?? "").lowercased().contains("minute")
        }
        return (compute.reduce(0) { $0 + ($1.grossAmount ?? 0) },
                compute.reduce(0) { $0 + ($1.grossQuantity ?? 0) },
                compute.reduce(0) { $0 + ($1.netAmount ?? 0) })
    }

    static func copilot(from report: BillingUsageReport) -> (requests: Double, net: Double) {
        (report.usageItems.reduce(0) { $0 + ($1.grossQuantity ?? 0) },
         report.usageItems.reduce(0) { $0 + ($1.netAmount ?? 0) })
    }
}

// MARK: - Gauge

enum GaugeKind: String, CaseIterable, Identifiable {
    case actions, copilot, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .actions: return "Actions included compute"
        case .copilot: return "Copilot premium requests"
        case .none: return "Nothing (status only)"
        }
    }
}

struct GaugeMetric: Hashable {
    let kind: GaugeKind
    let fraction: Double
    let caption: String
    let usedLabel: String
    let limitLabel: String
    var projectedFraction: Double?
}

// MARK: - Watched repositories

/// What's known about one watched repository: its default-branch runs, and recent runs on any branch
/// once it's been expanded in the menu.
struct RepoStatus: Hashable {
    var repo: Repo?
    var branchRuns: [WorkflowRun] = []
    var recentRuns: [WorkflowRun]?
    var error: String?

    /// The latest run of each workflow on the default branch, failing ones first.
    var workflows: [WorkflowRun] {
        var latest: [String: WorkflowRun] = [:]
        for run in branchRuns where latest[run.workflowKey] == nil { latest[run.workflowKey] = run }
        return latest.values.sorted { a, b in
            let af = a.state == .failure, bf = b.state == .failure
            if af != bf { return af }
            return a.workflowName.localizedCaseInsensitiveCompare(b.workflowName) == .orderedAscending
        }
    }

    var failingWorkflows: [WorkflowRun] { workflows.filter { $0.state == .failure } }
    var isActive: Bool { branchRuns.prefix(10).contains { $0.state.isActive } || (recentRuns ?? []).contains { $0.state.isActive } }

    /// Overall state for the row icon: failing beats running beats passing.
    var health: RunState? {
        if error != nil { return nil }
        if !failingWorkflows.isEmpty { return .failure }
        if isActive { return .inProgress }
        return workflows.isEmpty ? nil : .success
    }

    var latestActivity: Date? { (branchRuns + (recentRuns ?? [])).compactMap(\.updatedDate).max() }
}

// MARK: - Menu

enum MenuTab: String, CaseIterable, Identifiable {
    case reviews, mine, actions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .reviews: return "Reviews"
        case .mine: return "My PRs"
        case .actions: return "Actions"
        }
    }
}
