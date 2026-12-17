import Foundation
import Testing
@testable import ChargeWatch

@Suite struct UpdateCheckerTests {
    @Test func newerVersions() {
        #expect(UpdateChecker.isNewer("0.3.0", than: "0.2.0"))
        #expect(UpdateChecker.isNewer("0.10.0", than: "0.9.1"))
        #expect(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        #expect(UpdateChecker.isNewer("0.2.1", than: "0.2"))
    }

    @Test func sameOrOlderVersions() {
        #expect(!UpdateChecker.isNewer("0.2.0", than: "0.2.0"))
        #expect(!UpdateChecker.isNewer("0.2", than: "0.2.0"))
        #expect(!UpdateChecker.isNewer("0.1.9", than: "0.2.0"))
    }

    @Test func readsTheReleaseFields() throws {
        let json = #"{"tag_name": "v0.3.0", "html_url": "https://github.com/maksimovic/charge-watch/releases/tag/v0.3.0", "draft": false}"#
        let release = try JSONDecoder().decode(UpdateChecker.Release.self, from: Data(json.utf8))
        #expect(release.version == "0.3.0")
        #expect(release.htmlURL.absoluteString == "https://github.com/maksimovic/charge-watch/releases/tag/v0.3.0")
    }
}
