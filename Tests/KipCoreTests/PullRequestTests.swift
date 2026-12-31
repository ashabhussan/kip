import Foundation
import Testing
@testable import KipCore

@Test func pullRequestsKeepOnlyWhatNeedsYou() throws {
    func node(_ id: String, _ decision: String, _ checks: String?) -> String {
        let roll = checks.map { "{\"state\":\"\($0)\"}" } ?? "null"
        return """
        {"id":"\(id)","number":1,"title":"T","url":"https://github.com/o/r/pull/1","isDraft":false,"headRefOid":"abc","reviewDecision":\(decision),"author":null,"repository":{"name":"r"},"commits":{"nodes":[{"commit":{"statusCheckRollup":\(roll)}}]}}
        """
    }
    let mine = [node("a", "null", "SUCCESS"), node("b", "null", "FAILURE"), node("c", "\"CHANGES_REQUESTED\"", nil),
                node("d", "\"APPROVED\"", "SUCCESS"), node("e", "\"APPROVED\"", "PENDING")].joined(separator: ",")
    let json = "{\"data\":{\"review\":{\"nodes\":[\(node("z", "null", "PENDING"))]},\"mine\":{\"nodes\":[\(mine)]}}}"
    let found = try GitHub.parse(Data(json.utf8))
    let prs = found.prs
    #expect(found.warning == nil)
    #expect(prs.map(\.id) == ["z", "b", "c", "d"])
    #expect(prs.map(\.reason) == [.reviewRequested, .checksFailed, .changesRequested, .readyToMerge])
}

private let one = """
{"id":"a","number":1,"title":"T","url":"https://github.com/o/r/pull/1","headRefOid":"abc","reviewDecision":"APPROVED","mergeable":"CONFLICTING","author":null,"repository":{"name":"r"},"commits":{"nodes":[]}}
"""

@Test func conflictsAreNotReadyToMerge() throws {
    let json = "{\"data\":{\"review\":{\"nodes\":[]},\"mine\":{\"nodes\":[\(one)]}}}"
    #expect(try GitHub.parse(Data(json.utf8)).prs.map(\.reason) == [.hasConflicts])
}

@Test func oneHiddenPullRequestDoesNotHideTheRest() throws {
    let json = "{\"data\":{\"review\":{\"issueCount\":2,\"nodes\":[null,\(one)]},\"mine\":{\"nodes\":[]}},\"errors\":[{\"message\":\"SSO needed\"}]}"
    let found = try GitHub.parse(Data(json.utf8))
    #expect(found.prs.count == 1)
    #expect(found.warning?.contains("SSO needed") == true)
}

@Test func longListsSayTheyAreCut() throws {
    let json = "{\"data\":{\"review\":{\"issueCount\":120,\"nodes\":[\(one)]},\"mine\":{\"nodes\":[]}}}"
    #expect(try GitHub.parse(Data(json.utf8)).warning != nil)
}

@Test func headCommitIsRead() throws {
    #expect(try GitHub.parseHead(Data(#"{"data":{"node":{"headRefOid":"f00"}}}"#.utf8)) == "f00")
    #expect(throws: (any Error).self) { try GitHub.parseHead(Data(#"{"data":{"node":null}}"#.utf8)) }
}

@Test func firstRunSaysWhatToDo() {
    #expect(GitHub.setup(for: "gh is not installed")?.localizedDescription.contains("cli.github.com") == true)
    #expect(GitHub.setup(for: "To get started with GitHub CLI, please run:  gh auth login")?.localizedDescription.hasPrefix("Sign in") == true)
    #expect(GitHub.setup(for: "HTTP 502") == nil)
}
