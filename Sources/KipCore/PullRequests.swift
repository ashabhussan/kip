import Foundation

public struct PullRequest: Identifiable, Equatable {
    public enum Reason: Equatable { case reviewRequested, checksFailed, changesRequested, hasConflicts, readyToMerge }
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

    public var isBad: Bool { checks == .failed || reason == .changesRequested || reason == .hasConflicts }

    public var detail: String {
        let state: String
        switch reason {
        case .changesRequested: state = "changes requested"
        case .hasConflicts: state = "approved, but has conflicts"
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
      review: search(query: $review, type: ISSUE, first: 100) { issueCount nodes { ...pr } }
      mine: search(query: $mine, type: ISSUE, first: 100) { issueCount nodes { ...pr } }
    }
    fragment pr on PullRequest {
      id number title url isDraft reviewDecision mergeable headRefOid
      author { login } repository { name }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    }
    """

    public struct Found: Equatable {
        public let prs: [PullRequest]
        /// Set when the list may be incomplete.
        public let warning: String?
        public init(prs: [PullRequest], warning: String? = nil) { self.prs = prs; self.warning = warning }
    }

    /// What to do before GitHub can be used at all.
    public struct SetupNeeded: LocalizedError { public let errorDescription: String? }

    static func setup(for problem: String) -> SetupNeeded? {
        if problem == "gh is not installed" {
            return SetupNeeded(errorDescription: "Install the GitHub CLI from cli.github.com, then run \u{201C}gh auth login\u{201D} in Terminal.")
        }
        return problem.contains("gh auth login") ? SetupNeeded(errorDescription: "Sign in to GitHub: run \u{201C}gh auth login\u{201D} in Terminal.") : nil
    }

    public static func fetch(now: Date = .now) async throws -> Found {
        do { return try await search(now: now) } catch { throw setup(for: error.localizedDescription) ?? error }
    }

    private static func search(now: Date) async throws -> Found {
        let since = now.addingTimeInterval(-Double(ownPRDays) * 86_400).formatted(.iso8601.year().month().day())
        let r = try await Shell.output("gh", [
            "api", "graphql", "-f", "query=\(query)",
            "-f", "review=is:open is:pr archived:false draft:false review-requested:@me",
            "-f", "mine=is:open is:pr archived:false draft:false author:@me updated:>=\(since)",
        ])
        // One hidden repository makes gh fail, yet the answer still holds every other pull request.
        guard let found = try? parse(Data(r.out.utf8)) else {
            throw r.status == 0 ? ShellError("GitHub sent an answer Kip does not understand") : r.failure("gh")
        }
        return found
    }

    static func parseHead(_ data: Data) throws -> String {
        struct Reply: Decodable { let data: Body }
        struct Body: Decodable { let node: PR }
        struct PR: Decodable { let headRefOid: String }
        return try JSONDecoder().decode(Reply.self, from: data).data.node.headRefOid
    }

    /// Approves the exact commit that was on screen, and refuses if the author has pushed since.
    public static func approve(_ pr: PullRequest) async throws {
        let look = "query($id: ID!) { node(id: $id) { ... on PullRequest { headRefOid } } }"
        let json = try await Shell.run("gh", ["api", "graphql", "-f", "query=\(look)", "-f", "id=\(pr.id)"])
        guard try parseHead(Data(json.utf8)) == pr.headSHA else {
            throw ShellError("Not approved: #\(pr.number) has new commits. Open it to read them first.")
        }
        let mutation = """
        mutation($id: ID!, $sha: GitObjectID!) {
          addPullRequestReview(input: {pullRequestId: $id, commitOID: $sha, event: APPROVE}) { clientMutationId }
        }
        """
        _ = try await Shell.run("gh", ["api", "graphql", "-f", "query=\(mutation)", "-f", "id=\(pr.id)", "-f", "sha=\(pr.headSHA)"])
    }

    public static func parse(_ data: Data) throws -> Found {
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let found = reply.data
        let review = found.review.nodes.compactMap { $0 }.map { $0.model(.reviewRequested) }
        let mine = found.mine.nodes.compactMap { $0 }.compactMap { node in node.ownReason.map { node.model($0) } }
        var seen = Set<String>()
        let missing = [found.review, found.mine].contains { ($0.issueCount ?? 0) > $0.nodes.count }
        return Found(prs: (review + mine).filter { seen.insert($0.id).inserted },
                     warning: reply.errors?.first.map { "Some pull requests may be missing: \($0.message)" }
                        ?? (missing ? "There are more pull requests than Kip can show." : nil))
    }

    private struct Reply: Decodable {
        struct Both: Decodable { let review, mine: Page }
        struct Page: Decodable { let nodes: [Node?]; let issueCount: Int? }
        struct Problem: Decodable { let message: String }
        let data: Both
        let errors: [Problem]?
    }

    private struct Node: Decodable {
        struct Author: Decodable { let login: String }
        struct Repo: Decodable { let name: String }
        struct Commits: Decodable { let nodes: [Item] }
        struct Item: Decodable { let commit: Commit }
        struct Commit: Decodable { let statusCheckRollup: Rollup? }
        struct Rollup: Decodable { let state: String }
        let id: String, number: Int, title: String, url: URL, headRefOid: String
        let reviewDecision: String?, mergeable: String?, author: Author?, repository: Repo, commits: Commits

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
            if reviewDecision == "APPROVED" && mergeable == "CONFLICTING" { return .hasConflicts }
            if reviewDecision == "APPROVED" && checks != .running { return .readyToMerge }
            return nil
        }

        func model(_ reason: PullRequest.Reason) -> PullRequest {
            PullRequest(id: id, number: number, title: title, repo: repository.name, author: author?.login ?? "ghost",
                        url: url, headSHA: headRefOid, checks: checks, reason: reason)
        }
    }
}
