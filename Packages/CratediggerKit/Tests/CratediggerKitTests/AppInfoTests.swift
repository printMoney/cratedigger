import Testing
@testable import CratediggerKit

@Suite("AppInfo")
struct AppInfoTests {
    @Test func nameIsSingleConstant() {
        #expect(AppInfo.name == "Cratedigger")
        #expect(AppInfo.bundleIdentifier.hasSuffix(".cratedigger"))
        #expect(AppInfo.archiveFileName.hasPrefix("."))
    }
}
