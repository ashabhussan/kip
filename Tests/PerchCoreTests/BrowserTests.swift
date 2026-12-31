import Foundation
import Testing
@testable import PerchCore

@Test func profilesUseTheirNamesInOrder() {
    let json = #"{"profile":{"last_used":"Profile 1","info_cache":{"Profile 9":{"name":"Work"},"Default":{"name":"home"},"Profile 2":{}}},"other":1}"#
    let found = Browser.parseProfiles(Data(json.utf8))
    #expect(found.map(\.name) == ["home", "Profile 2", "Work"])
    #expect(found.map(\.id) == ["Default", "Profile 2", "Profile 9"])
    #expect(Browser.parseProfiles(Data("{}".utf8)).isEmpty)
}

@Test func missingBrowserDataMeansNoProfiles() {
    let nowhere = URL(fileURLWithPath: "/no/such/folder")
    #expect(Browser.known.allSatisfy { $0.profiles(support: nowhere).isEmpty })
}

@Test func onlyWebLinksReachTheBrowser() {
    #expect(Browser.arguments(url: URL(string: "https://a.co/x")!, profile: "Profile 9") == ["--profile-directory=Profile 9", "https://a.co/x"])
    #expect(Browser.arguments(url: URL(string: "file:///etc/hosts")!, profile: "Default") == nil)
    #expect(Browser.arguments(url: URL(string: "--no-sandbox")!, profile: "Default") == nil)
}

@Test func linkChoiceSurvivesSaving() throws {
    let all = [LinkKind.plane.rawValue: LinkChoice(browser: "com.brave.Browser", profile: "Profile 9"), LinkKind.github.rawValue: LinkChoice()]
    #expect(try JSONDecoder().decode([String: LinkChoice].self, from: JSONEncoder().encode(all)) == all)
}
