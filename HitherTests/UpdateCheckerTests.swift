import Testing

@testable import Hither

/// Tests ONLY the pure version comparison — never `UpdateChecker.shared` or `check()`, which would
/// hit the network.
@Suite struct UpdateCheckerTests {

    @Test func minorVersionBumpIsNewer() {
        #expect(UpdateChecker.isNewer("0.2.0", than: "0.1.1"))
        #expect(!UpdateChecker.isNewer("0.1.1", than: "0.2.0"))
    }

    @Test func majorBeatsAllMinors() {
        #expect(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        #expect(!UpdateChecker.isNewer("0.9.9", than: "1.0"))
    }

    @Test func equalVersionsAreNotNewer() {
        #expect(!UpdateChecker.isNewer("1.2.3", than: "1.2.3"))
        #expect(!UpdateChecker.isNewer("0", than: "0"))
    }

    @Test func missingComponentsReadAsZero() {
        #expect(!UpdateChecker.isNewer("1.0", than: "1.0.0"))  // equal once padded
        #expect(!UpdateChecker.isNewer("1.0.0", than: "1.0"))
        #expect(UpdateChecker.isNewer("1.0.1", than: "1.0"))
    }

    @Test func numericCompareNotLexicographic() {
        #expect(UpdateChecker.isNewer("1.10.0", than: "1.9.9"))
        #expect(UpdateChecker.isNewer("10.0", than: "9.9"))
    }

    @Test func prereleaseDashSplitsIntoComponents() {
        // "-" is a separator; non-numeric parts read as 0, so 1.0.0-beta == 1.0.0.0 == 1.0.0.
        #expect(!UpdateChecker.isNewer("1.0.0-beta", than: "1.0.0"))
        #expect(UpdateChecker.isNewer("1.0.0-2", than: "1.0.0"))
    }

}
