import Foundation

public struct PullRequest: Identifiable, Equatable {
    public enum Reason: Equatable { case reviewRequested, checksFailed, changesRequested, readyToMerge }
    public enum Checks: Equatable { case passed, failed, running, none }

    public let id: String
    public let number: Int
    public let title: String
    public let repo: String
    public let author: String
    public let url: URL
    public let headSHA: String
    public let checks: Checks
    public let reason: Reason

    public init(id: String, number: Int, title: String, repo: String, author: String, url: URL,
                headSHA: String, checks: Checks, reason: Reason) {
        self.id = id; self.number = number; self.title = title; self.repo = repo; self.author = author
        self.url = url; self.headSHA = headSHA; self.checks = checks; self.reason = reason
    }

    public var isBad: Bool { checks == .failed || reason == .changesRequested }

    public var detail: String {
        let state: String
        switch reason {
        case .changesRequested: state = "changes requested"
        case .readyToMerge: state = "approved, ready to merge"
        case .checksFailed: state = "your checks failed"
        case .reviewRequested:
            switch checks {
            case .passed: state = "by \(author), checks passed"
            case .failed: state = "by \(author), checks failed"
            case .running: state = "by \(author), checks running"
            case .none: state = "by \(author)"
            }
        }
        return "\(repo) #\(number), \(state)"
    }
}

public enum GitHub {
    /// Your own pull requests drop off the list after this many quiet days.
    static let ownPRDays = 30

    static let query = """
    query($review: String!, $mine: String!) {
      review: search(query: $review, type: ISSUE, first: 50) { nodes { ...pr } }
      mine: search(query: $mine, type: ISSUE, first: 50) { nodes { ...pr } }
    }
    fragment pr on PullRequest {
      id number title url isDraft reviewDecision headRefOid
      author { login } repository { name }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    }
    """

    public static func fetch(now: Date = .now) async throws -> [PullRequest] {
        let since = now.addingTimeInterval(-Double(ownPRDays) * 86_400).formatted(.iso8601.year().month().day())
        let json = try await Shell.run("gh", [
            "api", "graphql", "-f", "query=\(query)",
            "-f", "review=is:open is:pr archived:false draft:false review-requested:@me",
            "-f", "mine=is:open is:pr archived:false draft:false author:@me updated:>=\(since)",
        ])
        return try parse(Data(json.utf8))
    }

    /// Approves the exact commit that was on screen. GitHub records the review against that commit.
    public static func approve(_ pr: PullRequest) async throws {
        let mutation = """
        mutation($id: ID!, $sha: GitObjectID!) {
          addPullRequestReview(input: {pullRequestId: $id, commitOID: $sha, event: APPROVE}) { clientMutationId }
        }
        """
        _ = try await Shell.run("gh", ["api", "graphql", "-f", "query=\(mutation)", "-f", "id=\(pr.id)", "-f", "sha=\(pr.headSHA)"])
    }

    public static func parse(_ data: Data) throws -> [PullRequest] {
        let found = try JSONDecoder().decode(Reply.self, from: data).data
        let review = found.review.nodes.map { $0.model(.reviewRequested) }
        let mine = found.mine.nodes.compactMap { node in node.ownReason.map { node.model($0) } }
        var seen = Set<String>()
        return (review + mine).filter { seen.insert($0.id).inserted }
    }

    private struct Reply: Decodable {
        struct Both: Decodable { let review, mine: Page }
        struct Page: Decodable { let nodes: [Node] }
        let data: Both
    }

    private struct Node: Decodable {
        struct Author: Decodable { let login: String }
        struct Repo: Decodable { let name: String }
        struct Commits: Decodable { let nodes: [Item] }
        struct Item: Decodable { let commit: Commit }
        struct Commit: Decodable { let statusCheckRollup: Rollup? }
        struct Rollup: Decodable { let state: String }
        let id: String, number: Int, title: String, url: URL, headRefOid: String
        let reviewDecision: String?, author: Author?, repository: Repo, commits: Commits

        var checks: PullRequest.Checks {
            switch commits.nodes.first?.commit.statusCheckRollup?.state {
            case "SUCCESS": .passed
            case "FAILURE", "ERROR": .failed
            case "PENDING", "EXPECTED": .running
            default: .none
            }
        }

        var ownReason: PullRequest.Reason? {
            if reviewDecision == "CHANGES_REQUESTED" { return .changesRequested }
            if checks == .failed { return .checksFailed }
            if reviewDecision == "APPROVED" && checks != .running { return .readyToMerge }
            return nil
        }

        func model(_ reason: PullRequest.Reason) -> PullRequest {
            PullRequest(id: id, number: number, title: title, repo: repository.name, author: author?.login ?? "ghost",
                        url: url, headSHA: headRefOid, checks: checks, reason: reason)
        }
    }
}
