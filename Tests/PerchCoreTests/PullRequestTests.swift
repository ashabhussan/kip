import Foundation
import Testing
@testable import PerchCore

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
    let prs = try GitHub.parse(Data(json.utf8))
    #expect(prs.map(\.id) == ["z", "b", "c", "d"])
    #expect(prs.map(\.reason) == [.reviewRequested, .checksFailed, .changesRequested, .readyToMerge])
}
