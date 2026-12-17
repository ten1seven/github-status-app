import Foundation

enum APIError: LocalizedError {
    case http(status: Int, message: String?)
    case decoding(String)
    case graphQL(String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            switch status {
            case 401: return "The token was refused (401). Check it in Settings."
            case 403 where message?.lowercased().contains("rate limit") == true: return "GitHub's API rate limit was reached. It resets within the hour."
            case 403, 404:
                if let message, !message.isEmpty { return "\(message) (\(status))" }
                return status == 403 ? "The token isn't allowed to read this (403)." : "Not found (404)."
            default:
                if let message, !message.isEmpty { return message }
                return "Request failed (HTTP \(status))."
            }
        case .decoding(let detail): return "Unexpected response: \(detail)"
        case .graphQL(let message): return message
        }
    }

    var status: Int? {
        if case .http(let status, _) = self { return status }
        return nil
    }
}

private struct GitHubErrorBody: Decodable { let message: String? }

/// GitHub REST and GraphQL client. Read-only: every call is a GET except the GraphQL query.
struct GitHubAPI {
    let token: String
    var base = URL(string: "https://api.github.com")!
    var session: URLSession = .shared

    static let restDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func request(_ path: String, _ query: [String: String] = [:]) -> URLRequest {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        // GitHub marks responses fresh for 60 seconds, so by default the 15-second polling during a run and the
        // refresh button would be answered from the local cache. Always ask; unchanged data comes back as a 304.
        request.cachePolicy = .reloadRevalidatingCacheData
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder().decode(GitHubErrorBody.self, from: data)
            throw APIError.http(status: status, message: body?.message)
        }
        return data
    }

    private func decode<T: Decodable>(_ data: Data, decoder: JSONDecoder = GitHubAPI.restDecoder) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw APIError.decoding("missing \((context.codingPath + [key]).map(\.stringValue).joined(separator: "."))")
        } catch let DecodingError.typeMismatch(_, context) {
            throw APIError.decoding("wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try decode(try await send(request(path, query)))
    }

    // MARK: REST

    func user() async throws -> GitHubUser { try await get("user") }

    /// Repositories the user can see, most recently pushed first.
    func repos() async throws -> [Repo] {
        try await get("user/repos", ["sort": "pushed", "per_page": "50", "affiliation": "owner,collaborator,organization_member"])
    }

    func repo(_ fullName: String) async throws -> Repo { try await get("repos/\(fullName)") }

    func runs(_ fullName: String, branch: String? = nil, perPage: Int = 15) async throws -> [WorkflowRun] {
        var query = ["per_page": String(perPage)]
        if let branch { query["branch"] = branch }
        let response: WorkflowRunsResponse = try await get("repos/\(fullName)/actions/runs", query)
        return response.workflowRuns
    }

    /// Needs the classic `user` scope, or a fine-grained token with the "Plan" user permission.
    func actionsUsage(login: String, year: Int, month: Int) async throws -> BillingUsageReport {
        try await get("users/\(login)/settings/billing/usage/summary", ["year": String(year), "month": String(month), "product": "actions"])
    }

    func premiumRequestUsage(login: String, year: Int, month: Int) async throws -> BillingUsageReport {
        try await get("users/\(login)/settings/billing/premium_request/usage", ["year": String(year), "month": String(month)])
    }

    // MARK: GraphQL

    static let pullRequestQuery = """
    query {
      reviews: search(query: "is:open is:pr review-requested:@me archived:false sort:updated-desc", type: ISSUE, first: 25) { issueCount nodes { ...pr } }
      mine: search(query: "is:open is:pr author:@me archived:false sort:updated-desc", type: ISSUE, first: 25) { issueCount nodes { ...pr } }
      rateLimit { remaining limit }
    }
    fragment pr on PullRequest {
      id number title url isDraft updatedAt reviewDecision mergeable
      headRefName baseRefName additions deletions
      author { login avatarUrl(size: 48) }
      repository { nameWithOwner }
      comments { totalCount }
      latestReviews(first: 10) { nodes { state author { login avatarUrl(size: 48) } } }
      commits(last: 1) { nodes { commit { statusCheckRollup {
        state
        contexts(first: 25) { totalCount nodes {
          __typename
          ... on CheckRun { name status conclusion detailsUrl }
          ... on StatusContext { context state targetUrl }
        } }
      } } } }
    }
    """

    func pullRequests() async throws -> PullRequestSearch {
        var request = request("graphql")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["query": Self.pullRequestQuery])
        let response: GraphQLResponse<PullRequestSearch> = try decode(try await send(request), decoder: JSONDecoder())
        if let data = response.data { return data }
        throw APIError.graphQL(response.errors?.first?.message ?? "GraphQL returned no data.")
    }
}

/// githubstatus.com. No auth required.
struct StatusPageAPI {
    var url = URL(string: "https://www.githubstatus.com/api/v2/summary.json")!
    var session: URLSession = .shared

    func summary() async throws -> StatusPageSummary {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadRevalidatingCacheData
        request.timeoutInterval = 15
        let (data, _) = try await session.data(for: request)
        return try GitHubAPI.restDecoder.decode(StatusPageSummary.self, from: data)
    }
}
